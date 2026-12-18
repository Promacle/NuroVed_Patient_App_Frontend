import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/errors/failures.dart';
import '../../../core/models/care_access_grant.dart';
import '../../../core/models/family_connection_request.dart';
import '../../../core/models/family_member.dart';
import '../../../core/models/user_public_profile.dart';
import '../../../core/models/user_profile.dart';
import '../../../core/config/app_config.dart';
import '../../../core/repositories/fake/fake_profile_repository.dart';
import '../../../core/repositories/profile_repository.dart';
import '../../../core/repositories/supabase/supabase_profile_repository.dart';
import '../../../core/services/storage/secure_profile_storage.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/binary_file_validator.dart';
import '../../../core/utils/platform_file.dart';
import '../../../core/utils/result.dart';
import '../../../core/utils/validators.dart';
import '../../diet/controllers/diet_controller.dart';
import '../screens/edit_profile_screen.dart';

class ProfileController extends ChangeNotifier {
  // Singleton pattern with dependency injection and testing reset support
  static ProfileController _instance = ProfileController._internal();

  factory ProfileController({
    ProfileRepository? repository,
    SecureProfileStorage? secureStorage,
    UserProfile? initialProfile,
    List<FamilyMember>? initialFamily,
  }) {
    if (repository != null) {
      _instance._repository = repository;
    }
    if (secureStorage != null) {
      _instance._secureStorage = secureStorage;
    }
    if (initialProfile != null && _instance._profile.isEmpty) {
      _instance._profile = initialProfile;
      _instance._activeSubjectId = initialProfile.id;
    }
    if (initialFamily != null && _instance._familyMemberList.isEmpty) {
      _instance._familyMemberList.addAll(initialFamily);
    }
    return _instance;
  }

  static ProfileController get instance => _instance;

  static void resetForTesting({
    ProfileRepository? repository,
    SecureProfileStorage? secureStorage,
    UserProfile? initialProfile,
    List<FamilyMember>? initialFamily,
    CareAccessGrant? initialCaregiver,
  }) {
    _instance.dispose();
    _instance = ProfileController._internal(
      repository:
          repository ??
          (AppConfig.isReleaseMode
              ? SupabaseProfileRepository()
              : FakeProfileRepository(
                  initialProfile: initialProfile,
                  initialFamily: initialFamily,
                  initialCaregiver: initialCaregiver,
                )),
      secureStorage: secureStorage,
      initialProfile: initialProfile,
      initialFamily: initialFamily,
      initialCaregiver: initialCaregiver,
    );
  }

  ProfileRepository _repository;
  SecureProfileStorage _secureStorage;
  UserProfile _profile;
  final List<FamilyMember> _familyMemberList = [];
  final List<FamilyConnectionRequest> _incomingRequests = [];
  final List<FamilyConnectionRequest> _outgoingRequests = [];
  CareAccessGrant? _caregiverGrant;
  AppPlatformFile? _selectedImage;

  // Single source of truth for active subject
  late String _activeSubjectId;

  bool _isLoading = false;
  bool _isOffline = false;
  String? _errorMessage;

  ProfileController._internal({
    ProfileRepository? repository,
    SecureProfileStorage? secureStorage,
    UserProfile? initialProfile,
    List<FamilyMember>? initialFamily,
    CareAccessGrant? initialCaregiver,
  })  : _repository = repository ??
            (AppConfig.isReleaseMode
                ? SupabaseProfileRepository()
                : (AppConfig.isDevMocksEnabled
                    ? FakeProfileRepository(
                        initialProfile: initialProfile,
                        initialFamily: initialFamily,
                        initialCaregiver: initialCaregiver,
                      )
                    : FakeProfileRepository(
                        initialProfile: initialProfile ?? UserProfile.empty(),
                        initialFamily: initialFamily ?? const [],
                        initialCaregiver: initialCaregiver,
                      ))),
        _secureStorage = secureStorage ?? SecureProfileStorage(),
        _profile = initialProfile ?? UserProfile.empty() {
    _activeSubjectId = _profile.id;
    if (initialFamily != null) {
      _familyMemberList.addAll(initialFamily);
    }
    _caregiverGrant = initialCaregiver;
  }

