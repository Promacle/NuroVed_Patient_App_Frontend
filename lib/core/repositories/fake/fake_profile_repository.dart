import '../../config/app_config.dart';
import '../../errors/failures.dart';
import '../../models/care_access_grant.dart';
import '../../models/family_connection_request.dart';
import '../../models/family_member.dart';
import '../../models/user_profile.dart';
import '../../models/user_public_profile.dart';
import '../../services/qr_payload_service.dart';
import '../../utils/result.dart';
import '../../utils/uuid_generator.dart';
import '../auth_repository.dart';
import '../profile_repository.dart';

/// In-memory fake implementation of [ProfileRepository] for unit tests.
class FakeProfileRepository implements ProfileRepository {
  static final UserProfile defaultTestProfile = UserProfile(
    id: 'test-user-uuid-1',
    name: 'Test Patient',
    email: 'test@example.com',
    phone: '+91 99999 00000',
    dateOfBirth: '01/01/1990',
    gender: 'Male',
    height: '175',
    weight: '70',
    bloodGroup: 'O+',
    allergies: const ['Penicillin'],
    chronicConditions: const ['Asthma'],
    createdAt: DateTime(2025, 1, 1),
    updatedAt: DateTime(2025, 1, 1),
  );

  static final List<FamilyMember> defaultTestFamily = const [
    FamilyMember(
      id: 'family-member-uuid-1',
      name: 'Sunita Patel',
      relation: 'Spouse',
      phone: '+91 99999 11111',
      bloodGroup: 'A+',
      isEmergencyContact: true,
    ),
    FamilyMember(
      id: 'family-member-uuid-2',
      name: 'Aarav Patel',
      relation: 'Child',
      phone: '+91 99999 22222',
      bloodGroup: 'O+',
      isEmergencyContact: false,
    ),
  ];

  static List<FamilyConnectionRequest> get defaultTestRequests => [
    FamilyConnectionRequest(
      id: 'req-ramesh-1',
      senderId: '88214402-1234-4222-8111-1234567890ab',
      senderName: 'Ramesh Patel',
      senderNurovedId: 'NV-8821-4402',
      recipientId: 'test-user-uuid-1',
      recipientName: 'Test Patient',
      recipientNurovedId: 'NV-1234-5678',
      relation: 'Parent',
      status: ConnectionRequestStatus.pending,
      createdAt: DateTime(2026, 1, 15, 10, 30),
    ),
  ];

  final AuthRepository? authRepository;
  UserProfile _profile;
  final List<FamilyMember> _familyMembers = [];
  final List<FamilyConnectionRequest> _connectionRequests = [];
  final List<UserProfile> _registeredUsers = [];
  CareAccessGrant? _caregiverGrant;
  bool shouldFail = false;

  FakeProfileRepository({
    this.authRepository,
    UserProfile? initialProfile,
    List<FamilyMember>? initialFamily,
    List<FamilyConnectionRequest>? initialRequests,
    List<UserProfile>? initialRegisteredUsers,
    CareAccessGrant? initialCaregiver,
  }) : _profile = initialProfile ?? UserProfile.empty() {
    if (AppConfig.isReleaseMode) {
      throw StateError(
        'FakeProfileRepository is prohibited in release mode.',
      );
    }
    if (initialFamily != null) {
      _familyMembers.addAll(initialFamily);
    }
    if (initialRequests != null) {
      _connectionRequests.addAll(initialRequests);
    }
    if (initialRegisteredUsers != null) {
      _registeredUsers.addAll(initialRegisteredUsers);
    }
    _initRegisteredUsers();
    _caregiverGrant = initialCaregiver;
  }

