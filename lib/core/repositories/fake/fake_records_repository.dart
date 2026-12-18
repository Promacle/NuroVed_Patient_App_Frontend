import 'dart:typed_data';
import '../../errors/failures.dart';
import '../../models/medical_record.dart';
import '../../utils/platform_file.dart';
import '../../utils/result.dart';
import '../../utils/uuid_generator.dart';
import '../../utils/validators.dart';
import '../records_repository.dart';

/// In-memory fake implementation of [RecordsRepository] for unit and widget tests.
class FakeRecordsRepository implements RecordsRepository {
  static List<MedicalRecord> get defaultTestRecords => [
    MedicalRecord(
      id: 'rec-test-1',
      userId: 'test-user-uuid-1',
      subjectId: 'test-user-uuid-1',
      recordType: 'Prescription',
      title: 'Dr. Priya Mehta - Prescription',
      description: 'Prescription for Asthma and general health management',
      date: '10/01/2026',
      doctorName: 'Dr. Priya Mehta',
      hospitalName: 'Apollo Hospitals',
      profileName: 'Self',
      createdAt: DateTime(2026, 1, 10),
    ),
    MedicalRecord(
      id: 'rec-test-2',
      userId: 'test-user-uuid-1',
      subjectId: 'test-user-uuid-1',
      recordType: 'Lab Report',
      title: 'Complete Blood Count (CBC)',
      description: 'Routine annual health checkup lab panel',
      date: '08/01/2026',
      doctorName: 'Dr. Amit Shah',
      hospitalName: 'Apollo Diagnostic Lab',
      profileName: 'Self',
      createdAt: DateTime(2026, 1, 8),
    ),
    MedicalRecord(
      id: 'rec-test-3',
      userId: 'test-user-uuid-1',
      subjectId: 'family-member-uuid-1',
      recordType: 'Prescription',
      title: 'Dr. Priya Mehta - Dental Prescription',
      description: 'Dental cleaning and antibiotic prescription',
      date: '05/01/2026',
      doctorName: 'Dr. Priya Mehta',
      hospitalName: 'Apollo Dental Care',
      profileName: 'Sunita Patel',
      createdAt: DateTime(2026, 1, 5),
    ),
  ];

  final List<MedicalRecord> _records = [];
  final Map<String, List<int>> _storageObjects = {}; // storagePath -> bytes

  bool shouldFail = false;
  bool shouldFailUpload = false;
  bool shouldFailSaveMetadata = false;
  int uploadDelayMs = 0;

  bool get shouldFailRecordSave => shouldFailSaveMetadata;
  set shouldFailRecordSave(bool val) => shouldFailSaveMetadata = val;

  Map<String, List<int>> get storageFiles => _storageObjects;

  FakeRecordsRepository({List<MedicalRecord>? initialRecords}) {
    if (initialRecords != null) {
      _records.addAll(initialRecords);
    }
  }

  List<MedicalRecord> get internalRecords => List.unmodifiable(_records);
  Map<String, List<int>> get internalStorage =>
      Map.unmodifiable(_storageObjects);

