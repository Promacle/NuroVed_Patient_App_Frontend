import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_config.dart';
import '../../errors/failures.dart';
import '../../models/user_profile.dart';
import '../../services/storage/secure_auth_storage.dart';
import '../../services/storage/secure_profile_storage.dart';
import '../../utils/app_logger.dart';
import '../../utils/result.dart';
import '../../utils/retry_after_parser.dart';
import '../auth_repository.dart';

/// Production implementation of [AuthRepository] interacting with Supabase Auth REST API.
///
/// Uses platform-backed [SecureAuthStorage] for authentication access and refresh tokens
/// and [SecureProfileStorage] for user-scoped encrypted profile caching.
class SupabaseAuthRepository implements AuthRepository {
  static const String _prefUserKey = 'nuroved_supabase_user_cache';

  final StreamController<UserProfile?> _authStateController =
      StreamController<UserProfile?>.broadcast();

  final SecureAuthStorage _secureStorage;
  final SecureProfileStorage _secureProfileStorage;
  final http.Client _client;

  UserProfile? _currentUser;
  String? _accessToken;
  AuthSessionStatus _sessionStatus = AuthSessionStatus.unauthenticated;

  SupabaseAuthRepository({
    SecureAuthStorage? secureStorage,
    SecureProfileStorage? secureProfileStorage,
    http.Client? httpClient,
  }) : _secureStorage = secureStorage ?? SecureAuthStorage(),
       _secureProfileStorage = secureProfileStorage ?? SecureProfileStorage(),
       _client = httpClient ?? http.Client();

  @override
  Stream<UserProfile?> get authStateChanges => _authStateController.stream;

  @override
  UserProfile? get currentUser => _currentUser;

  @override
  AuthSessionStatus get sessionStatus => _sessionStatus;

  @override
  bool get isServerVerified =>
      _sessionStatus == AuthSessionStatus.authenticatedVerified;

