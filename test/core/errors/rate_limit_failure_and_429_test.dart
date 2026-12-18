import 'dart:convert';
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
import 'package:nuroved_patient/core/services/storage/secure_profile_storage.dart';
import 'package:nuroved_patient/core/utils/retry_after_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

// In-memory mock storage driver implementing ISecureStorageDriver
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

  late UserProfile testUser;
  late FakeAuthRepository mockAuth;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'nuroved_supabase_access_token': 'mock-access-token-123',
      'nuroved_supabase_refresh_token': 'mock-refresh-token-123',
    });

    testUser = const UserProfile(
      id: '11111111-1111-4111-8111-111111111111',
      name: 'Test Patient',
      email: 'patient@nuroved.com',
      phone: '+919876543210',
      dateOfBirth: '15/05/1975',
      gender: 'Male',
      height: '172',
      weight: '70',
      bloodGroup: 'B+',
      allergies: [],
      chronicConditions: [],
    );

    mockAuth = FakeAuthRepository(initialUser: testUser);

    AppConfig.setTestOverrides(
      supabaseUrl: 'https://test-project.supabase.co',
      supabaseAnonKey: 'test-anon-key',
    );
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC09-STEP-01: RateLimitFailure Model', () {
    test('default constructor preserves backwards compatibility', () {
      const failure = RateLimitFailure();
      expect(failure.message, 'Lookup limit reached. Please wait a few minutes before trying again.');
      expect(failure.code, 'P0004');
      expect(failure.retryAfter, isNull);
      expect(failure.resetAt, isNull);
      expect(failure.cause, isNull);
    });

    test('custom retryAfter and resetAt properties are populated correctly', () {
      final now = DateTime.utc(2026, 11, 9, 12, 0, 0);
      final resetTime = now.add(const Duration(seconds: 120));
      final failure = RateLimitFailure(
        message: 'Too many requests.',
        code: 'HTTP_429',
        retryAfter: const Duration(seconds: 120),
        resetAt: resetTime,
        cause: 'RateLimit',
      );

      expect(failure.message, 'Too many requests.');
      expect(failure.code, 'HTTP_429');
      expect(failure.retryAfter, const Duration(seconds: 120));
      expect(failure.resetAt, resetTime);
      expect(failure.cause, 'RateLimit');
    });

    test('equality and hashCode support retryAfter and resetAt', () {
      final t1 = DateTime.utc(2026, 11, 9, 12, 0, 0);
      final failureA = RateLimitFailure(
        message: 'Wait',
        code: 'HTTP_429',
        retryAfter: const Duration(seconds: 30),
        resetAt: t1,
      );
      final failureB = RateLimitFailure(
        message: 'Wait',
        code: 'HTTP_429',
        retryAfter: const Duration(seconds: 30),
        resetAt: t1,
      );
      final failureC = RateLimitFailure(
        message: 'Wait',
        code: 'HTTP_429',
        retryAfter: const Duration(seconds: 60),
        resetAt: t1.add(const Duration(seconds: 30)),
      );

      expect(failureA, equals(failureB));
      expect(failureA.hashCode, equals(failureB.hashCode));
      expect(failureA, isNot(equals(failureC)));
    });

    test('toString includes retryAfter and resetAt metadata', () {
      const failure = RateLimitFailure(
        message: 'Slow down',
        code: 'HTTP_429',
        retryAfter: Duration(seconds: 45),
      );
      expect(failure.toString(), contains('retryAfter: 0:00:45.000000'));
      expect(failure.toString(), contains('code: HTTP_429'));
    });
  });

  group('SEC09-STEP-01: RetryAfterParser Utility', () {
    final fixedNow = DateTime.utc(2026, 11, 9, 12, 0, 0);

    test('parses delta-seconds integer header', () {
      final result = RetryAfterParser.parse(
        {'Retry-After': '120'},
        nowProvider: () => fixedNow,
      );
      expect(result.retryAfter, const Duration(seconds: 120));
      expect(result.resetAt, fixedNow.add(const Duration(seconds: 120)));
    });

    test('parses zero delta-seconds as Duration.zero', () {
      final result = RetryAfterParser.parse(
        {'Retry-After': '0'},
        nowProvider: () => fixedNow,
      );
      expect(result.retryAfter, Duration.zero);
      expect(result.resetAt, fixedNow);
    });

    test('clamps negative delta-seconds safely to Duration.zero', () {
      final result = RetryAfterParser.parse(
        {'Retry-After': '-30'},
        nowProvider: () => fixedNow,
      );
      expect(result.retryAfter, Duration.zero);
      expect(result.resetAt, fixedNow);
    });

    test('handles case-insensitive header names and whitespace', () {
      final variations = [
        {'retry-after': ' 45 '},
        {'RETRY-AFTER': '45'},
        {'Retry-After': '45'},
        {' ReTrY-AfTeR ': '45'},
      ];

      for (final headers in variations) {
        final result = RetryAfterParser.parse(headers, nowProvider: () => fixedNow);
        expect(result.retryAfter, const Duration(seconds: 45));
        expect(result.resetAt, fixedNow.add(const Duration(seconds: 45)));
      }
    });

    test('parses valid RFC 1123 HTTP-date in future', () {
      const futureDate = 'Mon, 09 Nov 2026 12:05:00 GMT';
      final result = RetryAfterParser.parse(
        {'Retry-After': futureDate},
        nowProvider: () => fixedNow,
      );
      expect(result.retryAfter, const Duration(minutes: 5));
      expect(result.resetAt, DateTime.utc(2026, 11, 9, 12, 5, 0));
    });

    test('handles past HTTP-date safely by setting duration to Duration.zero', () {
      const pastDate = 'Mon, 09 Nov 2026 11:55:00 GMT';
      final result = RetryAfterParser.parse(
        {'Retry-After': pastDate},
        nowProvider: () => fixedNow,
      );
      expect(result.retryAfter, Duration.zero);
      expect(result.resetAt, DateTime.utc(2026, 11, 9, 11, 55, 0));
    });

    test('parses valid ISO-8601 timestamp in future', () {
      const isoFuture = '2026-11-09T12:02:30Z';
      final result = RetryAfterParser.parse(
        {'Retry-After': isoFuture},
        nowProvider: () => fixedNow,
      );
      expect(result.retryAfter, const Duration(seconds: 150));
      expect(result.resetAt, DateTime.utc(2026, 11, 9, 12, 2, 30));
    });

    test('handles missing, null, empty, or whitespace header safely', () {
      expect(RetryAfterParser.parse(null).hasValue, isFalse);
      expect(RetryAfterParser.parse({}).hasValue, isFalse);
      expect(RetryAfterParser.parse({'Retry-After': ''}).hasValue, isFalse);
      expect(RetryAfterParser.parse({'Retry-After': '   '}).hasValue, isFalse);
    });

    test('handles malformed string or massive overflow without throwing', () {
      expect(RetryAfterParser.parse({'Retry-After': 'invalid-not-a-number'}).hasValue, isFalse);
      expect(RetryAfterParser.parse({'Retry-After': '999999999999999999999999999999999999999999999'}).hasValue, isFalse);
    });
  });

  group('SEC09-STEP-01: SupabaseProfileRepository HTTP 429 & Rate Limit Detection', () {
    test('maps HTTP 429 with Retry-After header to RateLimitFailure', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': '429',
            'message': 'Too many requests on profile endpoint.',
          }),
          429,
          headers: {
            'content-type': 'application/json',
            'retry-after': '90',
          },
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.getProfile();
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<RateLimitFailure>());
      final failure = result.failureOrNull as RateLimitFailure;
      expect(failure.code, '429');
      expect(failure.message, 'Too many requests on profile endpoint.');
      expect(failure.retryAfter, const Duration(seconds: 90));
      expect(failure.resetAt, isNotNull);
    });

    test('maps HTTP 429 with non-JSON plain text body to RateLimitFailure', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          'Rate limit reached: Kong API Gateway',
          429,
          headers: {
            'content-type': 'text/plain',
            'retry-after': '30',
          },
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.getFamilyMembers();
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<RateLimitFailure>());
      final failure = result.failureOrNull as RateLimitFailure;
      expect(failure.code, 'HTTP_429');
      expect(failure.message, contains('Rate limit reached'));
      expect(failure.retryAfter, const Duration(seconds: 30));
    });

    test('preserves existing non-429 error mapping semantics', () async {
      // 401 Unauthorized
      final mock401Client = MockClient((request) async => http.Response('{"message":"JWT expired"}', 401));
      final repo401 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mock401Client);
      final res401 = await repo401.getProfile();
      expect(res401.failureOrNull, isA<AuthFailure>());

      // 404 Not Found
      final mock404Client = MockClient((request) async => http.Response('{"message":"Profile not found"}', 404));
      final repo404 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mock404Client);
      final res404 = await repo404.getProfile();
      expect(res404.failureOrNull, isA<NotFoundFailure>());

      // 409 Conflict
      final mock409Client = MockClient((request) async => http.Response('{"message":"Duplicate entry"}', 409));
      final repo409 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mock409Client);
      final res409 = await repo409.getProfile();
      expect(res409.failureOrNull, isA<ValidationFailure>());

      // 500 Server Error
      final mock500Client = MockClient((request) async => http.Response('{"message":"Internal DB error"}', 500));
      final repo500 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mock500Client);
      final res500 = await repo500.getProfile();
      expect(res500.failureOrNull, isA<ServerFailure>());
    });
  });

  group('SEC09-STEP-01: SupabaseAuthRepository HTTP 429 & Rate Limit Detection', () {
    test('signIn maps HTTP 429 with Retry-After to RateLimitFailure', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 429,
            'msg': 'Too many sign-in attempts. Please try again in 45 seconds.',
          }),
          429,
          headers: {
            'content-type': 'application/json',
            'retry-after': '45',
          },
        );
      });

      final repo = SupabaseAuthRepository(
        secureStorage: SecureAuthStorage(driver: MockSecureStorageDriver()),
        secureProfileStorage: SecureProfileStorage(driver: MockSecureStorageDriver()),
        httpClient: mockClient,
      );

      final result = await repo.signIn(email: 'patient@nuroved.com', password: 'password123');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<RateLimitFailure>());
      final failure = result.failureOrNull as RateLimitFailure;
      expect(failure.message, contains('Too many sign-in attempts'));
      expect(failure.code, '429');
      expect(failure.retryAfter, const Duration(seconds: 45));
      expect(failure.resetAt, isNotNull);
    });

    test('signIn retains AuthFailure for ordinary invalid credentials (HTTP 400)', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error_description': 'Invalid login credentials',
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseAuthRepository(
        secureStorage: SecureAuthStorage(driver: MockSecureStorageDriver()),
        secureProfileStorage: SecureProfileStorage(driver: MockSecureStorageDriver()),
        httpClient: mockClient,
      );

      final result = await repo.signIn(email: 'patient@nuroved.com', password: 'wrongpassword');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<AuthFailure>());
      expect(result.failureOrNull, isNot(isA<RateLimitFailure>()));
      expect(result.failureOrNull!.message, 'Invalid login credentials');
    });

    test('signUp maps HTTP 429 with Retry-After to RateLimitFailure', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'msg': 'Sign-up rate limit exceeded. Please try again later.',
          }),
          429,
          headers: {
            'content-type': 'application/json',
            'Retry-After': '300',
          },
        );
      });

      final repo = SupabaseAuthRepository(
        secureStorage: SecureAuthStorage(driver: MockSecureStorageDriver()),
        secureProfileStorage: SecureProfileStorage(driver: MockSecureStorageDriver()),
        httpClient: mockClient,
      );

      final result = await repo.signUp(
        email: 'newuser@nuroved.com',
        password: 'Password123!',
        name: 'New User',
        acknowledgedTerms: true,
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<RateLimitFailure>());
      final failure = result.failureOrNull as RateLimitFailure;
      expect(failure.message, contains('Sign-up rate limit exceeded'));
      expect(failure.retryAfter, const Duration(seconds: 300));
    });

    test('resetPassword maps HTTP 429 with Retry-After to RateLimitFailure', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'msg': 'For security purposes, you can only request this once every 60 seconds',
          }),
          429,
          headers: {
            'content-type': 'application/json',
            'retry-after': '60',
          },
        );
      });

      final repo = SupabaseAuthRepository(
        secureStorage: SecureAuthStorage(driver: MockSecureStorageDriver()),
        secureProfileStorage: SecureProfileStorage(driver: MockSecureStorageDriver()),
        httpClient: mockClient,
      );

      final result = await repo.resetPassword('patient@nuroved.com');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<RateLimitFailure>());
      final failure = result.failureOrNull as RateLimitFailure;
      expect(failure.message, contains('once every 60 seconds'));
      expect(failure.retryAfter, const Duration(seconds: 60));
    });

    test('restoreSession preserves offline credentials when /auth/v1/user returns HTTP 429', () async {
      final secureStorage = SecureAuthStorage(driver: MockSecureStorageDriver());
      final secureProfile = SecureProfileStorage(driver: MockSecureStorageDriver());

      // Pre-seed stored credentials and offline cached profile
      await secureStorage.saveCredentials(accessToken: 'initial-access-token', refreshToken: 'initial-refresh-token');
      await secureProfile.saveProfile(
        'patient-123',
        const UserProfile(
          id: 'patient-123',
          name: 'Saved Patient',
          email: 'saved@nuroved.com',
          phone: '+919999999999',
          dateOfBirth: '15/05/1975',
          gender: 'Female',
          height: '165',
          weight: '60',
          bloodGroup: 'O+',
          allergies: [],
          chronicConditions: [],
        ),
      );
      await secureProfile.saveAuthenticatedUserId('patient-123');

      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/auth/v1/user')) {
          return http.Response('Too Many Requests', 429, headers: {'retry-after': '30'});
        }
        return http.Response('Not Found', 404);
      });

      final repo = SupabaseAuthRepository(
        secureStorage: secureStorage,
        secureProfileStorage: secureProfile,
        httpClient: mockClient,
      );

      final result = await repo.restoreSession();
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull?.id, 'patient-123');

      // Verify credentials were preserved and NOT deleted
      final remainingCredentials = await secureStorage.getCredentials();
      expect(remainingCredentials, isNotNull);
      expect(remainingCredentials!.accessToken, 'initial-access-token');
    });
  });

  group('SEC09-STEP-02B: SupabaseProfileRepository PostgreSQL P0004 Server Message Preservation', () {
    test('existing SEC-02 P0004 response preserves server message when supplied', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': 'Lookup rate limit exceeded: 10 lookups per 5 minutes allowed.',
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.lookupUserByNurovedId('NV-8821-4402');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<RateLimitFailure>());
      final failure = result.failureOrNull as RateLimitFailure;
      expect(failure.code, 'P0004');
      expect(failure.message, 'Lookup rate limit exceeded: 10 lookups per 5 minutes allowed.');
    });

    test('P0004 responses without usable message retain SEC-02 lookup fallback', () async {
      // Test missing message key
      final mockClientMissing = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': 'P0004'}),
          400,
          headers: {'content-type': 'application/json'},
        );
      });
      final repoMissing = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientMissing);
      final resMissing = await repoMissing.lookupUserByNurovedId('NV-8821-4402');
      expect((resMissing.failureOrNull as RateLimitFailure).message,
          'Lookup limit reached. Please wait a few minutes before trying again.');

      // Test empty string message
      final mockClientEmpty = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': 'P0004', 'message': '   '}),
          400,
          headers: {'content-type': 'application/json'},
        );
      });
      final repoEmpty = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientEmpty);
      final resEmpty = await repoEmpty.lookupUserByNurovedId('NV-8821-4402');
      expect((resEmpty.failureOrNull as RateLimitFailure).message,
          'Lookup limit reached. Please wait a few minutes before trying again.');

      // Test generic "Database error" message
      final mockClientGeneric = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': 'P0004', 'message': 'Database error'}),
          400,
          headers: {'content-type': 'application/json'},
        );
      });
      final repoGeneric = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientGeneric);
      final resGeneric = await repoGeneric.lookupUserByNurovedId('NV-8821-4402');
      expect((resGeneric.failureOrNull as RateLimitFailure).message,
          'Lookup limit reached. Please wait a few minutes before trying again.');
    });

    test('family connection cooldown and quota messages are preserved', () async {
      // Pair cooldown active message
      const cooldownMsg =
          'Pair cooldown active: connection requests with this user are blocked for 24 hours following cancellation or rejection';
      final mockCooldownClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': cooldownMsg,
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final repoCooldown = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockCooldownClient);
      final resCooldown = await repoCooldown.sendConnectionRequest(
        recipientNurovedId: 'NV-8821-4402',
        relation: 'Sister',
      );
      expect(resCooldown.isFailure, isTrue);
      expect(resCooldown.failureOrNull, isA<RateLimitFailure>());
      final failureCooldown = resCooldown.failureOrNull as RateLimitFailure;
      expect(failureCooldown.code, 'P0004');
      expect(failureCooldown.message, cooldownMsg);

      // Hourly family connection quota exceeded message
      const quotaMsg = 'Rate limit exceeded: maximum 10 outgoing connection requests per hour';
      final mockQuotaClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': quotaMsg,
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final repoQuota = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockQuotaClient);
      final resQuota = await repoQuota.sendConnectionRequest(
        recipientNurovedId: 'NV-8821-4402',
        relation: 'Brother',
      );
      expect(resQuota.isFailure, isTrue);
      expect(resQuota.failureOrNull, isA<RateLimitFailure>());
      final failureQuota = resQuota.failureOrNull as RateLimitFailure;
      expect(failureQuota.code, 'P0004');
      expect(failureQuota.message, quotaMsg);
    });

    test('medical-file authorization throttle messages are preserved', () async {
      const medAuthMsg = 'Rate limit exceeded: maximum 30 medical file authorizations per 5 minutes';
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': medAuthMsg,
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClient);
      final res = await repo.getProfile();
      expect(res.isFailure, isTrue);
      expect(res.failureOrNull, isA<RateLimitFailure>());
      final failure = res.failureOrNull as RateLimitFailure;
      expect(failure.code, 'P0004');
      expect(failure.message, medAuthMsg);
    });

    test('Retry-After metadata remains intact with P0004 responses', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': 'Cooldown active',
          }),
          400,
          headers: {
            'content-type': 'application/json',
            'retry-after': '180',
          },
        );
      });

      final repo = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClient);
      final res = await repo.lookupUserByNurovedId('NV-8821-4402');
      expect(res.isFailure, isTrue);
      expect(res.failureOrNull, isA<RateLimitFailure>());
      final failure = res.failureOrNull as RateLimitFailure;
      expect(failure.code, 'P0004');
      expect(failure.message, 'Cooldown active');
      expect(failure.retryAfter, const Duration(seconds: 180));
      expect(failure.resetAt, isNotNull);
    });

    test('non-P0004 error mapping and ordinary errors remain unchanged and are not reclassified', () async {
      // 42501 Insufficient privilege
      final mockClient42501 = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': '42501', 'message': 'Access forbidden'}),
          403,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo42501 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClient42501);
      final res42501 = await repo42501.getProfile();
      expect(res42501.failureOrNull, isA<AuthFailure>());

      // 40903 Identifier collision
      final mockClient40903 = MockClient((request) async {
        return http.Response(
          jsonEncode({'code': '40903', 'details': 'ERR_NUROVED_ID_COLLISION'}),
          409,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo40903 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClient40903);
      final res40903 = await repo40903.getProfile();
      expect(res40903.failureOrNull, isA<CollisionFailure>());

      // 404 Not Found
      final mockClient404 = MockClient((request) async {
        return http.Response(
          jsonEncode({'message': 'Record not found'}),
          404,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo404 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClient404);
      final res404 = await repo404.getProfile();
      expect(res404.failureOrNull, isA<NotFoundFailure>());

      // 409 Conflict / ValidationFailure
      final mockClient409 = MockClient((request) async {
        return http.Response(
          jsonEncode({'message': 'Relation already exists'}),
          409,
          headers: {'content-type': 'application/json'},
        );
      });
      final repo409 = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClient409);
      final res409 = await repo409.getProfile();
      expect(res409.failureOrNull, isA<ValidationFailure>());
    });

    test('handles malformed, empty, non-JSON bodies and dumped JSON messages safely', () async {
      // Non-JSON plain text body (HTML error page)
      final mockClientHtml = MockClient((request) async {
        return http.Response('<html><body>502 Bad Gateway</body></html>', 502);
      });
      final repoHtml = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientHtml);
      final resHtml = await repoHtml.getProfile();
      expect(resHtml.failureOrNull, isA<ServerFailure>());
      expect(resHtml.failureOrNull!.message, contains('HTTP 502'));

      // JSON array body (not a map)
      final mockClientArray = MockClient((request) async {
        return http.Response('[{"error": "something"}]', 400);
      });
      final repoArray = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientArray);
      final resArray = await repoArray.getProfile();
      expect(resArray.failureOrNull, isA<ServerFailure>());
      expect(resArray.failureOrNull!.message, contains('HTTP 400'));

      // Empty response body
      final mockClientEmpty = MockClient((request) async {
        return http.Response('', 500);
      });
      final repoEmpty = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientEmpty);
      final resEmpty = await repoEmpty.getProfile();
      expect(resEmpty.failureOrNull, isA<ServerFailure>());
      expect(resEmpty.failureOrNull!.message, contains('HTTP 500'));

      // P0004 with dumped raw JSON message does not expose raw json object to user
      final mockClientRawJson = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': '{"internal_token": "secret-12345", "user": "abc"}',
          }),
          400,
          headers: {'content-type': 'application/json'},
        );
      });
      final repoRawJson = SupabaseProfileRepository(authRepository: mockAuth, httpClient: mockClientRawJson);
      final resRawJson = await repoRawJson.lookupUserByNurovedId('NV-8821-4402');
      expect(resRawJson.failureOrNull, isA<RateLimitFailure>());
      expect((resRawJson.failureOrNull as RateLimitFailure).message,
          'Lookup limit reached. Please wait a few minutes before trying again.');
    });
  });
}