  void _initRegisteredUsers() {
    // Seed standard registered test users if none provided
    if (_registeredUsers.isEmpty) {
      _registeredUsers.addAll([
        UserProfile(
          id: '88214402-1234-4222-8111-1234567890ab',
          name: 'Ramesh Patel',
          email: 'ramesh.patel@example.com',
          phone: '+919876543220',
          dateOfBirth: '15/08/1958',
          gender: 'Male',
          height: '172',
          weight: '70',
          bloodGroup: 'B+',
          allergies: const ['Peanuts'],
          chronicConditions: const ['Hypertension'],
        ),
        UserProfile(
          id: '12345678-5678-4222-8222-1234567890cd',
          name: 'Priya Sharma',
          email: 'priya.sharma@example.com',
          phone: '+919876543221',
          dateOfBirth: '22/04/1985',
          gender: 'Female',
          height: '165',
          weight: '58',
          bloodGroup: 'O+',
          allergies: const [],
          chronicConditions: const ['Diabetes'],
        ),
        UserProfile(
          id: '99990000-9999-4999-8999-1234567890ef',
          name: 'Dr. Amit Shah',
          email: 'amit.shah@example.com',
          phone: '+919876543222',
          dateOfBirth: '10/11/1975',
          gender: 'Male',
          height: '175',
          weight: '78',
          bloodGroup: 'A+',
          allergies: const [],
          chronicConditions: const [],
        ),
      ]);
    }
  }

  void registerUser(UserProfile user) {
    _registeredUsers.removeWhere((u) => u.id == user.id);
    _registeredUsers.add(user);
  }

  void addConnectionRequestForTest(FamilyConnectionRequest request) {
    _connectionRequests.removeWhere((r) => r.id == request.id);
    _connectionRequests.add(request);
  }