  Map<String, String> get _headers => {
    'apikey': AppConfig.supabaseAnonKey,
    'Content-Type': 'application/json',
    if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
  };

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<UserProfile>> signIn({
    required String email,
    required String password,
  }) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(
          message:
              'Backend is not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY.',
        ),
      );
    }

    try {
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/auth/v1/token?grant_type=password',
      );
      final response = await _client.post(
        url,
        headers: _headers,
        body: jsonEncode({'email': email.trim(), 'password': password}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final accessToken = data['access_token'] as String?;
        final refreshToken = data['refresh_token'] as String?;

        if (accessToken == null || refreshToken == null) {
          return const Result.failure(
            AuthFailure(
              message: 'Authentication response was missing required tokens.',
            ),
          );
        }

        try {
          await _secureStorage.saveCredentials(
            accessToken: accessToken,
            refreshToken: refreshToken,
          );
        } catch (e) {
          AppLogger.error(
            'Failed to securely persist authentication tokens on signIn',
            e,
          );
          return const Result.failure(
            AuthFailure(
              message:
                  'Failed to securely store authentication session. Please try again.',
            ),
          );
        }

        _accessToken = accessToken;
        final userMap = data['user'] as Map<String, dynamic>;
        final user = _mapSupabaseUserToProfile(userMap).copyWith(isServerVerified: true);

        _currentUser = user;
        _sessionStatus = AuthSessionStatus.authenticatedVerified;
        _authStateController.add(user);

        // Securely cache user profile and trusted session identity; cleanup legacy plaintext user cache
        await _secureProfileStorage.saveProfile(user.id, user);
        await _secureProfileStorage.saveAuthenticatedUserId(user.id);
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_prefUserKey);
        } catch (_) {}

        return Result.success(user);
      } else {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Invalid email or password.',
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Supabase signIn network error', e);
      return const Result.failure(
        NetworkFailure(message: 'Network error. Please check your connection.'),
      );
    }
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<UserProfile>> signUp({
    required String email,
    required String password,
    required String name,
    required bool acknowledgedTerms,
    String? phone,
    String? dateOfBirth,
    String? gender,
  }) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(
          message:
              'Backend is not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY.',
        ),
      );
    }

    if (!acknowledgedTerms) {
      return const Result.failure(
        ValidationFailure(
          message: 'You must acknowledge and accept the Terms of Service.',
        ),
      );
    }

    try {
      final url = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/signup');
      final response = await _client.post(
        url,
        headers: _headers,
        body: jsonEncode({
          'email': email.trim(),
          'password': password,
          'data': {
            'name': name.trim(),
            'phone': phone ?? 'Not provided',
            'dob': dateOfBirth ?? 'Not provided',
            'gender': gender ?? 'Not provided',
          },
        }),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final userMap = data['user'] as Map<String, dynamic>? ?? data;
        final user = _mapSupabaseUserToProfile(userMap);

        final accessToken = data['access_token'] as String?;
        final refreshToken = data['refresh_token'] as String?;

        if (accessToken != null && refreshToken != null) {
          try {
            await _secureStorage.saveCredentials(
              accessToken: accessToken,
              refreshToken: refreshToken,
            );
          } catch (e) {
            AppLogger.error(
              'Failed to securely persist tokens on signUp',
              e,
            );
            return const Result.failure(
              AuthFailure(
                message:
                    'Failed to securely store authentication session. Please try again.',
              ),
            );
          }

          _accessToken = accessToken;
          await _secureProfileStorage.saveProfile(user.id, user);
          await _secureProfileStorage.saveAuthenticatedUserId(user.id);
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.remove(_prefUserKey);
          } catch (_) {}
        } else if (accessToken != null && refreshToken == null) {
          AppLogger.warning(
            'Sign up returned access token without refresh token; rejecting partial credentials',
          );
          return const Result.failure(
            AuthFailure(
              message:
                  'Incomplete authentication credentials received from server.',
            ),
          );
        }

        final verifiedUser = user.copyWith(isServerVerified: true);
        _currentUser = verifiedUser;
        _sessionStatus = AuthSessionStatus.authenticatedVerified;
        _authStateController.add(verifiedUser);

        return Result.success(verifiedUser);
      } else {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Registration failed.',
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Supabase signUp network error', e);
      return const Result.failure(
        NetworkFailure(message: 'Network error. Please check your connection.'),
      );
    }
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<void>> signOut() async {
    try {
      if (AppConfig.isBackendConfigured && _accessToken != null) {
        final url = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/logout');
        await _client.post(url, headers: _headers);
      }
    } catch (e) {
      AppLogger.error('Supabase signOut request error', e);
    } finally {
      String? currentId = _currentUser?.id;
      if (currentId == null || currentId.isEmpty) {
        try {
          currentId = await _secureProfileStorage.getAuthenticatedUserId();
        } catch (_) {}
      }
      _currentUser = null;
      _accessToken = null;
      _sessionStatus = AuthSessionStatus.unauthenticated;
      _authStateController.add(null);

      try {
        await _secureProfileStorage.clearAuthenticatedUserId();
      } catch (e) {
        AppLogger.error('Failed to clear session user ID on signOut', e);
      }

      try {
        await _secureStorage.deleteAllTokens();
      } catch (e) {
        AppLogger.error('Failed to delete secure tokens on signOut', e);
      }

      if (currentId != null && currentId.isNotEmpty) {
        try {
          await _secureProfileStorage.deleteProfile(currentId);
        } catch (e) {
          AppLogger.error('Failed to delete secure profile on signOut', e);
        }
      }

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_prefUserKey);
      } catch (e) {
        AppLogger.error('Failed to remove user cache on signOut', e);
      }
    }

    return const Result.success(null);
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<UserProfile?>> getCurrentUser() async {
    return Result.success(_currentUser);
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<UserProfile?>> restoreSession() async {
    try {
      await _secureStorage.initializeAndMigrate();
      final credentials = await _secureStorage.getCredentials();

      if (credentials == null) {
        _sessionStatus = AuthSessionStatus.unauthenticated;
        _currentUser = null;
        return const Result.success(null);
      }

      _accessToken = credentials.accessToken;

      // Migrate legacy plaintext user cache if present
      final prefs = await SharedPreferences.getInstance();
      final legacyUserJson = prefs.getString(_prefUserKey);
      if (legacyUserJson != null && legacyUserJson.trim().isNotEmpty) {
        try {
          final userMap = jsonDecode(legacyUserJson) as Map<String, dynamic>;
          final migratedUser = UserProfile.fromMap(userMap);
          if (migratedUser.id.isNotEmpty) {
            await _secureProfileStorage.saveProfile(migratedUser.id, migratedUser);
            await _secureProfileStorage.saveAuthenticatedUserId(migratedUser.id);
            _currentUser = migratedUser;
            _authStateController.add(migratedUser);
          }
          await prefs.remove(_prefUserKey);
          AppLogger.info('Migrated legacy user cache to secure storage');
        } catch (e) {
          AppLogger.warning('Failed to parse legacy user cache: $e');
        }
      }

      // Verify token with Supabase /auth/v1/user
      if (AppConfig.isBackendConfigured) {
        http.Response userResponse;
        try {
          final url = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/user');
          userResponse = await _client.get(url, headers: _headers);
        } catch (e) {
          if (_isNetworkTransportError(e)) {
            AppLogger.info('Network transport error during session restoration: $e');
            return await _restoreOfflineProfile(credentials);
          } else {
            rethrow;
          }
        }

        if (userResponse.statusCode == 200) {
          final userMap = jsonDecode(userResponse.body) as Map<String, dynamic>;
          final user = _mapSupabaseUserToProfile(userMap).copyWith(isServerVerified: true);
          _currentUser = user;
          _sessionStatus = AuthSessionStatus.authenticatedVerified;
          _authStateController.add(user);
          await _secureProfileStorage.saveProfile(user.id, user);
          await _secureProfileStorage.saveAuthenticatedUserId(user.id);
          return Result.success(user);
        } else if (userResponse.statusCode == 429) {
          // Upstream rate limit on /auth/v1/user (HTTP 429) -> preserve credentials
          AppLogger.warning('Supabase rate limit (HTTP 429) during session restoration; preserving credentials');
          return await _restoreOfflineProfile(credentials);
        } else if (userResponse.statusCode >= 500 && userResponse.statusCode < 600) {
          // Upstream server error on /auth/v1/user (HTTP 500, 502, 503, 504) -> preserve credentials
          AppLogger.warning('Supabase server error (${userResponse.statusCode}) during session restoration');
          return await _restoreOfflineProfile(credentials);
        } else {
          // Token expired, invalid, or requires refresh (e.g. HTTP 401)
          final refreshToken = credentials.refreshToken;
          final refreshResult = await _refreshSessionWithToken(refreshToken);

          if (refreshResult.isSuccess) {
            final user = refreshResult.dataOrNull!;
            _currentUser = user;
            _sessionStatus = AuthSessionStatus.authenticatedVerified;
            _authStateController.add(user);
            await _secureProfileStorage.saveAuthenticatedUserId(user.id);
            return Result.success(user);
          }

          final failure = refreshResult.failureOrNull!;
          if (failure is AuthFailure && failure.code == 'INVALID_REFRESH_TOKEN') {
            // Explicit revocation: clear credentials and sign out
            AppLogger.warning('Explicit refresh token rejection: ${failure.message}');
            await signOut();
            return Result.failure(failure);
          } else if (failure is RateLimitFailure) {
            // Rate limit during token refresh: preserve credentials, fall back to offline restoration
            AppLogger.warning('Rate limit during token refresh (${failure.message}): preserving credentials');
            return await _restoreOfflineProfile(credentials);
          } else if (failure is NetworkFailure) {
            // Network dropped during token refresh: preserve credentials, fall back to offline restoration
            AppLogger.info('Network failed during token refresh: ${failure.message}');
            return await _restoreOfflineProfile(credentials);
          } else if (failure is ServerFailure) {
            // Server error while refreshing (e.g. 503): preserve credentials, fall back to offline restoration
            AppLogger.warning('Server error during token refresh (${failure.message}): preserving credentials');
            return await _restoreOfflineProfile(credentials);
          } else {
            // Structured non-revocation response: preserve credentials, do not blindly sign out
            AppLogger.warning('Non-revocation refresh failure: ${failure.message}');
            return Result.failure(failure);
          }
        }
      } else {
        // Backend unconfigured mode: resolve profile if not already loaded
        if (_currentUser == null) {
          final trustedUserId = await _secureProfileStorage.getAuthenticatedUserId();
          if (trustedUserId != null && trustedUserId.isNotEmpty) {
            final cachedProfile = await _secureProfileStorage.getProfile(trustedUserId);
            if (cachedProfile != null) {
              _currentUser = cachedProfile.copyWith(isServerVerified: true);
              _sessionStatus = AuthSessionStatus.authenticatedVerified;
              _authStateController.add(_currentUser);
            }
          }
        }
        return Result.success(_currentUser);
      }
    } catch (e) {
      if (_isNetworkTransportError(e)) {
        AppLogger.info('Network transport error caught in restoreSession outer block: $e');
        final credentials = await _secureStorage.getCredentials();
        if (credentials != null) {
          return await _restoreOfflineProfile(credentials);
        }
      }
      AppLogger.error('Session restoration error', e);
      _sessionStatus = AuthSessionStatus.restorationError;
      return Result.failure(UnexpectedFailure(message: e.toString(), cause: e));
    }
  }

  Future<Result<UserProfile?>> _restoreOfflineProfile(AuthTokenPair credentials) async {
    try {
      final trustedUserId = await _secureProfileStorage.getAuthenticatedUserId();
      if (trustedUserId == null || trustedUserId.trim().isEmpty) {
        AppLogger.warning(
          'No trusted session identity found for offline restoration; preserving credentials without exposing profile',
        );
        _sessionStatus = AuthSessionStatus.offlineUnverified;
        _currentUser = null;
        return const Result.failure(
          NetworkFailure(
            message: 'Network unavailable and local session identity unverified.',
          ),
        );
      }

      final cached = await _secureProfileStorage.getProfile(trustedUserId);
      if (cached == null || cached.id.trim() != trustedUserId.trim()) {
        AppLogger.warning(
          'Cached profile missing or ownership mismatch for trusted user ID: $trustedUserId',
        );
        _sessionStatus = AuthSessionStatus.offlineUnverified;
        _currentUser = null;
        return const Result.failure(
          NetworkFailure(
            message: 'Network unavailable and cached profile not found.',
          ),
        );
      }

      // Mark profile as offline and unverified
      final offlineProfile = cached.copyWith(isServerVerified: false);
      _currentUser = offlineProfile;
      _sessionStatus = AuthSessionStatus.offlineUnverified;
      _authStateController.add(offlineProfile);
      AppLogger.info('Restored offline unverified profile for user: $trustedUserId');
      return Result.success(offlineProfile);
    } catch (e) {
      AppLogger.error('Error during offline profile restoration', e);
      _sessionStatus = AuthSessionStatus.restorationError;
      return Result.failure(UnexpectedFailure(message: e.toString(), cause: e));
    }
  }

  bool _isNetworkTransportError(Object e) {
    return e is SocketException ||
        e is TimeoutException ||
        e is http.ClientException ||
        e is HandshakeException ||
        e is TlsException ||
        e.toString().toLowerCase().contains('socketexception') ||
        e.toString().toLowerCase().contains('failed host lookup') ||
        e.toString().toLowerCase().contains('network is unreachable') ||
        e.toString().toLowerCase().contains('connection refused') ||
        e.toString().toLowerCase().contains('connection timed out') ||
        e.toString().toLowerCase().contains('clientexception') ||
        e.toString().toLowerCase().contains('timeoutexception');
  }

  bool _isExplicitInvalidTokenResponse(int statusCode, String responseBody) {
    if (statusCode != 400 && statusCode != 401) {
      return false;
    }

    try {
      final dynamic decoded = jsonDecode(responseBody);
      if (decoded is Map<String, dynamic>) {
        final error = decoded['error']?.toString().toLowerCase();
        final errorCode = decoded['error_code']?.toString().toLowerCase();
        final msg = (decoded['error_description'] ??
                decoded['msg'] ??
                decoded['message'])
            ?.toString()
            .toLowerCase();

        if (error == 'invalid_grant' || errorCode == 'invalid_grant') {
          return true;
        }

        if (msg != null) {
          if (msg.contains('invalid refresh token') ||
              msg.contains('refresh token not found') ||
              msg.contains('refresh token is expired') ||
              msg.contains('already used') ||
              msg.contains('token is revoked')) {
            return true;
          }
        }
      }
    } catch (_) {
      final lower = responseBody.toLowerCase();
      if (lower.contains('invalid_grant') ||
          lower.contains('invalid refresh token')) {
        return true;
      }
    }

    return false;
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<void>> resetPassword(String email) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(
          message:
              'Backend is not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY.',
        ),
      );
    }

    try {
      final url = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/recover');
      final response = await _client.post(
        url,
        headers: _headers,
        body: jsonEncode({'email': email.trim()}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const Result.success(null);
      } else {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Password reset failed.',
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Password reset request error', e);
      return const Result.failure(
        NetworkFailure(message: 'Network error. Please check your connection.'),
      );
    }
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<void>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(
          message:
              'Backend is not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY.',
        ),
      );
    }

    if (_currentUser == null || _accessToken == null) {
      return const Result.failure(
        AuthFailure(message: 'User is not authenticated.'),
      );
    }

    if (!isServerVerified) {
      return const Result.failure(
        AuthFailure(
          message:
              'Cannot change password in offline mode. Server verification required.',
          code: 'OFFLINE_BLOCKED',
        ),
      );
    }

    // First re-authenticate with current credentials
    final reAuthResult = await signIn(
      email: _currentUser!.email,
      password: currentPassword,
    );
    if (reAuthResult.isFailure) {
      return const Result.failure(
        AuthFailure(message: 'Current password verification failed.'),
      );
    }

    try {
      final url = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/user');
      final response = await _client.put(
        url,
        headers: _headers,
        body: jsonEncode({'password': newPassword}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const Result.success(null);
      } else {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Failed to update password.',
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Change password error', e);
      return const Result.failure(
        NetworkFailure(message: 'Network error. Please check your connection.'),
      );
    }
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<void>> changeEmail({
    required String newEmail,
    required String password,
  }) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(
          message:
              'Backend is not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY.',
        ),
      );
    }

    if (_currentUser == null || _accessToken == null) {
      return const Result.failure(
        AuthFailure(message: 'User is not authenticated.'),
      );
    }

    if (!isServerVerified) {
      return const Result.failure(
        AuthFailure(
          message:
              'Cannot change email in offline mode. Server verification required.',
          code: 'OFFLINE_BLOCKED',
        ),
      );
    }

    // First re-authenticate with current credentials
    final reAuthResult = await signIn(
      email: _currentUser!.email,
      password: password,
    );
    if (reAuthResult.isFailure) {
      return const Result.failure(
        AuthFailure(message: 'Password verification failed.'),
      );
    }

    try {
      final url = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/user');
      final response = await _client.put(
        url,
        headers: _headers,
        body: jsonEncode({'email': newEmail.trim()}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        return const Result.success(null);
      } else {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Failed to update email.',
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Change email error', e);
      return const Result.failure(
        NetworkFailure(message: 'Network error. Please check your connection.'),
      );
    }
  }

  @override
  // IMPLEMENTED-UNVERIFIED
  Future<Result<void>> deleteAccount({required String passwordConfirm}) async {
    if (!AppConfig.isBackendConfigured) {
      return const Result.failure(
        ConfigFailure(
          message:
              'Backend is not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY.',
        ),
      );
    }

    if (_currentUser == null || _accessToken == null) {
      return const Result.failure(
        AuthFailure(message: 'User is not authenticated.'),
      );
    }

    if (!isServerVerified) {
      return const Result.failure(
        AuthFailure(
          message:
              'Cannot delete account in offline mode. Server verification required.',
          code: 'OFFLINE_BLOCKED',
        ),
      );
    }

    // Re-verify password before executing irreversible deletion
    final reAuthResult = await signIn(
      email: _currentUser!.email,
      password: passwordConfirm,
    );
    if (reAuthResult.isFailure) {
      return const Result.failure(
        AuthFailure(message: 'Password confirmation failed.'),
      );
    }

    try {
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/rest/v1/rpc/delete_user_account',
      );
      final response = await _client.post(url, headers: _headers);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        await signOut();
        return const Result.success(null);
      } else {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Account deletion failed.',
          ),
        );
      }
    } catch (e) {
      AppLogger.error('Account deletion error', e);
      return const Result.failure(
        NetworkFailure(message: 'Network error. Please check your connection.'),
      );
    }
  }

  Failure _mapAuthResponseError(
    http.Response response, {
    String fallbackMessage = 'Authentication failed.',
  }) {
    if (response.statusCode == 429) {
      final retryInfo = RetryAfterParser.parse(response.headers);
      String message = 'Too many requests. Please wait a moment and try again.';
      String? code = 'HTTP_429';

      try {
        final dynamic decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          final customMsg = decoded['error_description'] ??
              decoded['msg'] ??
              decoded['message'] ??
              decoded['details'];
          if (customMsg != null && customMsg.toString().trim().isNotEmpty) {
            message = customMsg.toString().trim();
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

    String errorMsg = fallbackMessage;
    String? code;

    try {
      final dynamic decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        final bodyCode = decoded['code']?.toString();
        final rawMsg = (decoded['error_description'] ??
                decoded['msg'] ??
                decoded['message'] ??
                decoded['details'])
            ?.toString();

        if (bodyCode == '429' ||
            bodyCode == 'P0004' ||
            (rawMsg != null && rawMsg.toLowerCase().contains('rate limit'))) {
          final retryInfo = RetryAfterParser.parse(response.headers);
          return RateLimitFailure(
            message: rawMsg ?? 'Rate limit reached. Please wait a few minutes before trying again.',
            code: bodyCode ?? 'HTTP_429',
            retryAfter: retryInfo.retryAfter,
            resetAt: retryInfo.resetAt,
          );
        }

        if (rawMsg != null && rawMsg.trim().isNotEmpty) {
          errorMsg = rawMsg.trim();
        }
        code = bodyCode;
      }
    } catch (_) {
      errorMsg = 'HTTP ${response.statusCode}: ${response.reasonPhrase ?? fallbackMessage}';
    }

    return AuthFailure(message: errorMsg, code: code ?? 'AUTH_ERROR');
  }

  UserProfile _mapSupabaseUserToProfile(Map<String, dynamic> userMap) {
    final metadata = (userMap['user_metadata'] as Map<String, dynamic>?) ?? {};
    return UserProfile(
      id: userMap['id']?.toString() ?? '',
      name: metadata['name']?.toString() ?? 'Patient',
      email: userMap['email']?.toString() ?? '',
      phone: metadata['phone']?.toString() ?? 'Not provided',
      dateOfBirth: metadata['dob']?.toString() ?? 'Not provided',
      gender: metadata['gender']?.toString() ?? 'Not provided',
      height: 'Not provided',
      weight: 'Not provided',
      bloodGroup: 'Not provided',
      allergies: const [],
      chronicConditions: const [],
      createdAt:
          DateTime.tryParse(userMap['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }

  Future<Result<UserProfile>> _refreshSessionWithToken(
    String refreshToken,
  ) async {
    try {
      final url = Uri.parse(
        '${AppConfig.supabaseUrl}/auth/v1/token?grant_type=refresh_token',
      );
      final response = await _client.post(
        url,
        headers: {
          'apikey': AppConfig.supabaseAnonKey,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'refresh_token': refreshToken}),
      );

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final newAccess = data['access_token'] as String?;
        final newRefresh = data['refresh_token'] as String?;

        if (newAccess != null && newRefresh != null) {
          await _secureStorage.saveCredentials(
            accessToken: newAccess,
            refreshToken: newRefresh,
          );
          _accessToken = newAccess;
        } else {
          AppLogger.warning(
            'Token refresh response missing access or refresh token',
          );
          return const Result.failure(
            AuthFailure(
              message: 'Token refresh response missing access or refresh token.',
              code: 'MALFORMED_REFRESH_RESPONSE',
            ),
          );
        }

        final userMap = data['user'] as Map<String, dynamic>?;
        if (userMap != null) {
          final user = _mapSupabaseUserToProfile(userMap).copyWith(isServerVerified: true);
          await _secureProfileStorage.saveProfile(user.id, user);
          await _secureProfileStorage.saveAuthenticatedUserId(user.id);
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.remove(_prefUserKey);
          } catch (_) {}
          return Result.success(user);
        } else {
          return const Result.failure(
            AuthFailure(
              message: 'Token refresh response missing user data.',
              code: 'MALFORMED_REFRESH_RESPONSE',
            ),
          );
        }
      } else if (response.statusCode == 429) {
        return Result.failure(
          _mapAuthResponseError(
            response,
            fallbackMessage: 'Token refresh rate limit reached.',
          ),
        );
      } else if (response.statusCode >= 500 && response.statusCode < 600) {
        return Result.failure(
          ServerFailure(
            message: 'Server error during token refresh: ${response.statusCode}',
            code: 'SERVER_ERROR',
          ),
        );
      } else if (_isExplicitInvalidTokenResponse(response.statusCode, response.body)) {
        return const Result.failure(
          AuthFailure(
            message: 'Session expired or revoked. Please log in again.',
            code: 'INVALID_REFRESH_TOKEN',
          ),
        );
      } else {
        // Structured non-revocation response (e.g. rate limit, custom 401 error)
        String message = 'Failed to refresh authentication session.';
        try {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          message = (data['error_description'] ??
                  data['msg'] ??
                  data['message'] ??
                  message)
              .toString();
        } catch (_) {}
        return Result.failure(
          AuthFailure(
            message: message,
            code: 'REFRESH_ERROR_${response.statusCode}',
          ),
        );
      }
    } catch (e, stack) {
      if (_isNetworkTransportError(e)) {
        AppLogger.info('Network transport error during token refresh: $e');
        return Result.failure(
          NetworkFailure(
            message: 'Network transport error during token refresh.',
            cause: e,
          ),
        );
      }
      AppLogger.warning('Token refresh request failed', e, stack);
      return Result.failure(
        UnexpectedFailure(
          message: 'Unexpected error during token refresh: $e',
          cause: e,
        ),
      );
    }
  }

  void dispose() {
    _authStateController.close();
  }
}