  // Getters
  UserProfile get profile => _profile;
  List<FamilyMember> get familyMembersList =>
      List.unmodifiable(_familyMemberList);
  List<FamilyConnectionRequest> get incomingRequests =>
      List.unmodifiable(_incomingRequests);
  List<FamilyConnectionRequest> get outgoingRequests =>
      List.unmodifiable(_outgoingRequests);
  int get pendingIncomingRequestsCount =>
      _incomingRequests.where((r) => r.status == ConnectionRequestStatus.pending).length;
  CareAccessGrant? get caregiverGrant => _caregiverGrant;
  String get activeSubjectId => _activeSubjectId;
  bool get isLoading => _isLoading;
  bool get isOffline => _isOffline;
  String? get errorMessage => _errorMessage;
  AppPlatformFile? get selectedImage => _selectedImage;

  bool get isMainPatientActive => _activeSubjectId == _profile.id;

  String get activeProfileName {
    if (isMainPatientActive) {
      return _profile.name.isEmpty || _profile.name == 'Not provided'
          ? 'Self'
          : _profile.name;
    }
    final member = _familyMemberList.firstWhere(
      (m) => m.id == _activeSubjectId,
      orElse: () => FamilyMember(
        id: _activeSubjectId,
        name: 'Family Member',
        relation: 'Relative',
      ),
    );
    return member.name;
  }

  set activeProfileName(String name) => switchSubjectByName(name);

  dynamic get activeSubjectImage {
    if (isMainPatientActive) {
      return _selectedImage;
    }
    final member = _familyMemberList.firstWhere(
      (m) => m.id == _activeSubjectId,
      orElse: () => FamilyMember(
        id: _activeSubjectId,
        name: 'Family Member',
        relation: 'Relative',
      ),
    );
    return member.photoUrl;
  }

  /// Backward-compatible map accessor for existing UI widgets
  Map<String, dynamic> get userData {
    return {
      'id': _profile.id,
      'name': _profile.name,
      'email': _profile.email,
      'phone': _profile.phone,
      'dob': _profile.dateOfBirth,
      'height': _profile.height,
      'weight': _profile.weight,
      'gender': _profile.gender,
      'blood': _profile.bloodGroup,
      'imageFile': _selectedImage,
      'allergies': _profile.allergies,
      'chronicConditions': _profile.chronicConditions,
      'photo_url': _profile.photoUrl,
    };
  }

  /// Backward-compatible family member map list with stable IDs
  List<Map<String, dynamic>> get familyMembers {
    final List<Map<String, dynamic>> list = [
      {
        'id': _profile.id,
        'name': _profile.name.isEmpty || _profile.name == 'Not provided'
            ? 'Self'
            : _profile.name,
        'relation': 'Self',
        'isMain': true,
        'imageFile': _selectedImage,
        'records': <dynamic>[],
      },
    ];

    for (final member in _familyMemberList) {
      list.add({
        'id': member.id,
        'name': member.name,
        'relation': member.relation,
        'isMain': member.isMain,
        'is_emergency_contact': member.isEmergencyContact,
        'phone': member.phone,
        'blood': member.bloodGroup,
        'photo_url': member.photoUrl,
        'imageFile': member.imageFile,
        'records': <dynamic>[],
      });
    }

    return list;
  }

  // --- SINGLE SOURCE OF TRUTH: PROFILE / SUBJECT SWITCHING ---

  /// Switches active subject with stable UUID. Never mixes data between subjects.
  void switchSubject(String subjectId) {
    if (_activeSubjectId == subjectId) return;

    _activeSubjectId = subjectId;
    AppLogger.info('Switched active health subject to ID: $subjectId');
    _persistActiveSubject(subjectId);
    DietController.instance.setSubject(subjectId, userId: _profile.id);
    notifyListeners();
  }

  /// Switches active subject back to primary user ('Self')
  void switchSubjectToSelf() => switchSubject(_profile.id);

  void switchSubjectByName(String name) {
    if (name == 'Self' || name == _profile.name) {
      switchSubject(_profile.id);
      return;
    }
    final match = _familyMemberList.firstWhere(
      (m) => m.name.toLowerCase() == name.toLowerCase(),
      orElse: () => FamilyMember(id: '', name: '', relation: ''),
    );
    if (match.id.isNotEmpty) {
      switchSubject(match.id);
    }
  }

  // --- DATA LOADING & PERSISTENCE ---

