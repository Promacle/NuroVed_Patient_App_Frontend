import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:nuroved_patient/core/services/storage/secure_profile_storage.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> storage = {};
  bool failOnWrite = false;
  bool failOnRead = false;
  bool corruptReadBack = false;
  String? corruptValue;

  @override
  Future<String?> read({required String key}) async {
    if (failOnRead) {
      throw const SecureStorageException('Platform Keystore read failure');
    }
    if (corruptReadBack) {
      return corruptValue ?? 'tampered_corrupted_data';
    }
    return storage[key];
  }

  @override
  Future<void> write({required String key, required String value}) async {
    if (failOnWrite) {
      throw const SecureStorageException('Platform Keystore write failure');
    }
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
  Future<bool> containsKey({required String key}) async {
    return storage.containsKey(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockSecureStorageDriver mockDriver;
  late SecureProfileStorage secureStorage;

  const testUserA = UserProfile(
    id: 'user-uuid-aaa',
    name: 'Alice Sharma',
    email: 'alice@example.com',
    phone: '+919876543210',
    dateOfBirth: '15/08/1990',
    gender: 'Female',
    height: '165 cm',
    weight: '58 kg',
    bloodGroup: 'B+',
    allergies: ['Penicillin', 'Peanuts'],
    chronicConditions: ['Asthma'],
  );

  const testUserB = UserProfile(
    id: 'user-uuid-bbb',
    name: 'Bob Verma',
    email: 'bob@example.com',
    phone: '+919123456789',
    dateOfBirth: '20/11/1985',
    gender: 'Male',
    height: '178 cm',
    weight: '75 kg',
    bloodGroup: 'O+',
    allergies: ['Sulfa drugs'],
    chronicConditions: ['Hypertension'],
  );

  setUp(() {
    mockDriver = MockSecureStorageDriver();
    SharedPreferences.setMockInitialValues({});
    secureStorage = SecureProfileStorage(driver: mockDriver);
    AppConfig.setTestOverrides(isReleaseMode: false, enableDevMocks: false);
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC-01B: SecureProfileStorage Core Capabilities', () {
    test('1. Saves and retrieves encrypted user profile successfully', () async {
      await secureStorage.saveProfile(testUserA.id, testUserA);

      final retrieved = await secureStorage.getProfile(testUserA.id);
      expect(retrieved, isNotNull);
      expect(retrieved!.id, equals(testUserA.id));
      expect(retrieved.name, equals('Alice Sharma'));
      expect(retrieved.bloodGroup, equals('B+'));
      expect(retrieved.allergies, equals(['Penicillin', 'Peanuts']));
      expect(retrieved.chronicConditions, equals(['Asthma']));
    });

    test('2. Enforces deterministic user-scoped storage keys', () async {
      await secureStorage.saveProfile(testUserA.id, testUserA);

      final expectedKey = 'nuroved_profile_${testUserA.id}';
      expect(mockDriver.storage.containsKey(expectedKey), isTrue);

      final storedJson = mockDriver.storage[expectedKey]!;
      final map = jsonDecode(storedJson) as Map<String, dynamic>;
      expect(map['id'], equals(testUserA.id));
      expect(map['blood'], equals('B+'));
    });

    test('3. Rejects empty or whitespace user IDs', () async {
      expect(
        () => secureStorage.saveProfile('', testUserA),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => secureStorage.saveProfile('   ', testUserA),
        throwsA(isA<ArgumentError>()),
      );
      expect(await secureStorage.getProfile(''), isNull);
      expect(await secureStorage.getProfile('   '), isNull);
    });

    test('4. Cross-account isolation: User A cannot read User B profile', () async {
      await secureStorage.saveProfile(testUserA.id, testUserA);
      await secureStorage.saveProfile(testUserB.id, testUserB);

      final userAData = await secureStorage.getProfile(testUserA.id);
      final userBData = await secureStorage.getProfile(testUserB.id);

      expect(userAData!.name, equals('Alice Sharma'));
      expect(userAData.allergies, contains('Penicillin'));
      expect(userAData.allergies, isNot(contains('Sulfa drugs')));

      expect(userBData!.name, equals('Bob Verma'));
      expect(userBData.allergies, contains('Sulfa drugs'));
      expect(userBData.allergies, isNot(contains('Penicillin')));

      // Attempting to read nonexistent user returns null
      final nonexistent = await secureStorage.getProfile('non-existent-user');
      expect(nonexistent, isNull);
    });

    test('5. Read-back verification detects storage tampering and fails closed', () async {
      mockDriver.corruptReadBack = true;
      mockDriver.corruptValue = 'tampered_data';

      await expectLater(
        secureStorage.saveProfile(testUserA.id, testUserA),
        throwsA(isA<SecureStorageException>()),
      );

      // Fails closed by deleting corrupted data
      expect(mockDriver.storage.containsKey('nuroved_profile_${testUserA.id}'), isFalse);
    });

    test('6. Storage driver write failure fails closed without fallback to SharedPreferences', () async {
      mockDriver.failOnWrite = true;
      final prefs = await SharedPreferences.getInstance();

      await expectLater(
        secureStorage.saveProfile(testUserA.id, testUserA),
        throwsA(isA<SecureStorageException>()),
      );

      // Verify no plaintext keys were written to SharedPreferences
      expect(prefs.getKeys().where((k) => k.startsWith('cached_profile_')), isEmpty);
      expect(prefs.containsKey('nuroved_supabase_user_cache'), isFalse);
    });

    test('7. Deletes specific user profile without affecting other users', () async {
      await secureStorage.saveProfile(testUserA.id, testUserA);
      await secureStorage.saveProfile(testUserB.id, testUserB);

      await secureStorage.deleteProfile(testUserA.id);

      expect(await secureStorage.getProfile(testUserA.id), isNull);
      expect(await secureStorage.getProfile(testUserB.id), isNotNull);
    });

    test('8. Idempotently purges all 12 legacy plaintext keys from SharedPreferences', () async {
      final prefs = await SharedPreferences.getInstance();
      for (final key in SecureProfileStorage.legacyPlaintextKeys) {
        if (key.endsWith('allergies') || key.endsWith('chronic')) {
          await prefs.setStringList(key, ['Legacy Item']);
        } else {
          await prefs.setString(key, 'legacy_value');
        }
      }

      // Verify legacy keys exist before cleanup
      for (final key in SecureProfileStorage.legacyPlaintextKeys) {
        expect(prefs.containsKey(key), isTrue);
      }

      await secureStorage.cleanupLegacyCache();

      // Verify all legacy keys were completely deleted
      for (final key in SecureProfileStorage.legacyPlaintextKeys) {
        expect(prefs.containsKey(key), isFalse);
      }
    });
  });

  group('SEC-01B: ProfileController Integration & Security Isolation', () {
    test('9. ProfileController loads and writes using SecureProfileStorage without plaintext keys', () async {
      final prefs = await SharedPreferences.getInstance();
      final fakeRepo = FakeProfileRepository(initialProfile: testUserA);

      ProfileController.resetForTesting(
        repository: fakeRepo,
        secureStorage: secureStorage,
        initialProfile: testUserA,
      );
      final controller = ProfileController.instance;

      await controller.updateProfile(testUserA.copyWith(bloodGroup: 'AB+'));

      // Verify secure storage received update
      final saved = await secureStorage.getProfile(testUserA.id);
      expect(saved, isNotNull);
      expect(saved!.bloodGroup, equals('AB+'));

      // Verify ZERO plaintext clinical keys in SharedPreferences
      final clinicalKeys = prefs.getKeys().where((k) => k.startsWith('cached_profile_'));
      expect(clinicalKeys, isEmpty);
      expect(prefs.containsKey('nuroved_supabase_user_cache'), isFalse);
    });

    test('10. Logout purges secure profile and active subject selection', () async {
      final prefs = await SharedPreferences.getInstance();
      final familyMember = FamilyMember(
        id: 'family-member-1',
        name: 'Sunita Patel',
        relation: 'Mother',
      );
      final fakeRepo = FakeProfileRepository(
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );

      ProfileController.resetForTesting(
        repository: fakeRepo,
        secureStorage: secureStorage,
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );
      final controller = ProfileController.instance;

      await secureStorage.saveProfile(testUserA.id, testUserA);
      controller.switchSubject('family-member-1');
      await Future<void>.delayed(Duration.zero);
      expect(prefs.getString('last_active_subject_id'), equals('family-member-1'));

      await controller.logout();

      // Secure profile removed
      expect(await secureStorage.getProfile(testUserA.id), isNull);
      // Active subject selection removed
      expect(prefs.containsKey('last_active_subject_id'), isFalse);
      // In-memory profile reset to empty
      expect(controller.profile.isEmpty, isTrue);
    });

    test('11. Account switching prevents previous user profile data from bleeding into new user', () async {
      final fakeRepoA = FakeProfileRepository(initialProfile: testUserA);
      ProfileController.resetForTesting(
        repository: fakeRepoA,
        secureStorage: secureStorage,
        initialProfile: testUserA,
      );
      final controllerA = ProfileController.instance;
      await secureStorage.saveProfile(testUserA.id, testUserA);
      expect(controllerA.profile.name, equals('Alice Sharma'));

      // User A logs out
      await controllerA.logout();

      // User B logs in
      final fakeRepoB = FakeProfileRepository(initialProfile: testUserB);
      ProfileController.resetForTesting(
        repository: fakeRepoB,
        secureStorage: secureStorage,
        initialProfile: testUserB,
      );
      final controllerB = ProfileController.instance;
      await secureStorage.saveProfile(testUserB.id, testUserB);

      expect(controllerB.profile.id, equals(testUserB.id));
      expect(controllerB.profile.name, equals('Bob Verma'));
      expect(controllerB.profile.allergies, equals(['Sulfa drugs']));
      expect(controllerB.profile.allergies, isNot(contains('Penicillin')));
    });

    test('12. Family member switching validates subject against known family members', () async {
      final prefs = await SharedPreferences.getInstance();
      final familyMember = FamilyMember(
        id: 'family-member-1',
        name: 'Sunita Patel',
        relation: 'Mother',
      );

      final fakeRepo = FakeProfileRepository(
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );

      ProfileController.resetForTesting(
        repository: fakeRepo,
        secureStorage: secureStorage,
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );
      final controller = ProfileController.instance;

      // Switch to valid family member
      controller.switchSubject('family-member-1');
      await Future<void>.delayed(Duration.zero);
      expect(controller.activeSubjectId, equals('family-member-1'));
      expect(prefs.getString('last_active_subject_id'), equals('family-member-1'));

      // Attempting to switch to unauthenticated random ID is not allowed as active family member
      controller.switchSubject('invalid-random-id');
      // Persist active subject rejects invalid ID
      await controller.loadProfile(testUserA.id);
      // If last_active_subject_id in prefs was tampered with, it resets to profile.id
      await prefs.setString('last_active_subject_id', 'malicious-unverified-id');
      await controller.loadProfile(testUserA.id);
      expect(controller.activeSubjectId, equals(testUserA.id));
    });

    test('13. Development QA mode (ENABLE_DEV_MOCKS=true) retains synthetic profiles in memory without touching SecureProfileStorage', () async {
      AppConfig.setTestOverrides(enableDevMocks: true, isReleaseMode: false);

      final fakeRepo = FakeProfileRepository(
        initialProfile: FakeProfileRepository.defaultTestProfile,
        initialFamily: FakeProfileRepository.defaultTestFamily,
      );

      ProfileController.resetForTesting(
        repository: fakeRepo,
        secureStorage: secureStorage,
        initialProfile: FakeProfileRepository.defaultTestProfile,
        initialFamily: FakeProfileRepository.defaultTestFamily,
      );
      final controller = ProfileController.instance;

      expect(controller.profile.name, equals('Test Patient'));

      // Modifying profile in QA mode updates in-memory state
      await controller.updateProfile(controller.profile.copyWith(name: 'Updated QA Patient'));
      expect(controller.profile.name, equals('Updated QA Patient'));

      // Secure storage MUST NOT contain the synthetic test patient profile
      expect(
        await secureStorage.getProfile(FakeProfileRepository.defaultTestProfile.id),
        isNull,
      );
      expect(mockDriver.storage.isEmpty, isTrue);
    });
  });
}
