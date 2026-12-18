import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_auth_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:nuroved_patient/core/services/storage/secure_profile_storage.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> storage = {};

  @override
  Future<String?> read({required String key}) async => storage[key];

  @override
  Future<void> write({required String key, required String value}) async {
    storage[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    storage.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    storage.clear();
  }

  @override
  Future<bool> containsKey({required String key}) async => storage.containsKey(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockSecureStorageDriver mockDriver;
  late SecureAuthStorage secureAuthStorage;
  late SecureProfileStorage secureProfileStorage;

  const validTestProfile = UserProfile(
    id: 'user-patient-123',
    name: 'Ravi Kumar',
    email: 'ravi.kumar@example.com',
    phone: '+919876543210',
    dateOfBirth: '15/08/1988',
    gender: 'Male',
    height: '175 cm',
    weight: '72 kg',
    bloodGroup: 'B+',
    allergies: ['Penicillin'],
    chronicConditions: ['Hypertension'],
  );

  setUp(() {
    mockDriver = MockSecureStorageDriver();
    SharedPreferences.setMockInitialValues({});
    secureAuthStorage = SecureAuthStorage(driver: mockDriver);
    secureProfileStorage = SecureProfileStorage(driver: mockDriver);

    // Setup AppConfig test environment with valid backend config
    AppConfig.setTestOverrides(
      isReleaseMode: false,
      enableDevMocks: false,
      supabaseUrl: 'https://test-project.supabase.co',
      supabaseAnonKey: 'test-anon-key',
    );
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC-01C: Offline Session Restoration & Failure Handling Tests', () {
    test('1. Network SocketException during restoration preserves tokens without signOut', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'access-jwt-1',
        refreshToken: 'refresh-jwt-1',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        throw const SocketException('Connection refused - host unreachable');
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      // Tokens MUST remain intact
      final credentials = await secureAuthStorage.getCredentials();
      expect(credentials, isNotNull);
      expect(credentials!.accessToken, equals('access-jwt-1'));
      expect(credentials.refreshToken, equals('refresh-jwt-1'));

      // Profile restored offline
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull?.id, equals(validTestProfile.id));
      expect(result.dataOrNull?.isServerVerified, isFalse);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));
      expect(repo.isServerVerified, isFalse);

      repo.dispose();
    });

    test('2. TimeoutException preserves tokens without signOut', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'access-jwt-2',
        refreshToken: 'refresh-jwt-2',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        throw TimeoutException('Request timed out after 10000ms');
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      // Tokens MUST remain intact
      final credentials = await secureAuthStorage.getCredentials();
      expect(credentials, isNotNull);
      expect(credentials!.accessToken, equals('access-jwt-2'));

      expect(result.isSuccess, isTrue);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));
      expect(repo.isServerVerified, isFalse);

      repo.dispose();
    });

    test('3. ClientException preserves tokens without signOut', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'access-jwt-3',
        refreshToken: 'refresh-jwt-3',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        throw http.ClientException('Connection closed before full header was received');
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      final credentials = await secureAuthStorage.getCredentials();
      expect(credentials, isNotNull);
      expect(credentials!.accessToken, equals('access-jwt-3'));

      expect(result.isSuccess, isTrue);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));
      expect(repo.isServerVerified, isFalse);

      repo.dispose();
    });

    test('4. HTTP 503 preserves tokens and falls back to offline session', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'access-jwt-4',
        refreshToken: 'refresh-jwt-4',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({'message': 'Service Unavailable - Database maintenance'}),
          503,
        );
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      // Tokens MUST be preserved on 503 server error
      final credentials = await secureAuthStorage.getCredentials();
      expect(credentials, isNotNull);
      expect(credentials!.accessToken, equals('access-jwt-4'));

      expect(result.isSuccess, isTrue);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));
      expect(repo.isServerVerified, isFalse);

      repo.dispose();
    });

    test('5. Explicit invalid refresh-token response clears credentials and signs out', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'expired-access-token',
        refreshToken: 'revoked-refresh-token',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        if (request.url.path.contains('/auth/v1/user')) {
          // Access token expired
          return http.Response(
            jsonEncode({'message': 'JWT expired'}),
            401,
          );
        }
        if (request.url.path.contains('/auth/v1/token')) {
          // Explicit invalid grant response from Supabase
          return http.Response(
            jsonEncode({
              'error': 'invalid_grant',
              'error_description': 'Invalid Refresh Token: Refresh Token Not Found',
            }),
            400,
          );
        }
        return http.Response('Not Found', 404);
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      // Explicit revocation must clear credentials
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<AuthFailure>());
      expect(result.failureOrNull?.code, equals('INVALID_REFRESH_TOKEN'));

      // Storage MUST be wiped
      expect(await secureAuthStorage.hasCredentials(), isFalse);
      expect(await secureProfileStorage.getProfile(validTestProfile.id), isNull);
      expect(await secureProfileStorage.getAuthenticatedUserId(), isNull);
      expect(repo.sessionStatus, equals(AuthSessionStatus.unauthenticated));
      expect(repo.currentUser, isNull);

      repo.dispose();
    });

    test('6. HTTP 401 with a non-authentication error is not blindly treated as token revocation', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'expired-access-token',
        refreshToken: 'valid-refresh-token',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        if (request.url.path.contains('/auth/v1/user')) {
          return http.Response(jsonEncode({'message': 'Token expired'}), 401);
        }
        if (request.url.path.contains('/auth/v1/token')) {
          // Custom 401 not indicating invalid_grant
          return http.Response(
            jsonEncode({
              'error': 'organization_suspended',
              'message': 'Tenant organization suspended for billing.',
            }),
            401,
          );
        }
        return http.Response('Not Found', 404);
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      // Credentials MUST NOT be deleted
      final credentials = await secureAuthStorage.getCredentials();
      expect(credentials, isNotNull);
      expect(credentials!.refreshToken, equals('valid-refresh-token'));

      // Result must report structured non-revocation failure
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull?.message, contains('Tenant organization suspended'));

      repo.dispose();
    });

    test('7. Offline restoration loads the correct encrypted user profile when identity is reliably established', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'valid-offline-access',
        refreshToken: 'valid-offline-refresh',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        throw const SocketException('No route to host');
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      expect(result.isSuccess, isTrue);
      final user = result.dataOrNull!;
      expect(user.id, equals(validTestProfile.id));
      expect(user.name, equals('Ravi Kumar'));
      expect(user.allergies, contains('Penicillin'));
      expect(user.isServerVerified, isFalse);
      expect(repo.isServerVerified, isFalse);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));

      repo.dispose();
    });

    test('8. Offline restoration cannot load another user profile', () async {
      const otherUserProfile = UserProfile(
        id: 'user-attacker-999',
        name: 'Attacker User',
        email: 'attacker@example.com',
        phone: '+919999999999',
        dateOfBirth: '01/01/2000',
        gender: 'Male',
        height: '180 cm',
        weight: '80 kg',
        bloodGroup: 'O-',
        allergies: [],
        chronicConditions: [],
      );

      // Other user's profile is saved in storage
      await secureProfileStorage.saveProfile(otherUserProfile.id, otherUserProfile);
      // Valid credentials saved
      await secureAuthStorage.saveCredentials(
        accessToken: 'offline-access-token',
        refreshToken: 'offline-refresh-token',
      );
      // Trusted session user is set to validTestProfile (whose profile was deleted / not present)
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        throw const SocketException('Host unreachable');
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      final result = await repo.restoreSession();

      // Must NOT load otherUserProfile!
      expect(result.isFailure, isTrue);
      expect(repo.currentUser, isNull);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));

      repo.dispose();
    });

    test('9. Offline state is not treated as server-verified authentication and blocks protected operations', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'offline-access-token',
        refreshToken: 'offline-refresh-token',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        throw const SocketException('Network is down');
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      await repo.restoreSession();

      expect(repo.isServerVerified, isFalse);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));

      // Attempting protected operations MUST fail fast
      final pwResult = await repo.changePassword(
        currentPassword: 'OldPassword1!',
        newPassword: 'NewPassword2@',
      );
      expect(pwResult.isFailure, isTrue);
      expect(pwResult.failureOrNull?.code, equals('OFFLINE_BLOCKED'));

      final emailResult = await repo.changeEmail(
        newEmail: 'newemail@example.com',
        password: 'Password1!',
      );
      expect(emailResult.isFailure, isTrue);
      expect(emailResult.failureOrNull?.code, equals('OFFLINE_BLOCKED'));

      final delResult = await repo.deleteAccount(passwordConfirm: 'Password1!');
      expect(delResult.isFailure, isTrue);
      expect(delResult.failureOrNull?.code, equals('OFFLINE_BLOCKED'));

      repo.dispose();
    });

    test('10. Explicit logout clears credentials, trusted identity, and profile data', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'active-access-token',
        refreshToken: 'active-refresh-token',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'id': validTestProfile.id,
            'email': validTestProfile.email,
            'created_at': DateTime.now().toIso8601String(),
          }),
          200,
        );
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      // Verify active
      final restoreResult = await repo.restoreSession();
      expect(restoreResult.isSuccess, isTrue);

      // Explicit logout
      await repo.signOut();

      // Everything cleared
      expect(await secureAuthStorage.hasCredentials(), isFalse);
      expect(await secureProfileStorage.getProfile(validTestProfile.id), isNull);
      expect(await secureProfileStorage.getAuthenticatedUserId(), isNull);
      expect(repo.currentUser, isNull);
      expect(repo.sessionStatus, equals(AuthSessionStatus.unauthenticated));
      expect(repo.isServerVerified, isFalse);

      repo.dispose();
    });

    test('11. Successful retry after network recovery restores normal verified authentication', () async {
      await secureAuthStorage.saveCredentials(
        accessToken: 'valid-access-token',
        refreshToken: 'valid-refresh-token',
      );
      await secureProfileStorage.saveProfile(validTestProfile.id, validTestProfile);
      await secureProfileStorage.saveAuthenticatedUserId(validTestProfile.id);

      bool networkAvailable = false;

      final client = MockClient((request) async {
        if (!networkAvailable) {
          throw const SocketException('Connection timeout');
        }
        if (request.url.path.contains('/auth/v1/user')) {
          return http.Response(
            jsonEncode({
              'id': validTestProfile.id,
              'email': validTestProfile.email,
              'created_at': DateTime.now().toIso8601String(),
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureAuthStorage,
        secureProfileStorage: secureProfileStorage,
        httpClient: client,
      );

      // Step 1: Initial attempt with network down -> restores offline unverified
      final initialResult = await repo.restoreSession();
      expect(initialResult.isSuccess, isTrue);
      expect(repo.isServerVerified, isFalse);
      expect(repo.sessionStatus, equals(AuthSessionStatus.offlineUnverified));

      // Step 2: Network recovers
      networkAvailable = true;

      // Step 3: Retry session restoration
      final retryResult = await repo.restoreSession();
      expect(retryResult.isSuccess, isTrue);
      expect(repo.isServerVerified, isTrue);
      expect(repo.sessionStatus, equals(AuthSessionStatus.authenticatedVerified));
      expect(repo.currentUser!.isServerVerified, isTrue);

      repo.dispose();
    });

    test('12. Development mock authentication remains unaffected', () async {
      AppConfig.setTestOverrides(enableDevMocks: true, isReleaseMode: false);

      final fakeRepo = FakeAuthRepository();
      final controller = AuthController(authRepository: fakeRepo);

      expect(controller.isAuthenticated, isFalse);
      expect(controller.sessionStatus, equals(AuthSessionStatus.unauthenticated));

      // Sign in with fake account
      final signin = await fakeRepo.signIn(
        email: 'test@example.com',
        password: 'password123',
      );
      expect(signin.isSuccess, isTrue);
      expect(controller.isAuthenticated, isTrue);
      expect(controller.isServerVerified, isTrue);
      expect(controller.sessionStatus, equals(AuthSessionStatus.authenticatedVerified));

      // Mock storage remains untouched
      expect(await secureAuthStorage.hasCredentials(), isFalse);
      expect(await secureProfileStorage.getAuthenticatedUserId(), isNull);

      controller.dispose();
      fakeRepo.dispose();
    });
  });
}