  Future<void> loadProfile([String? authenticatedUserId]) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    // 1. Cleanup any legacy plaintext keys from previous application releases
    await _secureStorage.cleanupLegacyCache();

    // 2. Load securely cached profile if available
    await _loadFromCache(authenticatedUserId);

    // 3. Fetch remote profile
    final profileResult = await _repository.getProfile();
    profileResult.when(
      success: (p) {
        _profile = p;
        _isOffline = false;
        _saveToCache(p);
      },
      failure: (f) {
        _isOffline = true;
        _errorMessage = f.message;
        AppLogger.warning('Offline mode active for Profile: ${f.message}');
      },
    );

    // 3. Fetch family members
    final familyResult = await _repository.getFamilyMembers();
    familyResult.when(
      success: (members) {
        _familyMemberList.clear();
        _familyMemberList.addAll(members);
      },
      failure: (f) {
        AppLogger.warning('Failed to load family members: ${f.message}');
      },
    );

    // 4. Fetch caregiver grant
    final grantResult = await _repository.getCaregiverGrant();
    grantResult.when(
      success: (grant) {
        _caregiverGrant = grant;
      },
      failure: (f) {
        AppLogger.warning('Failed to load caregiver grant: ${f.message}');
      },
    );

    // 5. Fetch connection requests
    await loadConnectionRequests();

    // 6. Trigger conservative legacy diet migration and synchronize active subject
    final effectiveUserId =
        authenticatedUserId ?? (_profile.isEmpty ? null : _profile.id);
    if (!AppConfig.isDevMocksEnabled &&
        effectiveUserId != null &&
        effectiveUserId.isNotEmpty) {
      // SEC-DIET-01 F01: Never pass current session ID as historical ownership proof.
      // Ambiguous legacy default plans remain unmigrated and unadopted on shared devices.
      await DietController.instance.migrateLegacyPlans(
        userId: effectiveUserId,
        knownSubjectIds: _familyMemberList.map((m) => m.id).toList(),
        trustedHistoricalUserId: null,
      );
      await DietController.instance.setSubject(
        _activeSubjectId,
        userId: effectiveUserId,
      );
    }

