import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../../app/app_router.dart';
import '../../../core/errors/failures.dart';
import '../../../core/models/medical_record.dart';
import '../../../core/repositories/auth_repository.dart';
import '../../../core/repositories/fake/fake_records_repository.dart';
import '../../../core/repositories/records_repository.dart';
import '../../../core/services/intelligence/clinical_extraction_models.dart';
import '../../../core/services/intelligence/document_analysis_result.dart';
import '../../../core/services/intelligence/document_intelligence_service.dart';
import '../../../core/services/storage/medical_signed_url_cache.dart';
import '../../../core/utils/platform_file.dart';
import '../../../core/utils/result.dart';
import '../../../core/utils/uuid_generator.dart';
import '../../../core/utils/validators.dart';
import '../../profile/controllers/profile_controller.dart';
import '../../visits/controllers/visits_controller.dart';

class RecordsController extends ChangeNotifier {
  static RecordsController _instance = RecordsController._internal();
  static RecordsController get instance => _instance;
  factory RecordsController({
    RecordsRepository? repository,
    MedicalSignedUrlCache? signedUrlCache,
    AuthRepository? authRepository,
  }) {
    if (repository != null) {
      _instance._repository = repository;
      _instance.loadRecords();
    }
    if (signedUrlCache != null) {
      _instance._signedUrlCache = signedUrlCache;
    }
    if (authRepository != null) {
      _instance._authRepository = authRepository;
    }
    return _instance;
  }

  RecordsRepository _repository;
  RecordsRepository get repository => _repository;

  MedicalSignedUrlCache _signedUrlCache;
  MedicalSignedUrlCache get signedUrlCache => _signedUrlCache;

  AuthRepository? _authRepository;

  RecordsController._internal({
    RecordsRepository? repository,
    MedicalSignedUrlCache? signedUrlCache,
    AuthRepository? authRepository,
  })  : _repository = repository ?? FakeRecordsRepository(),
        _signedUrlCache = signedUrlCache ?? MedicalSignedUrlCache(),
        _authRepository = authRepository {
    _attachProfileListener();
    loadRecords();
  }

  static void resetForTesting({
    RecordsRepository? repository,
    MedicalSignedUrlCache? signedUrlCache,
    AuthRepository? authRepository,
  }) {
    ProfileController.instance.removeListener(_instance._onProfileChanged);
    _instance = RecordsController._internal(
      repository: repository ?? FakeRecordsRepository(),
      signedUrlCache: signedUrlCache ?? MedicalSignedUrlCache(),
      authRepository: authRepository,
    );
  }

  void _attachProfileListener() {
    ProfileController.instance.removeListener(_onProfileChanged);
    ProfileController.instance.addListener(_onProfileChanged);
  }

  ProfileController get _profileController => ProfileController.instance;

  final List<MedicalRecord> _allRecords = [];
  final List<MedicalRecord> _records = [];
  String selectedFilter = "All";
  RecordSortOrder selectedSortOrder = RecordSortOrder.newestFirst;
  String _currentSearch = "";
  String? _currentSubjectId;
  int _sessionGeneration = 0;

  @visibleForTesting
  int get sessionGeneration => _sessionGeneration;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  bool _isUploading = false;
  bool get isUploading => _isUploading;

  double _uploadProgress = 0.0;
  double get uploadProgress => _uploadProgress;

  String? _uploadError;
  String? get uploadError => _uploadError;

  UploadCancelToken? _cancelToken;

  /// Canonical records typed list
  List<MedicalRecord> get records => List.unmodifiable(_records);

  /// Backward-compatible list of maps for existing UI widgets
  List<Map<String, dynamic>> get filteredRecords {
    return _records.map((r) {
      final map = r.toMap();
      map['sub'] = r.description ?? r.recordType;
      return map;
    }).toList();
  }

  Map<String, dynamic>? get recentRecord {
    if (filteredRecords.isNotEmpty) {
      return filteredRecords.first;
    }
    return null;
  }

  /// Purges in-memory records cache upon user sign out or account deletion.
  void clear() {
    _sessionGeneration++;
    _allRecords.clear();
    _records.clear();
    _currentSearch = "";
    _currentSubjectId = null;
    selectedFilter = "All";
    _signedUrlCache.clear();
    notifyListeners();
  }

