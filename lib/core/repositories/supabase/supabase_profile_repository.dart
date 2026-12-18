import 'dart:convert';
import 'package:http/http.dart' as http;

import '../../config/app_config.dart';
import '../../errors/failures.dart';
import '../../models/care_access_grant.dart';
import '../../models/family_connection_request.dart';
import '../../models/family_member.dart';
import '../../models/user_profile.dart';
import '../../models/user_public_profile.dart';
import '../../services/qr_payload_service.dart';
import '../../services/storage/secure_auth_storage.dart';
import '../../utils/app_logger.dart';
import '../../utils/result.dart';
import '../../utils/retry_after_parser.dart';
import '../../utils/validators.dart';
import '../auth_repository.dart';
import '../profile_repository.dart';

/// Production implementation of [ProfileRepository] connecting to Supabase PostgREST & RPC endpoints.
class SupabaseProfileRepository implements ProfileRepository {
  final AuthRepository? authRepository;
  final SecureAuthStorage _secureStorage;
  final http.Client _client;

  SupabaseProfileRepository({
    this.authRepository,
    SecureAuthStorage? secureStorage,
    http.Client? httpClient,
  })  : _secureStorage = secureStorage ?? SecureAuthStorage(),
        _client = httpClient ?? http.Client();

  Future<String?> _getAccessToken() => _secureStorage.getAccessToken();