  @override
  Future<Result<UserProfile>> getProfile() async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to retrieve profile'),
      );
    }
    if (_profile.isEmpty && authRepository?.currentUser != null) {
      _profile = authRepository!.currentUser!;
    }
    return Result.success(_profile);
  }

  @override
  Future<Result<UserProfile>> updateProfile(UserProfile profile) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to update profile'),
      );
    }
    _profile = profile.copyWith(updatedAt: DateTime.now());
    return Result.success(_profile);
  }

  @override
  Future<Result<List<FamilyMember>>> getFamilyMembers() async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to retrieve family members'),
      );
    }
    return Result.success(List.unmodifiable(_familyMembers));
  }

  @override
  Future<Result<FamilyMember>> addFamilyMember(FamilyMember member) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to add family member'),
      );
    }
    final created = member.id.isEmpty
        ? member.copyWith(id: UuidGenerator.v4())
        : member;
    _familyMembers.add(created);
    return Result.success(created);
  }

  @override
  Future<Result<FamilyMember>> updateFamilyMember(FamilyMember member) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to update family member'),
      );
    }
    final index = _familyMembers.indexWhere((m) => m.id == member.id);
    if (index == -1) {
      return const Result.failure(
        NotFoundFailure(message: 'Family member not found'),
      );
    }
    _familyMembers[index] = member;
    return Result.success(member);
  }

  @override
  Future<Result<void>> deleteFamilyMember(String memberId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to delete family member'),
      );
    }
    _familyMembers.removeWhere((m) => m.id == memberId);
    return const Result.success(null);
  }

  // --- FAMILY CARE CONNECTION (MUTUAL USER-TO-USER) ---

  @override
  Future<Result<UserPublicProfile?>> lookupUserByNurovedId(String nurovedId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'User lookup failed'),
      );
    }

    final clean = nurovedId.trim().toUpperCase();

    // 1. Validate canonical format (NV-XXXX-XXXX hexadecimal)
    if (!QrPayloadService.isValidNurovedId(clean)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid NuroVed ID format. Expected format: NV-XXXX-XXXX (hexadecimal)',
          code: 'INVALID_FORMAT',
        ),
      );
    }

    // 2. Exact match only (No substring / contains, no partial ID, no raw UUID fallback)
    if (_profile.nurovedId.toUpperCase() == clean) {
      return Result.success(
        UserPublicProfile(
          userId: _profile.id,
          nurovedId: _profile.nurovedId,
          displayName: _profile.name.isEmpty || _profile.name == 'Not provided'
              ? 'Self'
              : _profile.name,
          photoUrl: _profile.photoUrl,
        ),
      );
    }

    // Check registered accounts
    for (final user in _registeredUsers) {
      if (user.nurovedId.toUpperCase() == clean) {
        return Result.success(
          UserPublicProfile(
            userId: user.id,
            nurovedId: user.nurovedId,
            displayName: user.name,
            photoUrl: user.photoUrl,
          ),
        );
      }
    }

    return const Result.success(null);
  }

  @override
  Future<Result<FamilyConnectionRequest>> sendConnectionRequest({
    required String recipientNurovedId,
    required String relation,
  }) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to send connection request'),
      );
    }

    final lookup = await lookupUserByNurovedId(recipientNurovedId);
    if (!lookup.isSuccess || lookup.dataOrNull == null) {
      return Result.failure(
        NotFoundFailure(message: 'No registered user found with ID: $recipientNurovedId'),
      );
    }

    final target = lookup.dataOrNull!;

    // 1. Prevent self-connection
    if (target.userId == _profile.id) {
      return const Result.failure(
        ValidationFailure(
          message: 'You cannot send a connection request to your own account',
        ),
      );
    }

    // 2. Prevent already connected
    if (_familyMembers.any((m) => m.id == target.userId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'You are already connected with this user',
        ),
      );
    }

    // 3. Prevent duplicate pending requests in either direction
    final hasPending = _connectionRequests.any(
      (r) =>
          r.status == ConnectionRequestStatus.pending &&
          ((r.senderId == _profile.id && r.recipientId == target.userId) ||
              (r.senderId == target.userId && r.recipientId == _profile.id)),
    );
    if (hasPending) {
      return const Result.failure(
        ValidationFailure(
          message: 'A connection request is already pending with this user',
        ),
      );
    }

    final request = FamilyConnectionRequest(
      id: UuidGenerator.v4(),
      senderId: _profile.id,
      senderName: _profile.name.isEmpty || _profile.name == 'Not provided'
          ? 'NuroVed Patient'
          : _profile.name,
      senderNurovedId: _profile.nurovedId,
      senderPhotoUrl: _profile.photoUrl,
      recipientId: target.userId,
      recipientName: target.displayName,
      recipientNurovedId: target.nurovedId,
      relation: relation,
      status: ConnectionRequestStatus.pending,
      createdAt: DateTime.now(),
    );

    _connectionRequests.add(request);
    return Result.success(request);
  }

  @override
  Future<Result<List<FamilyConnectionRequest>>> getIncomingConnectionRequests() async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to retrieve incoming requests'),
      );
    }
    final incoming = _connectionRequests
        .where((r) => r.recipientId == _profile.id)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return Result.success(List.unmodifiable(incoming));
  }

  @override
  Future<Result<List<FamilyConnectionRequest>>> getOutgoingConnectionRequests() async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to retrieve outgoing requests'),
      );
    }
    final outgoing = _connectionRequests
        .where((r) => r.senderId == _profile.id)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return Result.success(List.unmodifiable(outgoing));
  }

  @override
  Future<Result<FamilyMember>> acceptConnectionRequest(
    String requestId, {
    required String reciprocalRelation,
  }) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to accept connection request'),
      );
    }

    final index = _connectionRequests.indexWhere(
      (r) => r.id == requestId && r.recipientId == _profile.id,
    );
    if (index == -1) {
      return const Result.failure(
        NotFoundFailure(message: 'Connection request not found'),
      );
    }

    final req = _connectionRequests[index];
    if (req.status != ConnectionRequestStatus.pending) {
      return Result.failure(
        ValidationFailure(message: 'Request is already ${req.status.name}'),
      );
    }

    // Reciprocal acceptance
    _connectionRequests[index] = req.copyWith(
      status: ConnectionRequestStatus.accepted,
      updatedAt: DateTime.now(),
    );

    final effectiveRelation = reciprocalRelation.trim().isEmpty
        ? req.relation
        : reciprocalRelation.trim();

    final newMember = FamilyMember(
      id: req.senderId,
      name: req.senderName,
      relation: effectiveRelation,
      isMain: false,
      photoUrl: req.senderPhotoUrl,
      memberUserId: req.senderId,
      nurovedId: req.senderNurovedId,
    );

    _familyMembers.removeWhere((m) => m.id == req.senderId);
    _familyMembers.add(newMember);

    return Result.success(newMember);
  }

  @override
  Future<Result<void>> rejectConnectionRequest(String requestId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to reject connection request'),
      );
    }

    final index = _connectionRequests.indexWhere(
      (r) => r.id == requestId && r.recipientId == _profile.id,
    );
    if (index == -1) {
      return const Result.failure(
        NotFoundFailure(message: 'Connection request not found'),
      );
    }

    _connectionRequests[index] = _connectionRequests[index].copyWith(
      status: ConnectionRequestStatus.rejected,
      updatedAt: DateTime.now(),
    );
    return const Result.success(null);
  }

  @override
  Future<Result<void>> cancelConnectionRequest(String requestId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to cancel connection request'),
      );
    }

    final index = _connectionRequests.indexWhere(
      (r) => r.id == requestId && r.senderId == _profile.id,
    );
    if (index == -1) {
      return const Result.failure(
        NotFoundFailure(message: 'Connection request not found'),
      );
    }

    _connectionRequests[index] = _connectionRequests[index].copyWith(
      status: ConnectionRequestStatus.cancelled,
      updatedAt: DateTime.now(),
    );
    return const Result.success(null);
  }

  // --- CAREGIVER GRANTS ---

  @override
  Future<Result<CareAccessGrant?>> getCaregiverGrant() async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to retrieve caregiver grant'),
      );
    }
    return Result.success(_caregiverGrant);
  }

  @override
  Future<Result<CareAccessGrant>> inviteCaregiver({
    required String email,
    required String name,
    required List<String> scopes,
    String accessType = 'view_only',
    String purpose = 'Continuity of diabetes care',
    Duration duration = const Duration(days: 30),
  }) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to invite caregiver'),
      );
    }
    final grant = CareAccessGrant.createPending(
      patientId: _profile.id,
      granteeEmail: email,
      granteeName: name,
      scopes: scopes,
      accessType: accessType,
      purpose: purpose,
      duration: duration,
    );
    _caregiverGrant = grant;
    return Result.success(grant);
  }

  @override
  Future<Result<CareAccessGrant>> acceptCaregiverInvite(String grantId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to accept caregiver invite'),
      );
    }
    if (_caregiverGrant == null || _caregiverGrant!.id != grantId) {
      return const Result.failure(
        NotFoundFailure(message: 'Caregiver grant not found'),
      );
    }
    final accepted = _caregiverGrant!.copyWith(status: 'active');
    _caregiverGrant = accepted;
    return Result.success(accepted);
  }

  @override
  Future<Result<CareAccessGrant>> updateCaregiverScopes(
    String grantId,
    List<String> scopes,
  ) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to update caregiver scopes'),
      );
    }
    if (_caregiverGrant == null || _caregiverGrant!.id != grantId) {
      return const Result.failure(
        NotFoundFailure(message: 'Caregiver grant not found'),
      );
    }
    final updated = _caregiverGrant!.copyWith(
      scopes: List.unmodifiable(scopes),
    );
    _caregiverGrant = updated;
    return Result.success(updated);
  }

  @override
  Future<Result<void>> revokeCaregiver(String grantId) async {
    if (shouldFail) {
      return const Result.failure(
        ServerFailure(message: 'Failed to revoke caregiver'),
      );
    }
    if (_caregiverGrant == null || _caregiverGrant!.id != grantId) {
      return const Result.failure(
        NotFoundFailure(message: 'Caregiver grant not found'),
      );
    }
    _caregiverGrant = _caregiverGrant!.copyWith(
      status: 'revoked',
      revokedAt: DateTime.now(),
    );
    return const Result.success(null);
  }
}
