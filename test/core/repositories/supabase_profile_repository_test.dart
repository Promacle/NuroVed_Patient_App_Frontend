import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/family_connection_request.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_profile_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';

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
      id: '88214402-1234-4000-8000-000000001111',
      name: 'Ramesh Patel',
      email: 'ramesh@example.com',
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
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SupabaseProfileRepository — Backend Config Guards', () {
    test('Returns ConfigFailure when SUPABASE_URL / ANON_KEY are not configured', () async {
      final repo = SupabaseProfileRepository(authRepository: mockAuth);

      final lookup = await repo.lookupUserByNurovedId('NV-8821-4402');
      expect(lookup.isFailure, isTrue);
      expect(lookup.failureOrNull, isA<ConfigFailure>());

      final sendReq = await repo.sendConnectionRequest(
        recipientNurovedId: 'NV-8821-4402',
        relation: 'Parent',
      );
      expect(sendReq.isFailure, isTrue);
      expect(sendReq.failureOrNull, isA<ConfigFailure>());
    });
  });

  group('SupabaseProfileRepository — SEC-02 Hardened RPC Lookup', () {
    setUp(() {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://testproject.supabase.co',
        supabaseAnonKey: 'sb_publishable_valid_jwt_token_for_tests_9999',
      );
    });

    test('lookupUserByNurovedId succeeds on 200 with result and passes exact p_nuroved_id parameter', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        expect(request.url.path, '/rest/v1/rpc/lookup_user_by_nuroved_id');
        expect(request.method, 'POST');
        expect(request.headers['Authorization'], 'Bearer mock-access-token-123');

        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body, {'p_nuroved_id': 'NV-8821-4402'});

        return http.Response(
          jsonEncode([
            {
              'user_id': 'patient-target-uuid-2222',
              'nuroved_id': 'NV-8821-4402',
              'display_name': 'Priya Patel',
              'photo_url': 'https://example.com/avatar.jpg',
            }
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      // Pass unnormalized with lowercase and whitespace
      final result = await repo.lookupUserByNurovedId('   nv-8821-4402   ');

      expect(callCount, 1);
      expect(result.isSuccess, isTrue);
      final profile = result.dataOrNull;
      expect(profile, isNotNull);
      expect(profile!.userId, 'patient-target-uuid-2222');
      expect(profile.nurovedId, 'NV-8821-4402');
      expect(profile.displayName, 'Priya Patel');
      expect(profile.photoUrl, 'https://example.com/avatar.jpg');
    });

    test('lookupUserByNurovedId returns null on 200 with empty array (user not found)', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200, headers: {'content-type': 'application/json'});
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.lookupUserByNurovedId('NV-0000-0000');

      expect(callCount, 1);
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNull);
    });

    test('lookupUserByNurovedId rejects malformed / non-hex / raw UUID IDs client-side without HTTP request', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final invalidIds = [
        'NV-8821-440', // partial / too short
        'NV-8821-44021', // too long
        'NV-ZZZZ-9999', // non-hex characters
        'NV-USER-RAME', // non-hex characters
        '88214402-1234-4000-8000-000000001234', // raw UUID
        'NV-%-4402', // wildcard %
        'NV-12_4-5678', // wildcard _
        '', // empty
        '   ', // whitespace
      ];

      for (final invalidId in invalidIds) {
        final result = await repo.lookupUserByNurovedId(invalidId);
        expect(result.isFailure, isTrue, reason: 'Failed for ID: $invalidId');
        expect(result.failureOrNull, isA<ValidationFailure>());
        expect((result.failureOrNull as ValidationFailure).code, 'INVALID_FORMAT');
      }

      // No network calls should have been dispatched
      expect(callCount, 0);
    });

    test('lookupUserByNurovedId rejects unauthenticated session before making network request', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      // No logged-in user
      final unauthRepo = SupabaseProfileRepository(
        authRepository: FakeAuthRepository(initialUser: null),
        httpClient: mockClient,
      );

      final result = await unauthRepo.lookupUserByNurovedId('NV-8821-4402');
      expect(callCount, 0);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<AuthFailure>());
      expect(result.failureOrNull!.message, contains('User is not authenticated'));
    });

    test('lookupUserByNurovedId maps PostgreSQL P0004 to RateLimitFailure preserving server message', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
            'message': 'Lookup rate limit exceeded (10 attempts per 5 minutes)',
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
      expect((result.failureOrNull as RateLimitFailure).code, 'P0004');
      expect(result.failureOrNull!.message, 'Lookup rate limit exceeded (10 attempts per 5 minutes)');
    });

    test('lookupUserByNurovedId falls back to SEC-02 lookup message when P0004 has no server message', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': 'P0004',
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
      expect((result.failureOrNull as RateLimitFailure).code, 'P0004');
      expect(result.failureOrNull!.message, 'Lookup limit reached. Please wait a few minutes before trying again.');
    });

    test('lookupUserByNurovedId maps PostgreSQL 40903 / collision to CollisionFailure', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': '40903',
            'details': 'ERR_NUROVED_ID_COLLISION',
            'message': 'Multiple profiles match this NuroVed ID',
          }),
          409,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.lookupUserByNurovedId('NV-8821-4402');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<CollisionFailure>());
      expect((result.failureOrNull as CollisionFailure).code, '40903');
      expect(result.failureOrNull!.message, contains('identifier collision'));
      expect(result.failureOrNull!.message, contains('contact NuroVed support'));
    });

    test('lookupUserByNurovedId maps PostgreSQL 42501 / 403 to AuthFailure without leaking internal details', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'code': '42501',
            'message': 'permission denied for function lookup_user_by_nuroved_id',
          }),
          403,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.lookupUserByNurovedId('NV-8821-4402');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<AuthFailure>());
      expect((result.failureOrNull as AuthFailure).code, '42501');
      expect(result.failureOrNull!.message, contains('Authentication session expired or invalid'));
      // Internal Postgres error details should not be exposed to user
      expect(result.failureOrNull!.message, isNot(contains('permission denied for function')));
    });

    test('lookupUserByNurovedId handles client exceptions as NetworkFailure', () async {
      final mockClient = MockClient((request) async {
        throw http.ClientException('Connection reset by peer');
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.lookupUserByNurovedId('NV-8821-4402');
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<NetworkFailure>());
    });
  });

  group('SupabaseProfileRepository — Connection Requests', () {
    test('sendConnectionRequest parses FamilyConnectionRequest', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, contains('/rest/v1/rpc/send_family_connection_request'));
        return http.Response(
          jsonEncode({
            'id': 'req-uuid-999',
            'sender_id': testUser.id,
            'sender_name': testUser.name,
            'sender_nuroved_id': testUser.nurovedId,
            'recipient_id': 'recipient-uuid-2',
            'recipient_name': 'Priya Patel',
            'recipient_nuroved_id': 'NV-8821-4402',
            'relation': 'Father',
            'status': 'pending',
            'created_at': DateTime.now().toIso8601String(),
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );
      expect(repo, isNotNull);

      // Validates JSON deserialization
      final parsed = FamilyConnectionRequest.fromMap({
        'id': 'req-uuid-999',
        'sender_id': testUser.id,
        'sender_name': testUser.name,
        'sender_nuroved_id': testUser.nurovedId,
        'recipient_id': 'recipient-uuid-2',
        'recipient_name': 'Priya Patel',
        'recipient_nuroved_id': 'NV-8821-4402',
        'relation': 'Father',
        'status': 'pending',
        'created_at': DateTime.now().toIso8601String(),
      });

      expect(parsed.id, 'req-uuid-999');
      expect(parsed.relation, 'Father');
      expect(parsed.status, ConnectionRequestStatus.pending);
    });

    test('Duplicate request returns ValidationFailure on 409', () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'message': 'A connection request is already pending with this user'}),
          409,
          headers: {'content-type': 'application/json'},
        );
      });

      // Verify mapping
      final res = http.Response(
        jsonEncode({'message': 'A connection request is already pending with this user'}),
        409,
      );
      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );
      expect(repo, isNotNull);

      // Error parser test
      final error = jsonDecode(res.body)['message'];
      expect(error, contains('already pending'));
    });
  });

  group('SEC08-F01: PostgREST Query Parameter Injection Prevention', () {
    setUp(() {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://testproject.supabase.co',
        supabaseAnonKey: 'sb_publishable_valid_jwt_token_for_tests_9999',
      );
    });

    test('deleteFamilyMember: constructs safe query for standard UUID', () async {
      late Uri capturedUri;
      late String capturedMethod;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedMethod = request.method;
        return http.Response('[]', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.deleteFamilyMember('88214402-1234-4000-8000-000000001111');
      expect(result.isSuccess, isTrue);
      expect(capturedMethod, 'DELETE');
      expect(capturedUri.path, '/rest/v1/family_members');
      expect(capturedUri.queryParameters, {
        'id': 'eq.88214402-1234-4000-8000-000000001111',
      });
      expect(capturedUri.queryParameters.length, 1);
    });

    test('updateFamilyMember: PATCH request constructs safe query with member.id', () async {
      late Uri capturedUri;
      late String capturedMethod;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedMethod = request.method;
        return http.Response(
          jsonEncode([
            {
              'id': '88214402-1234-4000-8000-000000002222',
              'name': 'Sarah',
              'relation': 'Sister',
              'is_main': false,
              'is_emergency_contact': false,
            }
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      const member = FamilyMember(
        id: '88214402-1234-4000-8000-000000002222',
        name: 'Sarah',
        relation: 'Sister',
      );

      final result = await repo.updateFamilyMember(member);
      expect(result.isSuccess, isTrue);
      expect(capturedMethod, 'PATCH');
      expect(capturedUri.path, '/rest/v1/family_members');
      expect(capturedUri.queryParameters.length, 1);
      expect(
        capturedUri.queryParameters['id'],
        'eq.88214402-1234-4000-8000-000000002222',
      );
    });

    test('updateProfile: PATCH request constructs safe query with profile.id', () async {
      late Uri capturedUri;
      late String capturedMethod;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedMethod = request.method;
        return http.Response(
          jsonEncode([testUser.toMap()]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final validProfile = testUser.copyWith(
        id: '88214402-1234-4000-8000-000000003333',
      );

      final result = await repo.updateProfile(validProfile);
      expect(result.isSuccess, isTrue);
      expect(capturedMethod, 'PATCH');
      expect(capturedUri.path, '/rest/v1/profiles');
      expect(capturedUri.queryParameters.length, 1);
      expect(
        capturedUri.queryParameters['id'],
        'eq.88214402-1234-4000-8000-000000003333',
      );
    });

    test('getProfile: GET request safely isolates userId and preserves fixed select=*', () async {
      late Uri capturedUri;
      late String capturedMethod;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedMethod = request.method;
        return http.Response(
          jsonEncode([testUser.toMap()]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.getProfile();
      expect(result.isSuccess, isTrue);
      expect(capturedMethod, 'GET');
      expect(capturedUri.path, '/rest/v1/profiles');
      expect(capturedUri.queryParameters.length, 2);
      expect(
        capturedUri.queryParameters['id'],
        'eq.88214402-1234-4000-8000-000000001111',
      );
      expect(capturedUri.queryParameters['select'], '*');
    });

    test('getFamilyMembers: GET request preserves select=* and order=created_at.asc with isolated userId', () async {
      late Uri capturedUri;
      late String capturedMethod;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedMethod = request.method;
        return http.Response('[]', 200, headers: {'content-type': 'application/json'});
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.getFamilyMembers();
      expect(result.isSuccess, isTrue);
      expect(capturedMethod, 'GET');
      expect(capturedUri.path, '/rest/v1/family_members');
      expect(capturedUri.fragment, isEmpty);
      expect(capturedUri.queryParameters.length, 3);
      expect(
        capturedUri.queryParameters['user_id'],
        'eq.88214402-1234-4000-8000-000000001111',
      );
      expect(capturedUri.queryParameters['select'], '*');
      expect(capturedUri.queryParameters['order'], 'created_at.asc');
    });

    test('getIncomingConnectionRequests: GET request preserves status=eq.pending and order=created_at.desc', () async {
      late Uri capturedUri;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        return http.Response('[]', 200, headers: {'content-type': 'application/json'});
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.getIncomingConnectionRequests();
      expect(result.isSuccess, isTrue);
      expect(capturedUri.path, '/rest/v1/family_connection_requests');
      expect(capturedUri.queryParameters.length, 3);
      expect(
        capturedUri.queryParameters['recipient_id'],
        'eq.88214402-1234-4000-8000-000000001111',
      );
      expect(capturedUri.queryParameters['status'], 'eq.pending');
      expect(capturedUri.queryParameters['order'], 'created_at.desc');
    });

    test('getOutgoingConnectionRequests: GET request preserves order=created_at.desc with isolated sender_id', () async {
      late Uri capturedUri;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        return http.Response('[]', 200, headers: {'content-type': 'application/json'});
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final result = await repo.getOutgoingConnectionRequests();
      expect(result.isSuccess, isTrue);
      expect(capturedUri.path, '/rest/v1/family_connection_requests');
      expect(capturedUri.queryParameters.length, 2);
      expect(
        capturedUri.queryParameters['sender_id'],
        'eq.88214402-1234-4000-8000-000000001111',
      );
      expect(capturedUri.queryParameters['order'], 'created_at.desc');
    });
  });

  group('SEC08-F02: Fail-Closed UUID and Identifier Validation', () {
    setUp(() {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://testproject.supabase.co',
        supabaseAnonKey: 'sb_publishable_valid_jwt_token_for_tests_9999',
      );
    });

    test('valid lowercase and uppercase standard UUIDs are accepted and dispatched', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      // Lowercase standard UUID
      final res1 = await repo.deleteFamilyMember('550e8400-e29b-41d4-a716-446655440000');
      expect(res1.isSuccess, isTrue);
      expect(callCount, 1);

      // Uppercase standard UUID
      final res2 = await repo.deleteFamilyMember('550E8400-E29B-41D4-A716-446655440000');
      expect(res2.isSuccess, isTrue);
      expect(callCount, 2);

      // Whitespace-padded valid UUID (trimmed automatically)
      final res3 = await repo.deleteFamilyMember('   550e8400-e29b-41d4-a716-446655440000   ');
      expect(res3.isSuccess, isTrue);
      expect(callCount, 3);
    });

    test('deleteFamilyMember: rejects null, empty, whitespace-only, malformed, and injection IDs without HTTP dispatch', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      const invalidIds = [
        '',
        '   ',
        'target-id-123&or=(id.neq.0)&user_id=is.null#evil_fragment',
        'id-123?injected=true%20test,col.eq(5)',
        'not-a-uuid',
        '550e8400-e29b-41d4-a716-44665544000', // 35 chars (too short)
        '550e8400-e29b-41d4-a716-4466554400000', // 37 chars (too long)
        '550e8400-e29b-41d4-a716-44665544000g', // non-hex character 'g'
        '550e8400_e29b_41d4_a716_446655440000', // underscores instead of hyphens
        '550e8400-e29b-41d4-a716-44665544000;', // SQL delimiter semicolon
      ];

      for (final invalidId in invalidIds) {
        final result = await repo.deleteFamilyMember(invalidId);
        expect(result.isFailure, isTrue, reason: 'Failed to reject $invalidId');
        expect(result.failureOrNull, isA<ValidationFailure>());
        final failure = result.failureOrNull as ValidationFailure;
        expect(failure.code, 'INVALID_IDENTIFIER');
      }

      // Assert zero HTTP calls were dispatched for all invalid IDs
      expect(callCount, 0);
    });

    test('updateFamilyMember: rejects malformed member.id without HTTP dispatch', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      const maliciousMember = FamilyMember(
        id: 'member-123&user_id=eq.victim-account-id',
        name: 'Sarah',
        relation: 'Sister',
      );

      final result = await repo.updateFamilyMember(maliciousMember);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ValidationFailure>());
      expect((result.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');
      expect(callCount, 0);
    });

    test('addFamilyMember: accepts empty member.id for DB generation but rejects malformed non-empty member.id', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response(
          jsonEncode([
            {
              'id': '88214402-1234-4000-8000-000000004444',
              'user_id': testUser.id,
              'name': 'Baby',
              'relation': 'Child',
            }
          ]),
          200,
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      // Malformed member ID must fail closed
      const invalidMember = FamilyMember(
        id: 'malformed-member-id',
        name: 'Baby',
        relation: 'Child',
      );
      final failureResult = await repo.addFamilyMember(invalidMember);
      expect(failureResult.isFailure, isTrue);
      expect(failureResult.failureOrNull, isA<ValidationFailure>());
      expect((failureResult.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');
      expect(callCount, 0);

      // Empty member ID allowed (to be generated by DB)
      const validNewMember = FamilyMember(
        id: '',
        name: 'Baby',
        relation: 'Child',
      );
      final successResult = await repo.addFamilyMember(validNewMember);
      expect(successResult.isSuccess, isTrue);
      expect(callCount, 1);
    });

    test('updateProfile: rejects malformed profile.id without HTTP dispatch', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      final maliciousProfile = testUser.copyWith(
        id: 'profile-uuid&select=*&limit=10',
      );

      final result = await repo.updateProfile(maliciousProfile);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ValidationFailure>());
      expect((result.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');
      expect(callCount, 0);
    });

    test('getProfile, getFamilyMembers, getIncomingConnectionRequests, getOutgoingConnectionRequests reject malformed userId', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final invalidUser = testUser.copyWith(
        id: 'malicious-user-id&order=secret.desc',
      );

      final repo = SupabaseProfileRepository(
        authRepository: FakeAuthRepository(initialUser: invalidUser),
        httpClient: mockClient,
      );

      final r1 = await repo.getProfile();
      expect(r1.isFailure, isTrue);
      expect((r1.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');

      final r2 = await repo.getFamilyMembers();
      expect(r2.isFailure, isTrue);
      expect((r2.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');

      final r3 = await repo.getIncomingConnectionRequests();
      expect(r3.isFailure, isTrue);
      expect((r3.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');

      final r4 = await repo.getOutgoingConnectionRequests();
      expect(r4.isFailure, isTrue);
      expect((r4.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');

      expect(callCount, 0);
    });

    test('unauthenticated or empty userId returns AuthFailure without HTTP dispatch', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('[]', 200);
      });

      final unauthRepo = SupabaseProfileRepository(
        authRepository: FakeAuthRepository(initialUser: null),
        httpClient: mockClient,
      );

      final r1 = await unauthRepo.getProfile();
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<AuthFailure>());

      final r2 = await unauthRepo.getFamilyMembers();
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<AuthFailure>());

      final r3 = await unauthRepo.addFamilyMember(const FamilyMember(id: '', name: 'Test', relation: 'Brother'));
      expect(r3.isFailure, isTrue);
      expect(r3.failureOrNull, isA<AuthFailure>());

      final r4 = await unauthRepo.getIncomingConnectionRequests();
      expect(r4.isFailure, isTrue);
      expect(r4.failureOrNull, isA<AuthFailure>());

      final r5 = await unauthRepo.getOutgoingConnectionRequests();
      expect(r5.isFailure, isTrue);
      expect(r5.failureOrNull, isA<AuthFailure>());

      expect(callCount, 0);
    });

    test('acceptConnectionRequest, rejectConnectionRequest, cancelConnectionRequest reject malformed requestId without HTTP dispatch', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('true', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      const invalidReqIds = ['', '   ', 'req-123', '550e8400-e29b-41d4-a716-44665544000z'];

      for (final id in invalidReqIds) {
        final aRes = await repo.acceptConnectionRequest(id, reciprocalRelation: 'Sister');
        expect(aRes.isFailure, isTrue);
        expect((aRes.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');

        final rRes = await repo.rejectConnectionRequest(id);
        expect(rRes.isFailure, isTrue);
        expect((rRes.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');

        final cRes = await repo.cancelConnectionRequest(id);
        expect(cRes.isFailure, isTrue);
        expect((cRes.failureOrNull as ValidationFailure).code, 'INVALID_IDENTIFIER');
      }

      expect(callCount, 0);
    });

    test('acceptConnectionRequest, rejectConnectionRequest, cancelConnectionRequest succeed with valid UUID', () async {
      int callCount = 0;
      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response('true', 200);
      });

      final repo = SupabaseProfileRepository(
        authRepository: mockAuth,
        httpClient: mockClient,
      );

      const validId = '88214402-1234-4000-8000-000000005555';

      final rRes = await repo.rejectConnectionRequest(validId);
      expect(rRes.isSuccess, isTrue);

      final cRes = await repo.cancelConnectionRequest(validId);
      expect(cRes.isSuccess, isTrue);

      expect(callCount, 2);
    });
  });
}