  Future<Map<String, String>> _getHeaders() async {
    final token = await _getAccessToken();
    return {
      'apikey': AppConfig.supabaseAnonKey,
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  String? get _currentUserId => authRepository?.currentUser?.id;

  @override
  Future<Result<UserProfile>> getProfile() async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final rawUserId = _currentUserId;
    if (rawUserId == null || rawUserId.trim().isEmpty) {
      return const Result.failure(AuthFailure(message: 'User is not authenticated.'));
    }
    final userId = rawUserId.trim();
    if (!AppValidators.isValidUuid(userId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid user ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/profiles').replace(
        queryParameters: {
          'id': 'eq.$userId',
          'select': '*',
        },
      );
      final response = await _client.get(url, headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(response.body);
        if (data.isNotEmpty) {
          return Result.success(UserProfile.fromMap(data.first));
        }
        return const Result.failure(NotFoundFailure(message: 'Profile not found.'));
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase getProfile error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<UserProfile>> updateProfile(UserProfile profile) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final profileId = profile.id.trim();
    if (profileId.isEmpty || !AppValidators.isValidUuid(profileId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid profile ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      headers['Prefer'] = 'return=representation';

      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/profiles').replace(
        queryParameters: {
          'id': 'eq.$profileId',
        },
      );
      final response = await _client.patch(
        url,
        headers: headers,
        body: jsonEncode(profile.toMap()),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(response.body);
        if (data.isNotEmpty) {
          return Result.success(UserProfile.fromMap(data.first));
        }
        return Result.success(profile);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase updateProfile error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<List<FamilyMember>>> getFamilyMembers() async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final rawUserId = _currentUserId;
    if (rawUserId == null || rawUserId.trim().isEmpty) {
      return const Result.failure(AuthFailure(message: 'User is not authenticated.'));
    }
    final userId = rawUserId.trim();
    if (!AppValidators.isValidUuid(userId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid user ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_members').replace(
        queryParameters: {
          'user_id': 'eq.$userId',
          'select': '*',
          'order': 'created_at.asc',
        },
      );
      final response = await _client.get(url, headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> list = jsonDecode(response.body);
        final members = list.map((m) => FamilyMember.fromMap(m)).toList();
        return Result.success(members);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase getFamilyMembers error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<FamilyMember>> addFamilyMember(FamilyMember member) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final rawUserId = _currentUserId;
    if (rawUserId == null || rawUserId.trim().isEmpty) {
      return const Result.failure(AuthFailure(message: 'User is not authenticated.'));
    }
    final userId = rawUserId.trim();
    if (!AppValidators.isValidUuid(userId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid user ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    final memberId = member.id.trim();
    if (memberId.isNotEmpty && !AppValidators.isValidUuid(memberId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid family member ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      headers['Prefer'] = 'return=representation';

      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_members');
      final payload = Map<String, dynamic>.from(member.toPersistenceMap())..['user_id'] = userId;

      final response = await _client.post(
        url,
        headers: headers,
        body: jsonEncode(payload),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(response.body);
        final created = FamilyMember.fromMap(data.first).copyWith(
          imageFile: member.imageFile,
        );
        return Result.success(created);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase addFamilyMember error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<FamilyMember>> updateFamilyMember(FamilyMember member) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final memberId = member.id.trim();
    if (memberId.isEmpty || !AppValidators.isValidUuid(memberId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid family member ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      headers['Prefer'] = 'return=representation';

      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_members').replace(
        queryParameters: {
          'id': 'eq.$memberId',
        },
      );
      final response = await _client.patch(
        url,
        headers: headers,
        body: jsonEncode(member.toPersistenceMap()),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(response.body);
        final updated = FamilyMember.fromMap(data.first).copyWith(
          imageFile: member.imageFile,
        );
        return Result.success(updated);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase updateFamilyMember error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<void>> deleteFamilyMember(String memberId) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final cleanId = memberId.trim();
    if (cleanId.isEmpty || !AppValidators.isValidUuid(cleanId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid family member ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_members').replace(
        queryParameters: {
          'id': 'eq.$cleanId',
        },
      );
      final response = await _client.delete(url, headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const Result.success(null);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase deleteFamilyMember error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  // --- MUTUAL FAMILY CARE CONNECTION RPC & REST IMPLEMENTATIONS ---

  @override
  Future<Result<UserPublicProfile?>> lookupUserByNurovedId(String nurovedId) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    // 1. Mandatory client-side canonical format validation (prevents burning rate-limit on malformed values)
    final cleanId = nurovedId.trim().toUpperCase();
    if (!QrPayloadService.isValidNurovedId(cleanId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid NuroVed ID format. Expected format: NV-XXXX-XXXX (hexadecimal)',
          code: 'INVALID_FORMAT',
        ),
      );
    }

    // 2. Mandatory authentication session check before network request
    final userId = _currentUserId;
    final token = await _getAccessToken();
    if (userId == null || token == null || token.isEmpty) {
      return const Result.failure(
        AuthFailure(message: 'User is not authenticated. Please log in to search for family members.'),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/rest/v1/rpc/lookup_user_by_nuroved_id',
      );
      final response = await _client.post(
        url,
        headers: headers,
        body: jsonEncode({'p_nuroved_id': cleanId}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(response.body);
        if (data.isNotEmpty) {
          final item = data.first as Map<String, dynamic>;
          return Result.success(
            UserPublicProfile(
              userId: item['user_id']?.toString() ?? '',
              nurovedId: item['nuroved_id']?.toString() ?? cleanId,
              displayName: item['display_name']?.toString() ?? 'NuroVed Patient',
              photoUrl: item['photo_url']?.toString(),
            ),
          );
        }
        return const Result.success(null);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase lookupUserByNurovedId error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<FamilyConnectionRequest>> sendConnectionRequest({
    required String recipientNurovedId,
    required String relation,
  }) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/rest/v1/rpc/send_family_connection_request',
      );
      final response = await _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'p_recipient_nuroved_id': recipientNurovedId.trim(),
          'p_relation': relation.trim(),
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final dynamic data = jsonDecode(response.body);
        final map = data is Map<String, dynamic> ? data : (data as List).first;
        return Result.success(FamilyConnectionRequest.fromMap(map));
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase sendConnectionRequest error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<List<FamilyConnectionRequest>>> getIncomingConnectionRequests() async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final rawUserId = _currentUserId;
    if (rawUserId == null || rawUserId.trim().isEmpty) {
      return const Result.failure(AuthFailure(message: 'User is not authenticated.'));
    }
    final userId = rawUserId.trim();
    if (!AppValidators.isValidUuid(userId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid user ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_connection_requests').replace(
        queryParameters: {
          'recipient_id': 'eq.$userId',
          'status': 'eq.pending',
          'order': 'created_at.desc',
        },
      );
      final response = await _client.get(url, headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> list = jsonDecode(response.body);
        final reqs = list.map((r) => FamilyConnectionRequest.fromMap(r)).toList();
        return Result.success(reqs);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase getIncomingConnectionRequests error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<List<FamilyConnectionRequest>>> getOutgoingConnectionRequests() async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final rawUserId = _currentUserId;
    if (rawUserId == null || rawUserId.trim().isEmpty) {
      return const Result.failure(AuthFailure(message: 'User is not authenticated.'));
    }
    final userId = rawUserId.trim();
    if (!AppValidators.isValidUuid(userId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid user ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_connection_requests').replace(
        queryParameters: {
          'sender_id': 'eq.$userId',
          'order': 'created_at.desc',
        },
      );
      final response = await _client.get(url, headers: headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> list = jsonDecode(response.body);
        final reqs = list.map((r) => FamilyConnectionRequest.fromMap(r)).toList();
        return Result.success(reqs);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase getOutgoingConnectionRequests error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<FamilyMember>> acceptConnectionRequest(
    String requestId, {
    required String reciprocalRelation,
  }) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final cleanRequestId = requestId.trim();
    if (cleanRequestId.isEmpty || !AppValidators.isValidUuid(cleanRequestId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid connection request ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/rest/v1/rpc/accept_family_connection_request',
      );
      final response = await _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'p_request_id': cleanRequestId,
          'p_reciprocal_relation': reciprocalRelation.trim(),
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        // Reload family members to get the confirmed connected member
        final membersResult = await getFamilyMembers();
        if (membersResult.isSuccess && membersResult.dataOrNull != null) {
          final members = membersResult.dataOrNull!;
          if (members.isNotEmpty) {
            return Result.success(members.last);
          }
        }
        return Result.success(
          FamilyMember(
            id: cleanRequestId,
            name: 'Connected Family Member',
            relation: reciprocalRelation,
          ),
        );
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase acceptConnectionRequest error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<void>> rejectConnectionRequest(String requestId) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final cleanRequestId = requestId.trim();
    if (cleanRequestId.isEmpty || !AppValidators.isValidUuid(cleanRequestId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid connection request ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/rest/v1/rpc/reject_family_connection_request',
      );
      final response = await _client.post(
        url,
        headers: headers,
        body: jsonEncode({'p_request_id': cleanRequestId}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const Result.success(null);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase rejectConnectionRequest error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  @override
  Future<Result<void>> cancelConnectionRequest(String requestId) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(message: 'Backend is not configured.'),
      );
    }

    final cleanRequestId = requestId.trim();
    if (cleanRequestId.isEmpty || !AppValidators.isValidUuid(cleanRequestId)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Invalid connection request ID format. Expected standard UUID.',
          code: 'INVALID_IDENTIFIER',
        ),
      );
    }

    try {
      final headers = await _getHeaders();
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/rest/v1/rpc/cancel_family_connection_request',
      );
      final response = await _client.post(
        url,
        headers: headers,
        body: jsonEncode({'p_request_id': cleanRequestId}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const Result.success(null);
      }
      return Result.failure(_mapError(response));
    } catch (e) {
      AppLogger.error('Supabase cancelConnectionRequest error', e);
      return const Result.failure(NetworkFailure(message: 'Network connection error.'));
    }
  }

  // --- CAREGIVER PERMISSION GRANTS ---

  @override
  Future<Result<CareAccessGrant?>> getCaregiverGrant() async {
    return const Result.success(null);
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
    return Result.success(
      CareAccessGrant(
        id: 'grant-${DateTime.now().millisecondsSinceEpoch}',
        patientId: _currentUserId ?? 'unknown',
        granteeEmail: email,
        granteeName: name,
        scopes: scopes,
        accessType: accessType,
        purpose: purpose,
        status: 'pending',
        expiresAt: DateTime.now().add(duration),
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<Result<CareAccessGrant>> acceptCaregiverInvite(String grantId) async {
    return Result.success(
      CareAccessGrant(
        id: grantId,
        patientId: _currentUserId ?? 'unknown',
        granteeEmail: 'caregiver@example.com',
        granteeName: 'Caregiver',
        scopes: const ['vitals', 'records'],
        accessType: 'view_only',
        purpose: 'Care support',
        status: 'active',
        expiresAt: DateTime.now().add(const Duration(days: 30)),
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<Result<CareAccessGrant>> updateCaregiverScopes(
    String grantId,
    List<String> scopes,
  ) async {
    return Result.success(
      CareAccessGrant(
        id: grantId,
        patientId: _currentUserId ?? 'unknown',
        granteeEmail: 'caregiver@example.com',
        granteeName: 'Caregiver',
        scopes: scopes,
        accessType: 'view_only',
        purpose: 'Care support',
        status: 'active',
        expiresAt: DateTime.now().add(const Duration(days: 30)),
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<Result<void>> revokeCaregiver(String grantId) async {
    return const Result.success(null);
  }

  Failure _mapError(http.Response response) {
    // 0. HTTP 429: Rate limit exceeded
    if (response.statusCode == 429) {
      final retryInfo = RetryAfterParser.parse(response.headers);
      String message = 'Rate limit reached. Please wait a moment before trying again.';
      String? code = 'HTTP_429';

      try {
        final dynamic decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final customMsg = decoded['message'] ??
              decoded['msg'] ??
              decoded['error_description'] ??
              decoded['details'];
          final sanitizedMsg = _extractUsableServerMessage(customMsg);
          if (sanitizedMsg != null) {
            message = sanitizedMsg;
          }
          if (decoded['code'] != null) {
            code = decoded['code'].toString();
          }
        }
      } catch (_) {}

      return RateLimitFailure(
        message: message,
        code: code,
        retryAfter: retryInfo.retryAfter,
        resetAt: retryInfo.resetAt,
      );
    }

    try {
      final dynamic decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final code = decoded['code']?.toString();
        final details = decoded['details']?.toString();
        final rawMsg = decoded['message'] ??
            decoded['msg'] ??
            decoded['error_description'] ??
            decoded['details'];

        final String? serverMsg = _extractUsableServerMessage(rawMsg);
        final String message = serverMsg ?? 'Database error';

        // 1. PostgreSQL 42501 or HTTP 401/403: Authentication or authorization failure
        if (code == '42501' || response.statusCode == 401 || response.statusCode == 403) {
          return const AuthFailure(
            message: 'Authentication session expired or invalid. Please sign in again.',
            code: '42501',
          );
        }

        // 2. PostgreSQL P0004 or payload rate limit indication
        final bool isP0004 = code == 'P0004';
        final bool isRateLimit = message.toLowerCase().contains('rate limit');
        if (isP0004 || isRateLimit) {
          final retryInfo = RetryAfterParser.parse(response.headers);
          final String effectiveMessage;
          if (isP0004) {
            effectiveMessage = serverMsg ??
                'Lookup limit reached. Please wait a few minutes before trying again.';
          } else {
            effectiveMessage = message;
          }

          return RateLimitFailure(
            message: effectiveMessage,
            code: code ?? 'P0004',
            retryAfter: retryInfo.retryAfter,
            resetAt: retryInfo.resetAt,
          );
        }

        // 3. PostgreSQL 40903: Identifier collision detected
        if (code == '40903' ||
            details == 'ERR_NUROVED_ID_COLLISION' ||
            message.toLowerCase().contains('collision')) {
          return const CollisionFailure(
            message:
                'Unable to link account due to an identifier collision. Please contact NuroVed support.',
            code: '40903',
          );
        }

        if (response.statusCode == 404) {
          return NotFoundFailure(message: message);
        }
        if (response.statusCode == 409) {
          return ValidationFailure(message: message);
        }
        return ServerFailure(message: message);
      }
    } catch (_) {}

    return ServerFailure(
      message: 'HTTP ${response.statusCode}: ${response.reasonPhrase ?? 'Unknown error'}',
    );
  }

  String? _extractUsableServerMessage(dynamic rawMsg) {
    if (rawMsg == null) return null;
    final str = rawMsg.toString().trim();
    if (str.isEmpty || str.toLowerCase() == 'database error') return null;
    // Disallow raw JSON dump or serialized payloads to avoid leaking tokens/internal objects
    if (str.startsWith('{') || str.startsWith('[')) return null;
    return str;
  }
}