  @override
  Future<Result<String>> uploadFile({
    required String ownerId,
    required String subjectId,
    required String recordId,
    required AppPlatformFile file,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (shouldFail || shouldFailUpload) {
      return const Result.failure(
        ServerFailure(message: 'Storage upload failed: network error'),
      );
    }

    // Simulate progress updates
    for (double p = 0.25; p <= 1.0; p += 0.25) {
      if (isCancelled?.call() == true) {
        return const Result.failure(
          NetworkFailure(message: 'Upload was cancelled by user'),
        );
      }
      onProgress?.call(p);
      final delay = uploadDelayMs > 0 ? (uploadDelayMs / 4).round() : 10;
      await Future<void>.delayed(Duration(milliseconds: delay));
    }

    if (isCancelled?.call() == true) {
      return const Result.failure(
        NetworkFailure(message: 'Upload was cancelled by user'),
      );
    }

    // Validate path segments against path traversal
    final lowerOwner = ownerId.toLowerCase();
    final lowerSubject = subjectId.toLowerCase();
    final lowerRecord = recordId.toLowerCase();

    if (ownerId.trim().isEmpty ||
        subjectId.trim().isEmpty ||
        recordId.trim().isEmpty ||
        ownerId.contains('/') ||
        ownerId.contains(r'\') ||
        ownerId.contains('..') ||
        ownerId.contains('?') ||
        ownerId.contains('#') ||
        ownerId.contains('&') ||
        ownerId.contains('%') ||
        lowerOwner.contains('%2e') ||
        lowerOwner.contains('%2f') ||
        lowerOwner.contains('%5c') ||
        subjectId.contains('/') ||
        subjectId.contains(r'\') ||
        subjectId.contains('..') ||
        subjectId.contains('?') ||
        subjectId.contains('#') ||
        subjectId.contains('&') ||
        subjectId.contains('%') ||
        lowerSubject.contains('%2e') ||
        lowerSubject.contains('%2f') ||
        lowerSubject.contains('%5c') ||
        recordId.contains('/') ||
        recordId.contains(r'\') ||
        recordId.contains('..') ||
        recordId.contains('?') ||
        recordId.contains('#') ||
        recordId.contains('&') ||
        recordId.contains('%') ||
        lowerRecord.contains('%2e') ||
        lowerRecord.contains('%2f') ||
        lowerRecord.contains('%5c')) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid path segments: path traversal detected',
        ),
      );
    }

    // Storage path follows Phase 3 schema convention: {owner_id}/{subject_id}/{record_id}/{filename}
    final sanitizedFileName = file.sanitizedName;
    final storagePath = '$ownerId/$subjectId/$recordId/$sanitizedFileName';

    final pathValidationError = AppValidators.validateStoragePath(storagePath);
    if (pathValidationError != null) {
      return Result.failure(
        ValidationFailure(
          message: 'Invalid storage path: $pathValidationError',
        ),
      );
    }

    _storageObjects[storagePath] = file.bytes ?? [];

    return Result.success(storagePath);
  }

  @override
  Future<Result<void>> deleteStorageFile(String storagePath) async {
    final validationError = AppValidators.validateStoragePath(storagePath);
    if (validationError != null) {
      return Result.failure(
        ValidationFailure(message: 'Invalid storage path: $validationError'),
      );
    }
    _storageObjects.remove(storagePath);
    return const Result.success(null);
  }

  @override
  Future<Result<List<MedicalRecord>>> getRecords({
    String? subjectId,
    String? profileName,
    String? searchQuery,
    String? recordType,
    RecordSortOrder sortOrder = RecordSortOrder.newestFirst,
  }) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to fetch medical records'),
      );
    }

    // Only active (non-deleted) records
    var list = _records.where((r) => !r.isDeleted).toList();

    if (subjectId != null && subjectId.isNotEmpty) {
      list = list.where((r) => r.subjectId == subjectId).toList();
    } else if (profileName != null && profileName.isNotEmpty) {
      list = list
          .where(
            (r) => r.profileName.toLowerCase() == profileName.toLowerCase(),
          )
          .toList();
    }

    if (recordType != null &&
        recordType.isNotEmpty &&
        recordType.toLowerCase() != 'all') {
      final normalizedFilter = recordType.toLowerCase().replaceAll("'", "");
      list = list
          .where(
            (r) =>
                r.recordType.toLowerCase().replaceAll("'", "") ==
                normalizedFilter,
          )
          .toList();
    }

    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      list = list.where((r) {
        final baseMatches =
            r.title.toLowerCase().contains(q) ||
            (r.doctorName?.toLowerCase().contains(q) ?? false) ||
            (r.hospitalName?.toLowerCase().contains(q) ?? false) ||
            (r.description?.toLowerCase().contains(q) ?? false) ||
            r.recordType.toLowerCase().contains(q) ||
            r.profileName.toLowerCase().contains(q);

        if (baseMatches) return true;

        // Clinical search across extracted data
        final ext = r.extractedData;
        if (ext != null) {
          if (ext.patientName?.toLowerCase().contains(q) ?? false) return true;
          if (ext.patientUhid?.toLowerCase().contains(q) ?? false) return true;
          if (ext.providerName?.toLowerCase().contains(q) ?? false) return true;
          if (ext.doctorName?.toLowerCase().contains(q) ?? false) return true;
          if (ext.doctorSpeciality?.toLowerCase().contains(q) ?? false) {
            return true;
          }
          for (final l in ext.labResults) {
            if (l.testName.toLowerCase().contains(q)) return true;
          }
          for (final m in ext.medications) {
            if (m.name.toLowerCase().contains(q)) return true;
          }
          for (final f in ext.findings) {
            if (f.text.toLowerCase().contains(q)) return true;
          }
        }
        return false;
      }).toList();
    }

    // Apply sorting
    switch (sortOrder) {
      case RecordSortOrder.newestFirst:
        list.sort((a, b) {
          final da = a.createdAt ?? DateTime.tryParse(a.date) ?? DateTime(1970);
          final db = b.createdAt ?? DateTime.tryParse(b.date) ?? DateTime(1970);
          return db.compareTo(da);
        });
        break;
      case RecordSortOrder.oldestFirst:
        list.sort((a, b) {
          final da = a.createdAt ?? DateTime.tryParse(a.date) ?? DateTime(1970);
          final db = b.createdAt ?? DateTime.tryParse(b.date) ?? DateTime(1970);
          return da.compareTo(db);
        });
        break;
      case RecordSortOrder.titleAsc:
        list.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
        break;
      case RecordSortOrder.titleDesc:
        list.sort(
          (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
        );
        break;
    }

    return Result.success(List.unmodifiable(list));
  }

  @override
  Future<Result<MedicalRecord>> addRecord(MedicalRecord record) async {
    if (shouldFail || shouldFailSaveMetadata) {
      return const Result.failure(
        ServerFailure(message: 'Failed to save medical record metadata'),
      );
    }
    final created = record.id.isEmpty
        ? record.copyWith(id: UuidGenerator.v4(), createdAt: DateTime.now())
        : (record.createdAt == null
              ? record.copyWith(createdAt: DateTime.now())
              : record);
    _records.insert(0, created);
    return Result.success(created);
  }

  @override
  Future<Result<MedicalRecord>> updateRecord(MedicalRecord record) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to update medical record metadata'),
      );
    }
    final index = _records.indexWhere((r) => r.id == record.id);
    if (index == -1) {
      return const Result.failure(
        ServerFailure(message: 'Medical record not found'),
      );
    }
    final existing = _records[index];
    final updated = record.copyWith(
      updatedAt: DateTime.now(),
      deletedAt: record.deletedAt ?? existing.deletedAt,
    );
    _records[index] = updated;
    return Result.success(updated);
  }

  @override
  Future<Result<String>> getSignedUrl(
    String recordId, {
    Duration expiresIn = const Duration(minutes: 15),
  }) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to generate signed URL'),
      );
    }

    final trimmedId = recordId.trim();
    if (trimmedId.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Medical record identifier cannot be empty'),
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
          message: 'Invalid medical record identifier: path traversal detected',
        ),
      );
    }

    final record = _records
        .where(
          (r) =>
              (r.id == trimmedId || r.storagePath == trimmedId) && !r.isDeleted,
        )
        .firstOrNull;
    if (record == null) {
      return const Result.failure(
        ServerFailure(message: 'Medical record not found or has been deleted'),
      );
    }
    if (record.storagePath == null || record.storagePath!.isEmpty) {
      return const Result.failure(
        ServerFailure(message: 'Record has no attached storage file'),
      );
    }

    final pathValidationError = AppValidators.validateStoragePath(
      record.storagePath,
    );
    if (pathValidationError != null) {
      return Result.failure(
        ValidationFailure(
          message: 'Invalid storage path: $pathValidationError',
        ),
      );
    }

    const bucket = 'medical-records';
    final bucketValidationError = AppValidators.validateStorageBucketName(
      bucket,
    );
    if (bucketValidationError != null) {
      return Result.failure(
        ValidationFailure(
          message: 'Invalid storage bucket: $bucketValidationError',
        ),
      );
    }

    // Safely encode path segments while preserving path separators
    final encodedPath = record.storagePath!
        .split('/')
        .map(Uri.encodeComponent)
        .join('/');

    // In a live environment, this calls authorize_medical_file_access RPC then creates signed URL
    final signedUrl =
        'https://fake.supabase.co/storage/v1/object/sign/$bucket/$encodedPath?token=fake_signed_${UuidGenerator.v4().substring(0, 8)}&expires=${expiresIn.inSeconds}';
    return Result.success(signedUrl);
  }

  @override
  Future<Result<Uint8List>> getFileBytes(String storagePath) async {
    final validationError = AppValidators.validateStoragePath(storagePath);
    if (validationError != null) {
      return Result.failure(
        ValidationFailure(message: 'Invalid storage path: $validationError'),
      );
    }
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Storage retrieval failed: network error'),
      );
    }
    final bytes = _storageObjects[storagePath];
    if (bytes == null) {
      return const Result.failure(
        ServerFailure(message: 'Storage file not found'),
      );
    }
    return Result.success(Uint8List.fromList(bytes));
  }

  @override
  Future<Result<void>> deleteRecord(String recordId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to delete medical record'),
      );
    }
    // Soft delete: sets deletedAt
    final index = _records.indexWhere((r) => r.id == recordId);
    if (index != -1) {
      _records[index] = _records[index].copyWith(deletedAt: DateTime.now());
    }
    return const Result.success(null);
  }
}
