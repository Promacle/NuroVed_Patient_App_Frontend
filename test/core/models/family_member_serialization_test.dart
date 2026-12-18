import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_profile_repository.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'nuroved_supabase_access_token': 'mock-access-token-123',
      'nuroved_supabase_refresh_token': 'mock-refresh-token-123',
    });
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  final dummyBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final sampleFile = AppPlatformFile(
    name: 'avatar.png',
    bytes: dummyBytes,
    size: dummyBytes.length,
  );

  group('SEC-06-F06 — FamilyMember Serialization Safety', () {
    // -------------------------------------------------------------------------
    // Test 1: FamilyMember with no selected image serializes successfully
    // -------------------------------------------------------------------------
    test('1. FamilyMember with no selected image serializes cleanly and encodes to JSON', () {
      const member = FamilyMember(
        id: 'member-001',
        name: 'Sarah Connor',
        relation: 'Mother',
        isMain: false,
        isEmergencyContact: true,
        phone: '+919876543210',
        bloodGroup: 'O+',
        photoUrl: 'https://example.com/photos/sarah.jpg',
        memberUserId: 'user-uuid-8888',
        nurovedId: 'NV-1234-5678',
      );

      final persistenceMap = member.toPersistenceMap();
      expect(persistenceMap.containsKey('imageFile'), isFalse);
      expect(persistenceMap['name'], 'Sarah Connor');
      expect(persistenceMap['relation'], 'Mother');
      expect(persistenceMap['is_main'], isFalse);
      expect(persistenceMap['is_emergency_contact'], isTrue);
      expect(persistenceMap['phone'], '+919876543210');
      expect(persistenceMap['blood_group'], 'O+');
      expect(persistenceMap['photo_url'], 'https://example.com/photos/sarah.jpg');
      expect(persistenceMap['member_user_id'], 'user-uuid-8888');
      expect(persistenceMap['nuroved_id'], 'NV-1234-5678');

      // Must be safely encodable to JSON
      final jsonString = jsonEncode(persistenceMap);
      expect(jsonString, isA<String>());
      expect(jsonString, contains('"Sarah Connor"'));

      // toMap() is also JSON safe
      final toMapString = jsonEncode(member.toMap());
      expect(toMapString, isA<String>());
      expect(member.toMap().containsKey('imageFile'), isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 2: FamilyMember with attached AppPlatformFile produces JSON-safe map
    // -------------------------------------------------------------------------
    test('2. FamilyMember with attached AppPlatformFile produces JSON-safe persistence map without binary leakage', () {
      final memberWithAvatar = FamilyMember(
        id: 'member-002',
        name: 'John Connor',
        relation: 'Son',
        isMain: false,
        isEmergencyContact: false,
        phone: '+919876543211',
        bloodGroup: 'A+',
        imageFile: sampleFile,
      );

      // In-memory model retains the AppPlatformFile
      expect(memberWithAvatar.imageFile, isNotNull);
      expect(memberWithAvatar.imageFile?.name, 'avatar.png');

      // Persistence map must NOT contain imageFile or any binary object
      final persistenceMap = memberWithAvatar.toPersistenceMap();
      expect(persistenceMap.containsKey('imageFile'), isFalse);
      expect(persistenceMap.values.any((v) => v is AppPlatformFile || v is Uint8List), isFalse);

      // jsonEncode must NOT throw "Converting object to an encodable object failed"
      expect(() => jsonEncode(persistenceMap), returnsNormally);
      final jsonResult = jsonEncode(persistenceMap);
      expect(jsonResult, isNot(contains('avatar.png')));
      expect(jsonResult, contains('"John Connor"'));

      // toMap() must also never leak the binary AppPlatformFile
      final generalMap = memberWithAvatar.toMap();
      expect(generalMap.containsKey('imageFile'), isFalse);
      expect(() => jsonEncode(generalMap), returnsNormally);
    });

    // -------------------------------------------------------------------------
    // Test 3: Existing database records deserialize correctly via fromMap
    // -------------------------------------------------------------------------
    test('3. Existing database records deserialize correctly with snake_case fields', () {
      final dbRow = {
        'id': 'db-uuid-3333',
        'user_id': 'owner-uuid-1111',
        'name': 'Grandma Alice',
        'relation': 'Grandparent',
        'is_main': true,
        'is_emergency_contact': false,
        'phone': '+919876543212',
        'blood_group': 'B+',
        'photo_url': 'https://example.com/alice.jpg',
        'member_user_id': 'reg-user-5555',
        'nuroved_id': 'NV-9999-0000',
        'created_at': '2026-11-08T10:00:00Z',
        'updated_at': '2026-11-08T10:00:00Z',
      };

      final member = FamilyMember.fromMap(dbRow);
      expect(member.id, 'db-uuid-3333');
      expect(member.name, 'Grandma Alice');
      expect(member.relation, 'Grandparent');
      expect(member.isMain, isTrue);
      expect(member.isEmergencyContact, isFalse);
      expect(member.phone, '+919876543212');
      expect(member.bloodGroup, 'B+');
      expect(member.photoUrl, 'https://example.com/alice.jpg');
      expect(member.memberUserId, 'reg-user-5555');
      expect(member.nurovedId, 'NV-9999-0000');
      expect(member.imageFile, isNull);
    });

    // -------------------------------------------------------------------------
    // Test 4: In-memory maps deserialize with camelCase and optional imageFile
    // -------------------------------------------------------------------------
    test('4. In-memory map deserializes with camelCase and retains imageFile if present', () {
      final inMemoryMap = {
        'id': 'mem-uuid-4444',
        'name': 'Sister Clara',
        'relation': 'Sister',
        'isMain': false,
        'isEmergencyContact': true,
        'phone': '+919876543213',
        'blood': 'AB+',
        'imageFile': sampleFile,
      };

      final member = FamilyMember.fromMap(inMemoryMap);
      expect(member.id, 'mem-uuid-4444');
      expect(member.name, 'Sister Clara');
      expect(member.relation, 'Sister');
      expect(member.isMain, isFalse);
      expect(member.isEmergencyContact, isTrue);
      expect(member.phone, '+919876543213');
      expect(member.bloodGroup, 'AB+');
      expect(member.imageFile, isNotNull);
      expect(member.imageFile?.name, 'avatar.png');
    });

    // -------------------------------------------------------------------------
    // Test 5: SupabaseProfileRepository addFamilyMember handles imageFile safely
    // -------------------------------------------------------------------------
    test('5. SupabaseProfileRepository.addFamilyMember posts JSON-safe body and retains imageFile in-memory', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://testproject.supabase.co',
        supabaseAnonKey: 'mock-key',
      );

      final authUser = const UserProfile(
        id: '88214402-1234-4000-8000-000000001111',
        name: 'Account Owner',
        email: 'owner@example.com',
        phone: '+919876543200',
        dateOfBirth: '01/01/1980',
        gender: 'Male',
        height: '175',
        weight: '70',
        bloodGroup: 'O+',
        allergies: [],
        chronicConditions: [],
      );

      String? capturedRequestBody;

      final mockClient = MockClient((request) async {
        expect(request.url.path, '/rest/v1/family_members');
        expect(request.method, 'POST');
        capturedRequestBody = request.body;

        // Verify that the body is valid JSON and contains user_id and scalar fields
        final parsedJson = jsonDecode(request.body) as Map<String, dynamic>;
        expect(parsedJson['user_id'], '88214402-1234-4000-8000-000000001111');
        expect(parsedJson['name'], 'Baby Bob');
        expect(parsedJson['relation'], 'Son');
        expect(parsedJson.containsKey('imageFile'), isFalse);

        return http.Response(
          jsonEncode([
            {
              'id': 'gen-uuid-bob',
              'user_id': '88214402-1234-4000-8000-000000001111',
              'name': 'Baby Bob',
              'relation': 'Son',
              'is_main': false,
              'is_emergency_contact': false,
              'phone': null,
              'blood_group': 'O+',
              'photo_url': null,
              'created_at': DateTime.now().toIso8601String(),
              'updated_at': DateTime.now().toIso8601String(),
            }
          ]),
          201,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: FakeAuthRepository(initialUser: authUser),
        httpClient: mockClient,
      );

      final newMember = FamilyMember(
        id: '',
        name: 'Baby Bob',
        relation: 'Son',
        bloodGroup: 'O+',
        imageFile: sampleFile,
      );

      final result = await repo.addFamilyMember(newMember);
      expect(result.isSuccess, isTrue);
      expect(capturedRequestBody, isNotNull);
      expect(capturedRequestBody, isNot(contains('imageFile')));

      final created = result.dataOrNull!;
      expect(created.id, 'gen-uuid-bob');
      expect(created.name, 'Baby Bob');
      // In-memory imageFile must be retained on the domain model for the active session
      expect(created.imageFile, isNotNull);
      expect(created.imageFile?.name, 'avatar.png');
    });

    // -------------------------------------------------------------------------
    // Test 6: SupabaseProfileRepository updateFamilyMember handles imageFile safely
    // -------------------------------------------------------------------------
    test('6. SupabaseProfileRepository.updateFamilyMember patches JSON-safe body and retains imageFile in-memory', () async {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://testproject.supabase.co',
        supabaseAnonKey: 'mock-key',
      );

      final authUser = const UserProfile(
        id: '88214402-1234-4000-8000-000000001111',
        name: 'Account Owner',
        email: 'owner@example.com',
        phone: '+919876543200',
        dateOfBirth: '01/01/1980',
        gender: 'Male',
        height: '175',
        weight: '70',
        bloodGroup: 'O+',
        allergies: [],
        chronicConditions: [],
      );

      String? capturedPatchBody;

      final mockClient = MockClient((request) async {
        expect(request.url.path, '/rest/v1/family_members');
        expect(request.url.query, 'id=eq.88214402-1234-4000-8000-000000002222');
        expect(request.method, 'PATCH');
        capturedPatchBody = request.body;

        final parsedJson = jsonDecode(request.body) as Map<String, dynamic>;
        expect(parsedJson['name'], 'Updated Sarah');
        expect(parsedJson.containsKey('imageFile'), isFalse);

        return http.Response(
          jsonEncode([
            {
              'id': '88214402-1234-4000-8000-000000002222',
              'user_id': '88214402-1234-4000-8000-000000001111',
              'name': 'Updated Sarah',
              'relation': 'Mother',
              'is_main': false,
              'is_emergency_contact': true,
              'phone': '+919876543299',
              'blood_group': 'AB+',
              'photo_url': null,
              'created_at': DateTime.now().toIso8601String(),
              'updated_at': DateTime.now().toIso8601String(),
            }
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final repo = SupabaseProfileRepository(
        authRepository: FakeAuthRepository(initialUser: authUser),
        httpClient: mockClient,
      );

      final updateMember = FamilyMember(
        id: '88214402-1234-4000-8000-000000002222',
        name: 'Updated Sarah',
        relation: 'Mother',
        isEmergencyContact: true,
        phone: '+919876543299',
        bloodGroup: 'AB+',
        imageFile: sampleFile,
      );

      final result = await repo.updateFamilyMember(updateMember);
      expect(result.isSuccess, isTrue);
      expect(capturedPatchBody, isNotNull);
      expect(capturedPatchBody, isNot(contains('imageFile')));

      final updated = result.dataOrNull!;
      expect(updated.id, '88214402-1234-4000-8000-000000002222');
      expect(updated.name, 'Updated Sarah');
      expect(updated.imageFile, isNotNull);
      expect(updated.imageFile?.name, 'avatar.png');
    });

    // -------------------------------------------------------------------------
    // Test 7: ProfileController preserves in-memory avatar across add and update
    // -------------------------------------------------------------------------
    test('7. ProfileController retains in-memory avatar across add and update operations', () async {
      SharedPreferences.setMockInitialValues({});
      final primaryProfile = const UserProfile(
        id: 'user-primary-uuid',
        name: 'Test Patient',
        email: 'patient@example.com',
        phone: '+919876543210',
        dateOfBirth: '01/01/1990',
        gender: 'Male',
        height: '175',
        weight: '70',
        bloodGroup: 'O+',
        allergies: [],
        chronicConditions: [],
      );

      final fakeRepo = FakeProfileRepository(
        initialProfile: primaryProfile,
        initialFamily: [],
      );

      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: primaryProfile,
      );

      final controller = ProfileController.instance;

      // 1. Add member with imageFile
      final newMember = FamilyMember(
        id: 'child-uuid-1',
        name: 'Tommy',
        relation: 'Son',
        imageFile: sampleFile,
      );

      final addResult = await controller.addFamilyMember(newMember);
      expect(addResult.isSuccess, isTrue);

      final addedInList = controller.familyMembersList.firstWhere((m) => m.id == 'child-uuid-1');
      expect(addedInList.imageFile, isNotNull);
      expect(addedInList.imageFile?.name, 'avatar.png');

      // 2. Update member with replacement imageFile
      final replacementBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
      final replacementFile = AppPlatformFile(
        name: 'replacement.jpg',
        bytes: replacementBytes,
        size: replacementBytes.length,
      );

      final updatedMember = addedInList.copyWith(
        name: 'Tommy (Updated)',
        imageFile: replacementFile,
      );

      final updateResult = await controller.updateFamilyMember(updatedMember);
      expect(updateResult.isSuccess, isTrue);

      final updatedInList = controller.familyMembersList.firstWhere((m) => m.id == 'child-uuid-1');
      expect(updatedInList.name, 'Tommy (Updated)');
      expect(updatedInList.imageFile, isNotNull);
      expect(updatedInList.imageFile?.name, 'replacement.jpg');
    });
  });
}