  void _filterRecordsSynchronously() {
    final activeId = _profileController.activeSubjectId;
    _currentSubjectId = activeId;
    _records.clear();
    _records.addAll(
      _allRecords.where((r) {
        if (r.isDeleted) return false;
        if (r.subjectId == activeId) return true;
        if (_profileController.isMainPatientActive &&
            (r.profileName.toLowerCase() == 'self' || r.subjectId.isEmpty)) {
          return true;
        }
        return false;
      }),
    );
    notifyListeners();
  }

  void _onProfileChanged() {
    final activeId = _profileController.activeSubjectId;
    if (_currentSubjectId != activeId) {
      _filterRecordsSynchronously();
      loadRecords();
    }
  }

  /// Loads records from the repository for the active subject ID
  Future<void> loadRecords([String query = ""]) async {
    final activeId = _profileController.activeSubjectId;
    _currentSubjectId = activeId;
    _currentSearch = query;
    _isLoading = true;
    notifyListeners();

    final result = await _repository.getRecords(
      subjectId: activeId,
      profileName: _profileController.activeProfileName,
      searchQuery: query,
      recordType: selectedFilter == "All" ? null : selectedFilter,
      sortOrder: selectedSortOrder,
    );

    _isLoading = false;
    result.when(
      success: (data) {
        _records.clear();
        _records.addAll(data);
        for (final d in data) {
          if (!_allRecords.any((r) => r.id == d.id)) {
            _allRecords.add(d);
          }
        }
        notifyListeners();
      },
      failure: (f) {
        notifyListeners();
      },
    );
  }

  void runFilter(String query) {
    loadRecords(query);
  }

  void setFilter(String filter) {
    selectedFilter = filter;
    loadRecords(_currentSearch);
  }

  void setSortOrder(RecordSortOrder sortOrder) {
    selectedSortOrder = sortOrder;
    loadRecords(_currentSearch);
  }

  /// Cancels in-flight upload
  void cancelUpload() {
    _cancelToken?.cancel();
    _isUploading = false;
    _uploadProgress = 0.0;
    notifyListeners();
  }

  /// Uploads file to private storage bucket `medical-records` with progress/cancel/retry/duplicate protection,
  /// then persists record metadata only after upload succeeds.
  /// Cleans up orphaned storage file if metadata persistence fails.
  Future<Result<MedicalRecord>> uploadAndSaveRecord({
    required String title,
    required String recordType,
    required String date,
    String? doctorName,
    String? hospitalName,
    String? description,
    required AppPlatformFile file,
    ExtractedDocumentData? extractedData,
    String? fileHash,
  }) async {
    // 1. Duplicate-submission protection
    if (_isUploading) {
      return const Result.failure(
        ValidationFailure(message: 'Upload already in progress. Please wait.'),
      );
    }

    // 2. Validate file (type, size <= 10MB, and magic bytes content signature)
    final validationError = Validators.validateMedicalDocument(
      fileName: file.name,
      byteLength: file.size,
      bytes: file.bytes,
    );
    if (validationError != null) {
      return Result.failure(ValidationFailure(message: validationError));
    }

    final ownerId = _profileController.profile.id;
    if (ownerId.isEmpty) {
      return Result.failure(
        const AuthFailure(message: 'User is not authenticated. Please log in.'),
      );
    }

    _isUploading = true;
    _uploadProgress = 0.0;
    _uploadError = null;
    _cancelToken = UploadCancelToken();
    notifyListeners();

    final subjectId = _profileController.activeSubjectId.isNotEmpty
        ? _profileController.activeSubjectId
        : ownerId;

    if (ownerId.contains('/') ||
        ownerId.contains(r'\') ||
        ownerId.contains('..') ||
        ownerId.contains('%') ||
        ownerId.contains('?') ||
        ownerId.contains('#') ||
        subjectId.contains('/') ||
        subjectId.contains(r'\') ||
        subjectId.contains('..') ||
        subjectId.contains('%') ||
        subjectId.contains('?') ||
        subjectId.contains('#')) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid user or subject identifier: path traversal detected.',
        ),
      );
    }

    final recordId = UuidGenerator.v4();

