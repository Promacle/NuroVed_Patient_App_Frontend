import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_profile_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Test driver for [ISecureStorageDriver] allowing simulation of hardware Keystore failures,
/// partial writes, and read-back verification corruption without platform channels.
class MockSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> storage = {};
  bool failOnWrite = false;
  String? failOnSpecificKey;
  bool failOnRead = false;
  bool corruptReadBackAfterWrite = false;
  String? corruptValue;
  int readCount = 0;
  int writeCount = 0;
  int deleteCount = 0;

  @override
  Future<String?> read({required String key}) async {
    readCount++;
    if (failOnRead) {
      throw const SecureStorageException('Simulated platform Keystore read failure');
    }
    if (corruptReadBackAfterWrite && writeCount > 0 && key == SecureAuthStorage.keyAccessToken) {
      return corruptValue ?? 'corrupted_tampered_value';
    }
    return storage[key];
  }

  @override
  Future<void> write({required String key, required String value}) async {
    writeCount++;
    if (failOnWrite || (failOnSpecificKey != null && key == failOnSpecificKey)) {
      throw const SecureStorageException('Simulated platform Keystore write failure');
    }
    storage[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    deleteCount++;
    storage.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    storage.clear();
  }

  @override
  Future<bool> containsKey({required String key}) async {
    return storage.containsKey(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockSecureStorageDriver mockDriver;
  late SecureAuthStorage secureStorage;

  setUp(() {
    mockDriver = MockSecureStorageDriver();
    SharedPreferences.setMockInitialValues({});
    secureStorage = SecureAuthStorage(driver: mockDriver);
  });

  group('SEC-01A: SecureAuthStorage Unit & Migration Tests', () {
    test('1. Access token and refresh token can be written and read back securely', () async {
      await secureStorage.saveCredentials(
        accessToken: 'secure-access-jwt-1',
        refreshToken: 'secure-refresh-jwt-1',
      );

      final pair = await secureStorage.getCredentials();
      expect(pair, isNotNull);
      expect(pair!.accessToken, equals('secure-access-jwt-1'));
      expect(pair.refreshToken, equals('secure-refresh-jwt-1'));

      final accessOnly = await secureStorage.getAccessToken();
      final refreshOnly = await secureStorage.getRefreshToken();
      expect(accessOnly, equals('secure-access-jwt-1'));
      expect(refreshOnly, equals('secure-refresh-jwt-1'));

      expect(await secureStorage.hasCredentials(), isTrue);
    });

    test('2. Successful atomic legacy token migration', () async {
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'legacy-access-token-99',
        SecureAuthStorage.legacyPrefRefreshKey: 'legacy-refresh-token-99',
      });

      final status = await secureStorage.initializeAndMigrate();
      expect(status, equals(MigrationStatus.migrated));

      // Tokens now present in secure storage
      final pair = await secureStorage.getCredentials();
      expect(pair, isNotNull);
      expect(pair!.accessToken, equals('legacy-access-token-99'));
      expect(pair.refreshToken, equals('legacy-refresh-token-99'));

      // Legacy tokens deleted from SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), isNull);
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), isNull);
    });

    test('3. Migration does not overwrite existing secure credentials', () async {
      // Seed secure storage
      mockDriver.storage[SecureAuthStorage.keyAccessToken] = 'existing-secure-access';
      mockDriver.storage[SecureAuthStorage.keyRefreshToken] = 'existing-secure-refresh';

      // Seed obsolete legacy storage
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'obsolete-legacy-access',
        SecureAuthStorage.legacyPrefRefreshKey: 'obsolete-legacy-refresh',
      });

      final status = await secureStorage.initializeAndMigrate();
      expect(status, equals(MigrationStatus.alreadyMigrated));

      // Existing secure credentials remain untouched
      final pair = await secureStorage.getCredentials();
      expect(pair!.accessToken, equals('existing-secure-access'));
      expect(pair.refreshToken, equals('existing-secure-refresh'));

      // Obsolete legacy keys cleaned up
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), isNull);
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), isNull);
    });

    test('4. Migration is serialized and idempotent under concurrent execution', () async {
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'concurrent-access',
        SecureAuthStorage.legacyPrefRefreshKey: 'concurrent-refresh',
      });

      // Run 5 concurrent migration calls
      final results = await Future.wait([
        secureStorage.initializeAndMigrate(),
        secureStorage.initializeAndMigrate(),
        secureStorage.initializeAndMigrate(),
        secureStorage.initializeAndMigrate(),
        secureStorage.initializeAndMigrate(),
      ]);

      for (final res in results) {
        expect(res, equals(MigrationStatus.migrated));
      }

      // Exactly 2 writes occurred (one for access, one for refresh)
      expect(mockDriver.writeCount, equals(2));

      final pair = await secureStorage.getCredentials();
      expect(pair!.accessToken, equals('concurrent-access'));
      expect(pair.refreshToken, equals('concurrent-refresh'));
    });

    test('5. Legacy keys are removed ONLY after both secure writes are verified', () async {
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'legacy-token-a',
        SecureAuthStorage.legacyPrefRefreshKey: 'legacy-token-b',
      });

      // Cause read-back verification to fail after writes
      mockDriver.corruptReadBackAfterWrite = true;

      final status = await secureStorage.initializeAndMigrate();
      expect(status, equals(MigrationStatus.failed));

      // Legacy keys must NOT be deleted
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), equals('legacy-token-a'));
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), equals('legacy-token-b'));

      // Secure storage must be rolled back (no partial writes left active)
      expect(mockDriver.storage.isEmpty, isTrue);
    });

    test('6. Failed secure write preserves legacy credentials and rolls back', () async {
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'legacy-token-x',
        SecureAuthStorage.legacyPrefRefreshKey: 'legacy-token-y',
      });

      // Fail write on refresh token
      mockDriver.failOnSpecificKey = SecureAuthStorage.keyRefreshToken;

      final status = await secureStorage.initializeAndMigrate();
      expect(status, equals(MigrationStatus.failed));

      // Legacy credentials preserved
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), equals('legacy-token-x'));
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), equals('legacy-token-y'));

      // Rolled back
      expect(mockDriver.storage.isEmpty, isTrue);
    });

    test('7. Partial legacy credentials abort migration and are preserved safely', () async {
      // Only access token exists in SharedPreferences, refresh token is missing
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'partial-legacy-access',
      });

      final status = await secureStorage.initializeAndMigrate();
      expect(status, equals(MigrationStatus.incompleteLegacyData));

      // Secure storage must remain untouched
      expect(mockDriver.storage.isEmpty, isTrue);

      // Legacy key preserved
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), equals('partial-legacy-access'));
    });

    test('8. Partial secure credentials do not mix with legacy credentials', () async {
      // Secure storage only has access token
      mockDriver.storage[SecureAuthStorage.keyAccessToken] = 'partial-secure-access';

      // SharedPreferences has refresh token
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefRefreshKey: 'legacy-refresh',
      });

      final status = await secureStorage.initializeAndMigrate();
      expect(status, equals(MigrationStatus.partialSecureData));

      // Never mixes the two sources
      final creds = await secureStorage.getCredentials();
      expect(creds, isNull);
    });

    test('9. Secure write succeeds for access token but fails for refresh token -> rolls back and throws', () async {
      mockDriver.failOnSpecificKey = SecureAuthStorage.keyRefreshToken;

      await expectLater(
        () => secureStorage.saveCredentials(
          accessToken: 'new-access-token',
          refreshToken: 'new-refresh-token',
        ),
        throwsA(isA<SecureStorageException>()),
      );

      // Both tokens must be rolled back
      expect(mockDriver.storage[SecureAuthStorage.keyAccessToken], isNull);
      expect(mockDriver.storage[SecureAuthStorage.keyRefreshToken], isNull);
    });

    test('10. Keystore platform failure does not trigger plaintext fallback or credential deletion', () async {
      mockDriver.storage[SecureAuthStorage.keyAccessToken] = 'saved-access';
      mockDriver.storage[SecureAuthStorage.keyRefreshToken] = 'saved-refresh';

      // Seed SharedPreferences with an old token
      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'plaintext-fallback-trap',
      });

      // Simulate Keystore hardware exception
      mockDriver.failOnRead = true;

      await expectLater(
        () => secureStorage.getCredentials(),
        throwsA(isA<SecureStorageException>()),
      );

      // Credentials in secure driver are NOT deleted
      mockDriver.failOnRead = false;
      final creds = await secureStorage.getCredentials();
      expect(creds!.accessToken, equals('saved-access'));
      expect(creds.accessToken, isNot(equals('plaintext-fallback-trap')));
    });

    test('11. deleteAllTokens() removes both secure tokens and legacy plaintext keys', () async {
      mockDriver.storage[SecureAuthStorage.keyAccessToken] = 'secure-a';
      mockDriver.storage[SecureAuthStorage.keyRefreshToken] = 'secure-r';

      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'legacy-a',
        SecureAuthStorage.legacyPrefRefreshKey: 'legacy-r',
      });

      await secureStorage.deleteAllTokens();

      expect(mockDriver.storage.isEmpty, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), isNull);
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), isNull);
      expect(await secureStorage.hasCredentials(), isFalse);
    });
  });

  group('SEC-01A: SupabaseAuthRepository Fail-Closed Persistence & Lifecycle Tests', () {
    const sampleLoginSuccessJson = '{"access_token": "live-jwt-access-token-123", "refresh_token": "live-jwt-refresh-token-456", "user": {"id": "patient-uuid-123", "email": "patient@example.com", "user_metadata": {"name": "Jane Doe", "phone": "+919876543210", "dob": "1990-01-01", "gender": "Female"}}}';

    test('12. Login token persistence failure does not report authenticated success and rolls back', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://test.supabase.co',
        supabaseAnonKey: 'anon-key-123',
        isReleaseMode: false,
      );

      // Cause secure storage write to fail
      mockDriver.failOnWrite = true;

      final mockHttp = MockClient((request) async {
        return http.Response(sampleLoginSuccessJson, 200);
      });

      final authRepo = SupabaseAuthRepository(
        secureStorage: secureStorage,
        httpClient: mockHttp,
      );

      final result = await authRepo.signIn(
        email: 'patient@example.com',
        password: 'Password123!',
      );

      // Must fail closed!
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<AuthFailure>());
      expect(result.failureOrNull?.message, contains('Failed to securely store authentication session'));

      // Auth state controller must not be logged in
      expect(authRepo.currentUser, isNull);

      // Secure storage must have no saved credentials
      expect(mockDriver.storage.isEmpty, isTrue);

      authRepo.dispose();
      AppConfig.resetForTesting();
    });

    test('13. Registration token persistence failure does not report authenticated success', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://test.supabase.co',
        supabaseAnonKey: 'anon-key-123',
        isReleaseMode: false,
      );

      mockDriver.failOnWrite = true;

      final mockHttp = MockClient((request) async {
        return http.Response(sampleLoginSuccessJson, 200);
      });

      final authRepo = SupabaseAuthRepository(
        secureStorage: secureStorage,
        httpClient: mockHttp,
      );

      final result = await authRepo.signUp(
        email: 'newpatient@example.com',
        password: 'Password123!',
        name: 'Jane Doe',
        acknowledgedTerms: true,
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<AuthFailure>());
      expect(authRepo.currentUser, isNull);
      expect(mockDriver.storage.isEmpty, isTrue);

      authRepo.dispose();
      AppConfig.resetForTesting();
    });

    test('14. Successful login stores tokens in SecureAuthStorage and NOT in SharedPreferences', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://test.supabase.co',
        supabaseAnonKey: 'anon-key-123',
        isReleaseMode: false,
      );

      final mockHttp = MockClient((request) async {
        return http.Response(sampleLoginSuccessJson, 200);
      });

      final authRepo = SupabaseAuthRepository(
        secureStorage: secureStorage,
        httpClient: mockHttp,
      );

      final result = await authRepo.signIn(
        email: 'patient@example.com',
        password: 'Password123!',
      );

      expect(result.isSuccess, isTrue);
      expect(authRepo.currentUser?.email, equals('patient@example.com'));

      // Tokens stored in secure storage
      expect(mockDriver.storage[SecureAuthStorage.keyAccessToken], equals('live-jwt-access-token-123'));
      expect(mockDriver.storage[SecureAuthStorage.keyRefreshToken], equals('live-jwt-refresh-token-456'));

      // SharedPreferences does NOT contain tokens
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), isNull);
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), isNull);

      authRepo.dispose();
      AppConfig.resetForTesting();
    });

    test('15. Logout cleans local credentials even when remote revocation fails', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://test.supabase.co',
        supabaseAnonKey: 'anon-key-123',
        isReleaseMode: false,
      );

      // Pre-seed secure storage and legacy storage
      mockDriver.storage[SecureAuthStorage.keyAccessToken] = 'to-delete-access';
      mockDriver.storage[SecureAuthStorage.keyRefreshToken] = 'to-delete-refresh';

      SharedPreferences.setMockInitialValues({
        SecureAuthStorage.legacyPrefTokenKey: 'legacy-to-delete',
        'nuroved_supabase_user_cache': '{"id": "p1"}',
      });

      // Simulate remote network failure on /logout
      final mockHttp = MockClient((request) async {
        throw http.ClientException('Network unreachable');
      });

      final authRepo = SupabaseAuthRepository(
        secureStorage: secureStorage,
        httpClient: mockHttp,
      );

      final result = await authRepo.signOut();
      expect(result.isSuccess, isTrue);

      // Secure tokens are purged
      expect(mockDriver.storage.isEmpty, isTrue);

      // SharedPreferences tokens and user cache are purged
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SecureAuthStorage.legacyPrefTokenKey), isNull);
      expect(prefs.getString(SecureAuthStorage.legacyPrefRefreshKey), isNull);
      expect(prefs.getString('nuroved_supabase_user_cache'), isNull);

      authRepo.dispose();
      AppConfig.resetForTesting();
    });

    test('16. Profile repository reads tokens through shared SecureAuthStorage and succeeds', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://test.supabase.co',
        supabaseAnonKey: 'anon-key-123',
        isReleaseMode: false,
      );

      mockDriver.storage[SecureAuthStorage.keyAccessToken] = 'secure-profile-access-token';
      mockDriver.storage[SecureAuthStorage.keyRefreshToken] = 'secure-profile-refresh-token';

      const authenticatedUser = UserProfile(
        id: 'caller-uuid-1',
        name: 'Authenticated Caller',
        email: 'caller@example.com',
        phone: '+919876543210',
        dateOfBirth: '1990-01-01',
        gender: 'Male',
        height: '175',
        weight: '70',
        bloodGroup: 'O+',
        allergies: [],
        chronicConditions: [],
      );

      final authRepo = FakeAuthRepository(initialUser: authenticatedUser);

      final mockHttp = MockClient((request) async {
        expect(request.headers['Authorization'], equals('Bearer secure-profile-access-token'));
        return http.Response(
          '[{"user_id": "user-uuid-1", "nuroved_id": "NV-1234-5678", "display_name": "Ramesh Patel"}]',
          200,
        );
      });

      final profileRepo = SupabaseProfileRepository(
        authRepository: authRepo,
        secureStorage: secureStorage,
        httpClient: mockHttp,
      );

      // Verify profile repository uses secure storage access token in Authorization header
      final profileResult = await profileRepo.lookupUserByNurovedId('NV-1234-5678');
      expect(profileResult.isSuccess, isTrue);
      expect(profileResult.dataOrNull?.displayName, equals('Ramesh Patel'));

      // Verify direct access token getter on secure storage
      final token = await secureStorage.getAccessToken();
      expect(token, equals('secure-profile-access-token'));

      authRepo.dispose();
      AppConfig.resetForTesting();
    });
  });
}