    _isLoading = false;
    notifyListeners();
  }

  Future<void> retry() async {
    await loadProfile();
  }

  // --- PATIENT PROFILE EDITING & OPTIMISTIC ROLLBACK ---

  /// Optimistically updates patient profile with automatic rollback on repository failure.
  Future<Result<UserProfile>> updateProfile(
    UserProfile newProfile, {
    AppPlatformFile? imageFile,
  }) async {
    final previousProfile = _profile;
    final previousImage = _selectedImage;

    // 1. Optimistic UI update
    _profile = newProfile;
    if (_activeSubjectId.isEmpty || _activeSubjectId == previousProfile.id) {
      _activeSubjectId = newProfile.id;
    }
    if (imageFile != null) {
      _selectedImage = imageFile;
    }
    _errorMessage = null;
    notifyListeners();

    // 2. Persist to repository
    Result<UserProfile> updateOutcome;
    try {
      final result = await _repository.updateProfile(newProfile);

      updateOutcome = result.when(
        success: (saved) {
          _profile = saved;
          _saveToCache(saved);
          notifyListeners();
          return Result.success(saved);
        },
        failure: (failure) {
          // Rollback optimistic changes on failure
          _profile = previousProfile;
          _selectedImage = previousImage;
          _errorMessage = failure.message;
          notifyListeners();
          AppLogger.error(
            'Profile update failed. Rolled back to previous state.',
            failure.message,
          );
          return Result.failure(failure);
        },
      );
    } catch (e) {
      // Rollback optimistic changes on unhandled exception
      _profile = previousProfile;
      _selectedImage = previousImage;
      _errorMessage = e.toString();
      notifyListeners();
      AppLogger.error(
        'Profile update threw exception. Rolled back to previous state.',
        e.toString(),
      );
      updateOutcome = Result.failure(
        ServerFailure(message: 'Failed to update profile: $e'),
      );
    }
    return updateOutcome;
  }

  /// Adds an allergy with optimistic update and rollback on failure.
  Future<Result<UserProfile>> addAllergy(String allergy) async {
    final trimmed = allergy.trim();
    if (trimmed.isEmpty || _profile.allergies.contains(trimmed)) {
      return Result.success(_profile);
    }
    final updatedList = List<String>.from(_profile.allergies)..add(trimmed);
    return updateProfile(_profile.copyWith(allergies: updatedList));
  }

  /// Removes an allergy with optimistic update and rollback on failure.
  Future<Result<UserProfile>> removeAllergy(String allergy) async {
    if (!_profile.allergies.contains(allergy)) {
      return Result.success(_profile);
    }
    final updatedList = _profile.allergies.where((a) => a != allergy).toList();
    return updateProfile(_profile.copyWith(allergies: updatedList));
  }

  /// Adds a chronic condition with optimistic update and rollback on failure.
  Future<Result<UserProfile>> addChronicCondition(String condition) async {
    final trimmed = condition.trim();
    if (trimmed.isEmpty || _profile.chronicConditions.contains(trimmed)) {
      return Result.success(_profile);
    }
    final updatedList = List<String>.from(_profile.chronicConditions)
      ..add(trimmed);
    return updateProfile(_profile.copyWith(chronicConditions: updatedList));
  }

  /// Removes a chronic condition with optimistic update and rollback on failure.
  Future<Result<UserProfile>> removeChronicCondition(String condition) async {
    if (!_profile.chronicConditions.contains(condition)) {
      return Result.success(_profile);
    }
    final updatedList = _profile.chronicConditions
        .where((c) => c != condition)
        .toList();
    return updateProfile(_profile.copyWith(chronicConditions: updatedList));
  }

  /// Validates profile photo existence, non-empty bytes, size (<= 10MB),
  /// supported extensions (jpg, jpeg, png), binary content signatures,
  /// and format integrity.
  Result<AppPlatformFile> validateProfilePhoto(AppPlatformFile file) {
    // 1. Fail closed if file bytes are missing or empty
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'File data cannot be empty'),
      );
    }

    // 2. Format check (jpg, jpeg, png)
    final typeCheck = Validators.validateFileType(file.name, [
      'jpg',
      'jpeg',
      'png',
    ]);
    if (typeCheck != null) {
      return Result.failure(ValidationFailure(message: typeCheck));
    }

    // 3. Size check (10MB limit)
    final sizeCheck = Validators.validateFileSize(
      bytes.length,
      10 * 1024 * 1024,
    );
    if (sizeCheck != null) {
      return Result.failure(ValidationFailure(message: sizeCheck));
    }

    // 4. Binary signature validation & error response detection
    final binaryResult = BinaryFileValidator.validate(
      bytes,
      claimedFileName: file.name,
    );
    if (!binaryResult.isValid) {
      return Result.failure(
        ValidationFailure(
          message: binaryResult.errorMessage ?? 'Invalid image file.',
        ),
      );
    }

    // 5. Ensure binary signature corresponds to an image format (reject PDFs or other non-images)
    if (binaryResult.type != ValidatedDocumentType.image) {
      return const Result.failure(
        ValidationFailure(
          message: 'File content does not match an image format.',
        ),
      );
    }

    // 6. Cross-check content signature against declared extension
    final signatureError = Validators.validateContentSignature(file.name, bytes);
    if (signatureError != null) {
      return Result.failure(ValidationFailure(message: signatureError));
    }

    // 7. Validate image dimensions before full decompression (max 4096 x 4096, max 16 MP)
    final dimensionResult = BinaryFileValidator.validateImageDimensions(bytes);
    if (!dimensionResult.isValid) {
      return Result.failure(
        ValidationFailure(
          message: dimensionResult.errorMessage ?? 'Invalid image dimensions.',
        ),
      );
    }

    // 8. Verify image is well-formed, complete, and decodable (reject truncated/malformed payloads)
    if (!BinaryFileValidator.isValidImageBytes(bytes)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Corrupted, truncated, or malformed image data.',
        ),
      );
    }

    return Result.success(file);
  }

  // --- FAMILY MANAGEMENT WITH STABLE IDS ---

  Future<Result<FamilyMember>> addFamilyMember(FamilyMember member) async {
    final nameError = Validators.validateFullName(member.name);
    if (nameError != null) {
      return Result.failure(ValidationFailure(message: nameError));
    }

    final result = await _repository.addFamilyMember(member);
    return result.when(
      success: (created) {
        final effective = created.imageFile != null
            ? created
            : created.copyWith(imageFile: member.imageFile);
        _familyMemberList.add(effective);
        notifyListeners();
        return Result.success(effective);
      },
      failure: (failure) {
        return Result.failure(failure);
      },
    );
  }

  Future<Result<FamilyMember>> updateFamilyMember(FamilyMember member) async {
    if (member.name.trim().isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Family member name cannot be empty'),
      );
    }
    final result = await _repository.updateFamilyMember(member);
    return result.when(
      success: (updated) {
        final effective = updated.imageFile != null
            ? updated
            : updated.copyWith(imageFile: member.imageFile);
        final index = _familyMemberList.indexWhere((m) => m.id == effective.id);
        if (index != -1) {
          _familyMemberList[index] = effective;
          notifyListeners();
        }
        return Result.success(effective);
      },
      failure: (failure) {
        return Result.failure(failure);
      },
    );
  }

  Future<Result<void>> removeFamilyMember(String memberId) async {
    final result = await _repository.deleteFamilyMember(memberId);
    if (result.isSuccess) {
      _familyMemberList.removeWhere((m) => m.id == memberId);
      // If the removed member was the active subject, switch back to main profile
      if (_activeSubjectId == memberId) {
        _activeSubjectId = _profile.id;
        await DietController.instance.setSubject(_profile.id, userId: _profile.id);
      }
      await DietController.instance.deletePlanForSubject(_profile.id, memberId);
      notifyListeners();
      return const Result.success(null);
    } else {
      return Result.failure(result.failureOrNull!);
    }
  }

  // --- FAMILY CARE CONNECTION (MUTUAL CONSENT WORKFLOWS) ---

  Future<void> loadConnectionRequests() async {
    final incomingRes = await _repository.getIncomingConnectionRequests();
    incomingRes.when(
      success: (reqs) {
        _incomingRequests.clear();
        _incomingRequests.addAll(reqs);
      },
      failure: (f) {
        AppLogger.warning('Failed to load incoming requests: ${f.message}');
      },
    );

    final outgoingRes = await _repository.getOutgoingConnectionRequests();
    outgoingRes.when(
      success: (reqs) {
        _outgoingRequests.clear();
        _outgoingRequests.addAll(reqs);
      },
      failure: (f) {
        AppLogger.warning('Failed to load outgoing requests: ${f.message}');
      },
    );
    notifyListeners();
  }

  Future<Result<UserPublicProfile?>> lookupUserByNurovedId(String nurovedId) {
    return _repository.lookupUserByNurovedId(nurovedId);
  }

  Future<Result<FamilyConnectionRequest>> sendConnectionRequest({
    required String recipientNurovedId,
    required String relation,
  }) async {
    final result = await _repository.sendConnectionRequest(
      recipientNurovedId: recipientNurovedId,
      relation: relation,
    );
    return result.when(
      success: (req) {
        _outgoingRequests.removeWhere((r) => r.id == req.id);
        _outgoingRequests.insert(0, req);
        notifyListeners();
        return Result.success(req);
      },
      failure: (f) => Result.failure(f),
    );
  }

  Future<Result<FamilyMember>> acceptConnectionRequest(
    String requestId, {
    required String reciprocalRelation,
  }) async {
    final result = await _repository.acceptConnectionRequest(
      requestId,
      reciprocalRelation: reciprocalRelation,
    );
    return result.when(
      success: (member) {
        _familyMemberList.removeWhere((m) => m.id == member.id);
        _familyMemberList.add(member);
        final reqIdx = _incomingRequests.indexWhere((r) => r.id == requestId);
        if (reqIdx != -1) {
          _incomingRequests[reqIdx] = _incomingRequests[reqIdx].copyWith(
            status: ConnectionRequestStatus.accepted,
            updatedAt: DateTime.now(),
          );
        }
        notifyListeners();
        return Result.success(member);
      },
      failure: (f) => Result.failure(f),
    );
  }

  Future<Result<void>> rejectConnectionRequest(String requestId) async {
    final result = await _repository.rejectConnectionRequest(requestId);
    return result.when(
      success: (_) {
        final reqIdx = _incomingRequests.indexWhere((r) => r.id == requestId);
        if (reqIdx != -1) {
          _incomingRequests[reqIdx] = _incomingRequests[reqIdx].copyWith(
            status: ConnectionRequestStatus.rejected,
            updatedAt: DateTime.now(),
          );
        }
        notifyListeners();
        return const Result.success(null);
      },
      failure: (f) => Result.failure(f),
    );
  }

  Future<Result<void>> cancelConnectionRequest(String requestId) async {
    final result = await _repository.cancelConnectionRequest(requestId);
    return result.when(
      success: (_) {
        final reqIdx = _outgoingRequests.indexWhere((r) => r.id == requestId);
        if (reqIdx != -1) {
          _outgoingRequests[reqIdx] = _outgoingRequests[reqIdx].copyWith(
            status: ConnectionRequestStatus.cancelled,
            updatedAt: DateTime.now(),
          );
        }
        notifyListeners();
        return const Result.success(null);
      },
      failure: (f) => Result.failure(f),
    );
  }

  // --- CAREGIVER RELATIONSHIP & SCOPES ---

  Future<Result<CareAccessGrant>> inviteCaregiver({
    required String email,
    required String name,
    required List<String> scopes,
    String accessType = 'view_only',
    String purpose = 'Continuity of diabetes care',
    Duration duration = const Duration(days: 30),
  }) async {
    final emailError = Validators.validateEmail(email);
    if (emailError != null) {
      return Result.failure(ValidationFailure(message: emailError));
    }
    if (name.trim().isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Caregiver name cannot be empty'),
      );
    }
    if (scopes.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'At least one resource scope is required'),
      );
    }

    final result = await _repository.inviteCaregiver(
      email: email,
      name: name,
      scopes: scopes,
      accessType: accessType,
      purpose: purpose,
      duration: duration,
    );

    return result.when(
      success: (grant) {
        _caregiverGrant = grant;
        notifyListeners();
        return Result.success(grant);
      },
      failure: (f) => Result.failure(f),
    );
  }

  Future<Result<CareAccessGrant>> acceptCaregiverInvite(String grantId) async {
    final result = await _repository.acceptCaregiverInvite(grantId);
    return result.when(
      success: (grant) {
        _caregiverGrant = grant;
        notifyListeners();
        return Result.success(grant);
      },
      failure: (f) => Result.failure(f),
    );
  }

  Future<Result<CareAccessGrant>> updateCaregiverScopes(
    String grantId,
    List<String> scopes,
  ) async {
    if (scopes.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'At least one resource scope is required'),
      );
    }
    final result = await _repository.updateCaregiverScopes(grantId, scopes);
    return result.when(
      success: (grant) {
        _caregiverGrant = grant;
        notifyListeners();
        return Result.success(grant);
      },
      failure: (f) => Result.failure(f),
    );
  }

  Future<Result<void>> revokeCaregiver(String grantId) async {
    final result = await _repository.revokeCaregiver(grantId);
    return result.when(
      success: (_) {
        if (_caregiverGrant != null && _caregiverGrant!.id == grantId) {
          _caregiverGrant = _caregiverGrant!.copyWith(
            status: 'revoked',
            revokedAt: DateTime.now(),
          );
        }
        notifyListeners();
        return const Result.success(null);
      },
      failure: (f) => Result.failure(f),
    );
  }

  // --- HELPERS & COMPATIBILITY METHODS ---

  Future<void> navigateToEdit(
    BuildContext context,
    VoidCallback onUpdate,
  ) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => EditProfileScreen(initialData: userData),
      ),
    );

    if (result != null && result is Map<String, dynamic>) {
      final updatedProfile = UserProfile(
        id: _profile.id,
        name: result['name'] ?? _profile.name,
        email: result['email'] ?? _profile.email,
        phone: result['phone'] ?? _profile.phone,
        dateOfBirth: result['dob'] ?? _profile.dateOfBirth,
        height: result['height'] ?? _profile.height,
        weight: result['weight'] ?? _profile.weight,
        gender: result['gender'] ?? _profile.gender,
        bloodGroup: result['blood'] ?? _profile.bloodGroup,
        allergies: List<String>.from(result['allergies'] ?? _profile.allergies),
        chronicConditions: List<String>.from(
          result['chronicConditions'] ?? _profile.chronicConditions,
        ),
        photoUrl: _profile.photoUrl,
        createdAt: _profile.createdAt,
        updatedAt: DateTime.now(),
      );

      final img = result['imageFile'] is AppPlatformFile
          ? result['imageFile'] as AppPlatformFile
          : null;

      final updateResult = await updateProfile(updatedProfile, imageFile: img);
      if (updateResult.isSuccess) {
        onUpdate();
      }
    }
  }

  void addRecordToProfile(String name, Map<String, dynamic> record) {
    AppLogger.info('Record added to profile: $name');
  }

  Future<void> logout() async {
    AppLogger.info('User logged out from profile');
    final userId = _profile.id;
    final knownFamilyIds = _familyMemberList.map((m) => m.id).toList();
    _selectedImage = null;
    _familyMemberList.clear();
    _incomingRequests.clear();
    _outgoingRequests.clear();
    _caregiverGrant = null;
    await clearCache(userId);
    await DietController.instance.clearAllForUser(
      userId,
      additionalSubjectIds: knownFamilyIds,
    );
    _profile = UserProfile.empty();
    _activeSubjectId = _profile.id;
    notifyListeners();
  }

  String calculateAge() {
    try {
      String dobStr = _profile.dateOfBirth;
      if (dobStr.isEmpty || dobStr == 'Not provided') return 'N/A';

      List<String> parts = dobStr.split('/');
      if (parts.length != 3) return 'N/A';

      int day = int.parse(parts[0]);
      int month = int.parse(parts[1]);
      int year = int.parse(parts[2]);

      DateTime birthDate = DateTime(year, month, day);
      DateTime today = DateTime.now();
      int age = today.year - birthDate.year;

      if (today.month < birthDate.month ||
          (today.month == birthDate.month && today.day < birthDate.day)) {
        age--;
      }
      return '$age years';
    } catch (e) {
      return 'N/A';
    }
  }

  // --- INTERNAL CACHE HELPERS ---

  Future<void> _saveToCache(UserProfile p) async {
    // Keep synthetic profiles strictly in-memory during dev mock QA (SEC-DEV-01)
    if (AppConfig.isDevMocksEnabled) return;
    if (p.isEmpty || p.id.isEmpty || p.id == 'Not provided') return;

    try {
      await _secureStorage.saveProfile(p.id, p);
    } catch (e) {
      AppLogger.warning('Failed to write secure profile cache: $e');
    }
  }

  Future<void> _loadFromCache([String? authenticatedUserId]) async {
    // Keep synthetic profiles strictly in-memory during dev mock QA (SEC-DEV-01)
    if (AppConfig.isDevMocksEnabled) return;

    try {
      final effectiveId =
          authenticatedUserId ?? (_profile.isEmpty ? null : _profile.id);
      if (effectiveId != null &&
          effectiveId.isNotEmpty &&
          effectiveId != 'Not provided') {
        final cached = await _secureStorage.getProfile(effectiveId);
        if (cached != null) {
          _profile = cached;
        }
      }

      // Non-clinical preference for active subject restored safely
      final prefs = await SharedPreferences.getInstance();
      final lastSubject = prefs.getString('last_active_subject_id');
      if (lastSubject != null && lastSubject.isNotEmpty) {
        final isValidSubject = lastSubject == _profile.id ||
            _familyMemberList.any((m) => m.id == lastSubject);
        if (isValidSubject) {
          _activeSubjectId = lastSubject;
        } else {
          _activeSubjectId = _profile.id;
        }
      } else {
        _activeSubjectId = _profile.id;
      }
    } catch (e) {
      AppLogger.warning('Failed to load secure profile cache: $e');
    }
  }

  Future<void> _persistActiveSubject(String id) async {
    if (AppConfig.isDevMocksEnabled) return;
    // Validate that id belongs to primary profile or known family member
    if (id != _profile.id && !_familyMemberList.any((m) => m.id == id)) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_active_subject_id', id);
    } catch (e) {
      AppLogger.warning('Failed to persist active subject: $e');
    }
  }

  /// Clears persistent profile cache from secure storage upon user logout or account deletion.
  Future<void> clearCache([String? userIdToClear]) async {
    try {
      final userId = userIdToClear ?? _profile.id;
      if (userId.isNotEmpty && userId != 'Not provided') {
        await _secureStorage.deleteProfile(userId);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('last_active_subject_id');
      await _secureStorage.cleanupLegacyCache(preferences: prefs);
    } catch (e) {
      AppLogger.warning('Failed to clear profile cache: $e');
    }
  }
}