    String? storagePath;
    try {
      // 3. Upload file to private storage bucket
      final uploadResult = await _repository.uploadFile(
        ownerId: ownerId,
        subjectId: subjectId,
        recordId: recordId,
        file: file,
        onProgress: (p) {
          _uploadProgress = p;
          notifyListeners();
        },
        isCancelled: () => _cancelToken?.isCancelled ?? false,
      );

      if (uploadResult.isFailure) {
        _isUploading = false;
        _uploadError = uploadResult.failureOrNull?.message ?? 'Upload failed';
        notifyListeners();
        return Result.failure(uploadResult.failureOrNull!);
      }

      storagePath = uploadResult.dataOrNull!;

      final status = extractedData != null
          ? (extractedData.extractionStatus.isNotEmpty
              ? extractedData.extractionStatus
              : 'completed')
          : 'processing';

      // 4. Construct canonical record metadata (NO local file paths stored)
      final record = MedicalRecord(
        id: recordId,
        userId: ownerId,
        subjectId: subjectId,
        profileName: _profileController.activeProfileName,
        title: title.trim().isEmpty ? 'Untitled Record' : title.trim(),
        recordType: recordType.trim().isEmpty ? 'Other' : recordType.trim(),
        date: date.trim(),
        doctorName: doctorName?.trim(),
        hospitalName: hospitalName?.trim(),
        description: description?.trim(),
        storagePath: storagePath,
        fileName: file.name,
        mimeType: file.mimeType,
        fileSize: file.size,
        extractedData: extractedData,
        extractionStatus: status,
        fileHash: fileHash,
        createdAt: DateTime.now(),
      );

      // 5. Persist record metadata
      final saveResult = await _repository.addRecord(record);

      if (saveResult.isFailure) {
        // Clean up orphaned storage object on partial failure
        await _repository.deleteStorageFile(storagePath);
        _isUploading = false;
        _uploadError =
            saveResult.failureOrNull?.message ??
            'Failed to save record metadata';
        notifyListeners();
        return Result.failure(saveResult.failureOrNull!);
      }

      final savedRecord = saveResult.dataOrNull!;
      _isUploading = false;
      _uploadProgress = 1.0;
      _allRecords.insert(0, savedRecord);
      _records.insert(0, savedRecord);
      notifyListeners();

      if (extractedData != null) {
        final syncRes = await VisitsController.instance.syncVisitFromMedicalRecord(savedRecord);
        if (syncRes.isSuccess && syncRes.dataOrNull != null) {
          final withVisit = savedRecord.copyWith(
            linkedVisitId: syncRes.dataOrNull!.id,
            timelineStatus: 'synced',
          );
          await _repository.updateRecord(withVisit);
          final rIdx = _records.indexWhere((r) => r.id == savedRecord.id);
          if (rIdx != -1) _records[rIdx] = withVisit;
          final aIdx = _allRecords.indexWhere((r) => r.id == savedRecord.id);
          if (aIdx != -1) _allRecords[aIdx] = withVisit;
          notifyListeners();
          return Result.success(withVisit);
        } else if (extractedData.isDateAmbiguous) {
          final withStatus = savedRecord.copyWith(timelineStatus: 'needs_date_review');
          await _repository.updateRecord(withStatus);
          final rIdx = _records.indexWhere((r) => r.id == savedRecord.id);
          if (rIdx != -1) _records[rIdx] = withStatus;
          final aIdx = _allRecords.indexWhere((r) => r.id == savedRecord.id);
          if (aIdx != -1) _allRecords[aIdx] = withStatus;
          notifyListeners();
          return Result.success(withStatus);
        } else {
          final withStatus = savedRecord.copyWith(timelineStatus: 'skipped_no_encounter');
          await _repository.updateRecord(withStatus);
          final rIdx = _records.indexWhere((r) => r.id == savedRecord.id);
          if (rIdx != -1) _records[rIdx] = withStatus;
          final aIdx = _allRecords.indexWhere((r) => r.id == savedRecord.id);
          if (aIdx != -1) _allRecords[aIdx] = withStatus;
          notifyListeners();
          return Result.success(withStatus);
        }
      } else {
        startBackgroundDocumentAnalysis(
          record: savedRecord,
          file: file,
          selectedProfileName: _profileController.activeProfileName,
        );
      }

      return Result.success(savedRecord);
    } catch (e) {
      if (storagePath != null) {
        try {
          await _repository.deleteStorageFile(storagePath);
        } catch (_) {}
      }
      _isUploading = false;
      _uploadError = e.toString();
      notifyListeners();
      return Result.failure(
        ServerFailure(message: 'Upload or persistence failed: $e'),
      );
    }
  }

  /// Asynchronously runs document intelligence analysis in the background and
  /// updates the record metadata upon completion without blocking UI navigation.
  void startBackgroundDocumentAnalysis({
    required MedicalRecord record,
    required AppPlatformFile file,
    String? selectedProfileName,
  }) {
    final requestGeneration = _sessionGeneration;
    DocumentIntelligenceService.instance
        .analyzeDocument(file, selectedProfileName: selectedProfileName)
        .then((result) {
      // Guard against stale background OCR results publishing into a subsequent user's session
      if (requestGeneration != _sessionGeneration) return;

      if (result.status == AnalysisStatus.completed &&
          result.clinicalData != null) {
        final currentRec = getRecordById(record.id);
        if (currentRec == null || currentRec.isDeleted) return;
        final updated = currentRec.copyWith(
          extractedData: result.clinicalData,
          extractionStatus: result.clinicalData!.extractionStatus,
          doctorName: (currentRec.doctorName == null ||
                  currentRec.doctorName!.isEmpty)
              ? result.clinicalData!.doctorName
              : currentRec.doctorName,
          hospitalName: (currentRec.hospitalName == null ||
                  currentRec.hospitalName!.isEmpty)
              ? result.clinicalData!.providerName
              : currentRec.hospitalName,
          recordType: (currentRec.recordType == 'Other' ||
                  currentRec.recordType == 'Medical Record')
              ? result.classification.category
              : currentRec.recordType,
          date: currentRec.date.isNotEmpty
              ? currentRec.date
              : (result.clinicalData!.effectiveMedicalDate
                      ?.toIso8601String()
                      .split('T')[0] ??
                  ''),
        );
        updateRecord(updated);

        // Auto sync visit to health timeline
        VisitsController.instance.syncVisitFromMedicalRecord(updated).then((syncRes) {
          if (requestGeneration != _sessionGeneration) return;
          final recNow = getRecordById(record.id);
          if (recNow == null || recNow.isDeleted) return;
          if (syncRes.isSuccess && syncRes.dataOrNull != null) {
            final withVisit = recNow.copyWith(
              linkedVisitId: syncRes.dataOrNull!.id,
              timelineStatus: 'synced',
            );
            updateRecord(withVisit);
          } else {
            final status = (result.clinicalData?.isDateAmbiguous == true)
                ? 'needs_date_review'
                : 'skipped_no_encounter';
            final withStatus = recNow.copyWith(timelineStatus: status);
            updateRecord(withStatus);
          }
        });
      }
    }).catchError((_) {
      if (requestGeneration != _sessionGeneration) return;
      final currentRec = getRecordById(record.id);
      if (currentRec == null || currentRec.isDeleted) return;
      final updated = currentRec.copyWith(extractionStatus: 'failed');
      updateRecord(updated);
    });
  }

  /// Backward-compatible addRecord method
  void addRecord(Map<String, dynamic> recordMap, [String currentSearch = ""]) {
    final record = MedicalRecord.fromMap(recordMap).copyWith(
      subjectId: _profileController.activeSubjectId,
      profileName: _profileController.activeProfileName,
    );
    _allRecords.insert(0, record);
    _records.insert(0, record);
    _repository.addRecord(record);
    notifyListeners();
    VisitsController.instance.syncVisitFromMedicalRecord(record);
  }

  /// Soft deletes record by ID and refreshes view
  Future<Result<void>> softDeleteRecord(String recordId) async {
    final result = await _repository.deleteRecord(recordId);
    if (result.isSuccess) {
      _allRecords.removeWhere((r) => r.id == recordId);
      _records.removeWhere((r) => r.id == recordId);
      notifyListeners();
      await VisitsController.instance.deleteVisitBySourceRecordId(recordId);
    }
    return result;
  }

  /// Alias for softDeleteRecord
  Future<Result<void>> deleteRecordById(String recordId) =>
      softDeleteRecord(recordId);

  /// Updates an existing medical record's metadata
  Future<Result<MedicalRecord>> updateRecord(
    MedicalRecord record, {
    bool syncTimeline = true,
  }) async {
    final result = await _repository.updateRecord(record);
    if (result.isSuccess) {
      final updated = result.dataOrNull!;
      final index = _records.indexWhere((r) => r.id == record.id);
      if (index != -1) {
        _records[index] = updated;
      }
      final allIndex = _allRecords.indexWhere((r) => r.id == record.id);
      if (allIndex != -1) {
        _allRecords[allIndex] = updated;
      }
      notifyListeners();
      if (syncTimeline) {
        await VisitsController.instance.syncVisitFromMedicalRecord(updated);
      }
    }
    return result;
  }

  /// Backward-compatible deleteRecord method
  void deleteRecord(Map<String, dynamic> recordMap, String currentSearch) {
    final id = recordMap['id']?.toString() ?? '';
    if (id.isNotEmpty) {
      softDeleteRecord(id);
    }
  }

  /// Retrieves short-lived signed URL for file preview or download with user-scoped caching.
  Future<Result<String>> getSignedUrl(
    String recordId, {
    Duration expiresIn = const Duration(minutes: 15),
    @Deprecated(
      'Caller-supplied userId is ignored for security (SEC09-ADV-01). Identity is derived strictly from the authenticated session.',
    )
    String? userId,
  }) async {
    final trimmedId = recordId.trim();
    if (trimmedId.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Medical record identifier cannot be empty.'),
      );
    }
    final lowerId = trimmedId.toLowerCase();
    if (trimmedId.contains('..') ||
        lowerId.contains('%2e') ||
        lowerId.contains('%2f') ||
        lowerId.contains('%5c') ||
        trimmedId.contains(r'\') ||
        trimmedId.contains('?') ||
        trimmedId.contains('#') ||
        trimmedId.contains('&')) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid medical record identifier: path traversal detected.',
        ),
      );
    }
    if (trimmedId.contains('/')) {
      final pathError = AppValidators.validateStoragePath(trimmedId);
      if (pathError != null) {
        return const Result.failure(
          ValidationFailure(
            message: 'Invalid medical record identifier: path traversal detected.',
          ),
        );
      }
    }

    // Resolve authenticated user identity strictly from authenticated session (SEC09-ADV-01).
    // Caller-supplied userId and active profile ID are ignored for cache key resolution.
    final authenticatedUserId = _resolveAuthenticatedUserId();

    // If caller identity cannot be established (e.g. unauthenticated session),
    // bypass cache directly to repository (fail-closed, never cache unauthenticated URLs).
    if (authenticatedUserId == null || authenticatedUserId.isEmpty) {
      return _repository.getSignedUrl(trimmedId, expiresIn: expiresIn);
    }

    // Cache hit or fetch through MedicalSignedUrlCache with in-flight coalescing
    return _signedUrlCache.getOrFetch(
      userId: authenticatedUserId,
      recordId: trimmedId,
      expiresIn: expiresIn,
      fetcher: () => _repository.getSignedUrl(trimmedId, expiresIn: expiresIn),
    );
  }

  String? _resolveAuthenticatedUserId() {
    final authRepo = _authRepository ?? AppRouter.authRepository;
    final authId = authRepo?.currentUser?.id.trim();
    if (authId != null && authId.isNotEmpty) {
      return authId;
    }
    return null;
  }

  /// Retrieves raw file bytes for authenticated in-app viewing
  Future<Result<Uint8List>> getFileBytes(String storagePath) async {
    final validationError = AppValidators.validateStoragePath(storagePath);
    if (validationError != null) {
      return Result.failure(
        ValidationFailure(message: 'Invalid storage path: $validationError'),
      );
    }
    return _repository.getFileBytes(storagePath);
  }

  /// Detects potential duplicate records without auto-deleting or modifying any data.
  MedicalRecord? findDuplicateCandidate({
    String? fileHash,
    String? fileName,
    int? fileSize,
    String? title,
    String? date,
  }) {
    for (final r in _allRecords) {
      if (r.isDeleted) continue;
      // 1. Exact SHA-256 hash match
      if (fileHash != null && fileHash.isNotEmpty && r.fileHash == fileHash) {
        return r;
      }
      // 2. Same file name and non-zero size
      if (fileName != null &&
          fileName.isNotEmpty &&
          fileSize != null &&
          fileSize > 0) {
        if (r.fileName == fileName && r.fileSize == fileSize) {
          return r;
        }
      }
      // 3. Same title and date
      if (title != null &&
          title.isNotEmpty &&
          date != null &&
          date.isNotEmpty) {
        if (r.title.toLowerCase().trim() == title.toLowerCase().trim() &&
            r.date.split('T')[0] == date.split('T')[0]) {
          return r;
        }
      }
    }
    return null;
  }

  MedicalRecord? getRecordById(String id) {
    return _records.where((r) => r.id == id).firstOrNull;
  }

  @override
  void dispose() {
    _profileController.removeListener(_onProfileChanged);
    super.dispose();
  }
}
