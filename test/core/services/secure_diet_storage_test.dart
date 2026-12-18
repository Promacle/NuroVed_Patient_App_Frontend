import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:nuroved_patient/core/services/storage/secure_diet_storage.dart';
import 'package:nuroved_patient/core/services/storage/secure_profile_storage.dart';
import 'package:nuroved_patient/features/diet/controllers/diet_controller.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> storage = {};
  bool failOnWrite = false;
  bool failOnRead = false;
  bool corruptReadBack = false;
  String? corruptValue;

  Completer<void>? readGate;
  String? gatedReadKey;
  Completer<void>? writeGate;
  String? gatedWriteKey;

  @override
  Future<String?> read({required String key}) async {
    if (readGate != null && (gatedReadKey == null || key == gatedReadKey)) {
      await readGate!.future;
    }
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
    if (writeGate != null && (gatedWriteKey == null || key == gatedWriteKey)) {
      await writeGate!.future;
    }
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
  late SecureDietStorage secureDietStorage;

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
    allergies: ['Penicillin'],
    chronicConditions: ['Diabetes Type 2'],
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

  final sampleDietPlanA = {
    'planName': 'Alice Glycemic Management Plan',
    'estimatedDailyCaloricTarget': 1850,
    'weeklyPlan': [
      {
        'dayName': 'Day 1 Monday',
        'meals': [
          {
            'header': 'Breakfast',
            'title': 'Oats with Almonds',
            'ingredients': ['Oats', 'Almond Milk'],
          },
        ],
      },
    ],
  };

  final sampleDietPlanB = {
    'planName': 'Bob DASH Heart-Healthy Plan',
    'estimatedDailyCaloricTarget': 2100,
    'weeklyPlan': [
      {
        'dayName': 'Day 1 Monday',
        'meals': [
          {
            'header': 'Breakfast',
            'title': 'Egg white omelet with spinach',
            'ingredients': ['Egg Whites', 'Spinach', 'Olive Oil'],
          },
        ],
      },
    ],
  };

  setUp(() {
    mockDriver = MockSecureStorageDriver();
    SharedPreferences.setMockInitialValues({});
    secureDietStorage = SecureDietStorage(driver: mockDriver);
    AppConfig.setTestOverrides(isReleaseMode: false, enableDevMocks: false);

    final fakeRepo = FakeProfileRepository(initialProfile: testUserA);
    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: testUserA,
    );
    DietController.resetForTesting(
      secureStorage: secureDietStorage,
      profileController: ProfileController.instance,
    );
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC-DIET-01: SecureDietStorage Core Security Tests', () {
    test('1. Saves and retrieves encrypted diet plan via ISecureStorageDriver, zero plaintext in SharedPreferences', () async {
      await secureDietStorage.savePlan('user-uuid-aaa', 'self', sampleDietPlanA);

      final expectedKey = 'nuroved_diet_user-uuid-aaa_self';
      expect(mockDriver.storage.containsKey(expectedKey), isTrue);

      final raw = mockDriver.storage[expectedKey];
      expect(raw, contains('Alice Glycemic Management Plan'));
      expect(raw, contains('1850'));

      // Retrieve plan
      final retrieved = await secureDietStorage.getPlan('user-uuid-aaa', 'self');
      expect(retrieved, isNotNull);
      expect(retrieved!['planName'], equals('Alice Glycemic Management Plan'));
      expect(retrieved['estimatedDailyCaloricTarget'], equals(1850));

      // Verify no plaintext key in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('nuroved_saved_diet_plan_default'), isFalse);
      expect(prefs.containsKey('nuroved_saved_diet_plan_self'), isFalse);
    });

    test('2. Read-back verification failure removes corrupted key and throws SecureStorageException', () async {
      mockDriver.corruptReadBack = true;
      mockDriver.corruptValue = '{"tampered": true}';

      await expectLater(
        secureDietStorage.savePlan('user-uuid-aaa', 'self', sampleDietPlanA),
        throwsA(isA<SecureStorageException>()),
      );

      final expectedKey = 'nuroved_diet_user-uuid-aaa_self';
      expect(mockDriver.storage.containsKey(expectedKey), isFalse);
    });

    test('3. Cross-Account Isolation: User B cannot access User A diet plan even under matching subject ID', () async {
      await secureDietStorage.savePlan(testUserA.id, 'patient-1', sampleDietPlanA);
      await secureDietStorage.savePlan(testUserB.id, 'patient-1', sampleDietPlanB);

      // User A reads patient-1
      final planA = await secureDietStorage.getPlan(testUserA.id, 'patient-1');
      expect(planA!['planName'], equals('Alice Glycemic Management Plan'));

      // User B reads patient-1
      final planB = await secureDietStorage.getPlan(testUserB.id, 'patient-1');
      expect(planB!['planName'], equals('Bob DASH Heart-Healthy Plan'));

      // Keys are strictly isolated
      expect(mockDriver.storage.containsKey('nuroved_diet_${testUserA.id}_patient-1'), isTrue);
      expect(mockDriver.storage.containsKey('nuroved_diet_${testUserB.id}_patient-1'), isTrue);
    });

    test('4. Cross-Subject Isolation: Different subjects within same user account are isolated', () async {
      await secureDietStorage.savePlan('user-uuid-aaa', 'subject-1', sampleDietPlanA);

      final plan1 = await secureDietStorage.getPlan('user-uuid-aaa', 'subject-1');
      expect(plan1, isNotNull);

      final plan2 = await secureDietStorage.getPlan('user-uuid-aaa', 'subject-2');
      expect(plan2, isNull);
    });

    test('5. Per-User Index Tracking and deleteAllPlansForUser purges all subjects and index key', () async {
      await secureDietStorage.savePlan('user-uuid-aaa', 'self', sampleDietPlanA);
      await secureDietStorage.savePlan('user-uuid-aaa', 'member-1', sampleDietPlanB);

      final index = await secureDietStorage.getIndex('user-uuid-aaa');
      expect(index, containsAll(['self', 'member-1']));

      final indexKey = 'nuroved_diet_index_user-uuid-aaa';
      expect(mockDriver.storage.containsKey(indexKey), isTrue);

      // Purge all plans for User A
      await secureDietStorage.deleteAllPlansForUser('user-uuid-aaa');

      expect(await secureDietStorage.getPlan('user-uuid-aaa', 'self'), isNull);
      expect(await secureDietStorage.getPlan('user-uuid-aaa', 'member-1'), isNull);
      expect(mockDriver.storage.containsKey(indexKey), isFalse);
      expect(await secureDietStorage.getIndex('user-uuid-aaa'), isEmpty);
    });

    test('6. Legacy Migration: Migrates nuroved_saved_diet_plan_<selfId> into secure storage and deletes plaintext key', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'nuroved_saved_diet_plan_user-uuid-aaa',
        jsonEncode(sampleDietPlanA),
      );

      final count = await secureDietStorage.migrateLegacyPlans(
        currentUserId: 'user-uuid-aaa',
        validSubjectIds: [],
        preferences: prefs,
      );

      expect(count, equals(1));
      expect(prefs.containsKey('nuroved_saved_diet_plan_user-uuid-aaa'), isFalse);

      final migrated = await secureDietStorage.getPlan('user-uuid-aaa', 'user-uuid-aaa');
      expect(migrated, isNotNull);
      expect(migrated!['planName'], equals('Alice Glycemic Management Plan'));
    });

    test('7. Legacy Migration: Migrates nuroved_saved_diet_plan_<familyId> when trustedHistoricalUserId confirms session', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'nuroved_saved_diet_plan_family-member-1',
        jsonEncode(sampleDietPlanB),
      );

      final count = await secureDietStorage.migrateLegacyPlans(
        currentUserId: 'user-uuid-aaa',
        validSubjectIds: ['family-member-1'],
        trustedHistoricalUserId: 'user-uuid-aaa',
        preferences: prefs,
      );

      expect(count, equals(1));
      expect(prefs.containsKey('nuroved_saved_diet_plan_family-member-1'), isFalse);

      final migrated = await secureDietStorage.getPlan('user-uuid-aaa', 'family-member-1');
      expect(migrated, isNotNull);
      expect(migrated!['planName'], equals('Bob DASH Heart-Healthy Plan'));
    });

    test('8. Legacy Migration: Migrates nuroved_saved_diet_plan_default ONLY when trustedHistoricalUserId matches authenticated user', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'nuroved_saved_diet_plan_default',
        jsonEncode(sampleDietPlanA),
      );

      final count = await secureDietStorage.migrateLegacyPlans(
        currentUserId: 'user-uuid-aaa',
        validSubjectIds: [],
        trustedHistoricalUserId: 'user-uuid-aaa',
        preferences: prefs,
      );

      expect(count, equals(1));
      expect(prefs.containsKey('nuroved_saved_diet_plan_default'), isFalse);

      final migrated = await secureDietStorage.getPlan('user-uuid-aaa', 'user-uuid-aaa');
      expect(migrated, isNotNull);
      expect(migrated!['planName'], equals('Alice Glycemic Management Plan'));
    });

    test('8b [F01 Regression]. Legacy Migration: Shared-device default key is NOT adopted by User B and remains untouched', () async {
      final prefs = await SharedPreferences.getInstance();
      // User A left a default plan
      await prefs.setString(
        'nuroved_saved_diet_plan_default',
        jsonEncode(sampleDietPlanA),
      );

      // User B logs in without historical ownership proof
      final count = await secureDietStorage.migrateLegacyPlans(
        currentUserId: testUserB.id,
        validSubjectIds: [],
        trustedHistoricalUserId: null,
        preferences: prefs,
      );

      expect(count, equals(0));
      // User B MUST NOT adopt User A's plan
      expect(await secureDietStorage.getPlan(testUserB.id, testUserB.id), isNull);
      // Key must follow safe handling policy: preserved in SharedPreferences untouched
      expect(prefs.containsKey('nuroved_saved_diet_plan_default'), isTrue);
    });

    test('8c [F01 Production Regression]. ProfileController.loadProfile() does NOT adopt User A legacy default plan when User B logs in', () async {
      final prefs = await SharedPreferences.getInstance();
      // 1. Seed SharedPreferences with a legacy default plan belonging to synthetic User A
      await prefs.setString(
        'nuroved_saved_diet_plan_default',
        jsonEncode(sampleDietPlanA),
      );

      // 2. Setup ProfileController and DietController for User B with real secure profile storage
      final fakeRepoB = FakeProfileRepository(initialProfile: testUserB);
      final secureProfileStorage = SecureProfileStorage(driver: mockDriver);
      // Simulate that User B has an authenticated session in secure storage
      await secureProfileStorage.saveAuthenticatedUserId(testUserB.id);

      ProfileController.resetForTesting(
        repository: fakeRepoB,
        secureStorage: secureProfileStorage,
        initialProfile: testUserB,
      );
      final profileController = ProfileController.instance;

      DietController.resetForTesting(
        secureStorage: secureDietStorage,
        profileController: profileController,
      );
      final dietController = DietController.instance;

      // 3. Execute the actual production profile-loading / migration path
      await profileController.loadProfile(testUserB.id);

      // 4. Verify User B does not adopt User A's plan in memory
      expect(dietController.savedDietPlan, isNull);
      expect(dietController.hasSavedPlan, isFalse);

      // 5. Verify the ambiguous legacy entry in SharedPreferences remains untouched
      expect(prefs.containsKey('nuroved_saved_diet_plan_default'), isTrue);
      final preservedRaw = prefs.getString('nuroved_saved_diet_plan_default');
      expect(preservedRaw, isNotNull);
      expect(jsonDecode(preservedRaw!)['planName'], equals('Alice Glycemic Management Plan'));

      // 6. Verify no User B secure diet plan was created from that entry
      expect(await secureDietStorage.getPlan(testUserB.id, testUserB.id), isNull);
      expect(await secureDietStorage.getPlan(testUserB.id, 'default'), isNull);
      final indexB = await secureDietStorage.getIndex(testUserB.id);
      expect(indexB, isEmpty);
    });

    test('9. Legacy Migration: Ambiguous ownership keys are preserved in SharedPreferences without adoption', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'nuroved_saved_diet_plan_unknown-user-xyz',
        jsonEncode(sampleDietPlanB),
      );

      final count = await secureDietStorage.migrateLegacyPlans(
        currentUserId: 'user-uuid-aaa',
        validSubjectIds: ['known-member-1'],
        preferences: prefs,
      );

      expect(count, equals(0));
      // Ambiguous key MUST remain untouched in SharedPreferences
      expect(prefs.containsKey('nuroved_saved_diet_plan_unknown-user-xyz'), isTrue);
      // Not adopted by user-uuid-aaa
      expect(await secureDietStorage.getPlan('user-uuid-aaa', 'unknown-user-xyz'), isNull);
    });

    test('10. QA Mock Mode: ENABLE_DEV_MOCKS=true bypasses secure storage and legacy migration', () async {
      AppConfig.setTestOverrides(enableDevMocks: true, isReleaseMode: false);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'nuroved_saved_diet_plan_default',
        jsonEncode(sampleDietPlanA),
      );

      final count = await secureDietStorage.migrateLegacyPlans(
        currentUserId: 'user-uuid-aaa',
        validSubjectIds: [],
        preferences: prefs,
      );
      expect(count, equals(0));

      final dietController = DietController.instance;
      final savedAsync = await dietController.saveDietPlanAsync(sampleDietPlanA);
      expect(savedAsync, isTrue);
      expect(dietController.hasSavedPlan, isTrue);

      // Secure storage MUST NOT contain any keys
      expect(mockDriver.storage.isEmpty, isTrue);
    });

    test('11. Cold Start Rehydration: DietController restores plan from SecureDietStorage', () async {
      await secureDietStorage.savePlan(
        testUserA.id,
        testUserA.id,
        sampleDietPlanA,
      );

      // Reset DietController with no in-memory plan
      DietController.resetForTesting(
        secureStorage: secureDietStorage,
        profileController: ProfileController.instance,
      );
      final controller = DietController.instance;
      expect(controller.savedDietPlan, isNull);

      await controller.loadPersistedPlan();
      expect(controller.hasSavedPlan, isTrue);
      expect(controller.savedDietPlan!['planName'], equals('Alice Glycemic Management Plan'));
    });

    test('12. Family member deletion purges member diet plan from secure storage and index', () async {
      const familyMember = FamilyMember(
        id: 'member-999',
        name: 'Sunita Sharma',
        relation: 'Mother',
      );

      final fakeRepo = FakeProfileRepository(
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );
      final profileController = ProfileController.instance;

      DietController.resetForTesting(
        secureStorage: secureDietStorage,
        profileController: profileController,
      );
      final dietController = DietController.instance;

      // Save plan for family member
      await dietController.saveDietPlanAsync(sampleDietPlanB, subjectId: 'member-999');
      expect(await secureDietStorage.getPlan(testUserA.id, 'member-999'), isNotNull);
      expect(await secureDietStorage.getIndex(testUserA.id), contains('member-999'));

      // Remove family member through ProfileController
      final result = await profileController.removeFamilyMember('member-999');
      expect(result.isSuccess, isTrue);

      // Verify member plan is deleted from secure storage and index
      expect(await secureDietStorage.getPlan(testUserA.id, 'member-999'), isNull);
      expect(await secureDietStorage.getIndex(testUserA.id), isNot(contains('member-999')));
    });

    test('13. Fail-Closed Write Error: Storage failure causes saveDietPlanAsync to return false', () async {
      mockDriver.failOnWrite = true;

      final dietController = DietController.instance;
      final result = await dietController.saveDietPlanAsync(sampleDietPlanA);

      expect(result, isFalse);
    });

    test('14. Full Logout Purge: ProfileController.logout() purges all diet plans across user and family', () async {
      const familyMember = FamilyMember(
        id: 'member-101',
        name: 'Rahul Sharma',
        relation: 'Brother',
      );

      final fakeRepo = FakeProfileRepository(
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: testUserA,
        initialFamily: [familyMember],
      );
      final profileController = ProfileController.instance;

      DietController.resetForTesting(
        secureStorage: secureDietStorage,
        profileController: profileController,
      );
      final dietController = DietController.instance;

      // Save plan for self and member
      await dietController.saveDietPlanAsync(sampleDietPlanA, subjectId: testUserA.id);
      await dietController.saveDietPlanAsync(sampleDietPlanB, subjectId: 'member-101');

      expect(await secureDietStorage.getPlan(testUserA.id, testUserA.id), isNotNull);
      expect(await secureDietStorage.getPlan(testUserA.id, 'member-101'), isNotNull);

      // Logout
      await profileController.logout();

      // Verify in-memory and persistent diet state is completely purged
      expect(dietController.hasSavedPlan, isFalse);
      expect(await secureDietStorage.getPlan(testUserA.id, testUserA.id), isNull);
      expect(await secureDietStorage.getPlan(testUserA.id, 'member-101'), isNull);
      expect(await secureDietStorage.getIndex(testUserA.id), isEmpty);
    });

    test('15 [F02 Regression]. Stale asynchronous read does not restore plan after logout or account switch', () async {
      await secureDietStorage.savePlan(testUserA.id, testUserA.id, sampleDietPlanA);

      final dietController = DietController.instance;
      // Gate only the plan read, NOT the index read!
      mockDriver.gatedReadKey = 'nuroved_diet_${testUserA.id}_${testUserA.id}';
      mockDriver.readGate = Completer<void>();

      // User A initiates read
      final loadFuture = dietController.loadPersistedPlan();

      // User A logs out while read is suspended
      await ProfileController.instance.logout();
      expect(dietController.savedDietPlan, isNull);

      // Read completes
      mockDriver.readGate!.complete();
      await loadFuture;

      // Stale read MUST NOT populate in-memory plan after logout
      expect(dietController.savedDietPlan, isNull);
      expect(dietController.hasSavedPlan, isFalse);
    });

    test('16 [F02 Regression]. Stale read during rapid subject switching does not overwrite newer subject plan', () async {
      await secureDietStorage.savePlan(testUserA.id, 'subject-1', sampleDietPlanA);
      await secureDietStorage.savePlan(testUserA.id, 'subject-2', sampleDietPlanB);

      final dietController = DietController.instance;

      // Gate read specifically for subject-1
      mockDriver.gatedReadKey = 'nuroved_diet_${testUserA.id}_subject-1';
      mockDriver.readGate = Completer<void>();

      // Load starts for subject-1 and is suspended
      final loadSubj1 = dietController.setSubject('subject-1');

      // User immediately switches to subject-2 while subject-1 read is in flight
      // (gatedReadKey remains subject-1, so subject-2 read proceeds unblocked)
      final loadSubj2 = dietController.setSubject('subject-2');
      await loadSubj2;

      // Now complete the stale subject-1 read
      mockDriver.readGate!.complete();
      await loadSubj1;

      // Stale subject-1 read MUST NOT overwrite subject-2's plan
      expect(dietController.currentSubjectId, equals('subject-2'));
      expect(dietController.savedDietPlan!['planName'], equals('Bob DASH Heart-Healthy Plan'));
    });

    test('16b [F02 Regression]. In-flight read does not overwrite fresh in-memory plan saved synchronously via saveDietPlan()', () async {
      await secureDietStorage.savePlan(testUserA.id, testUserA.id, sampleDietPlanA);

      final dietController = DietController.instance;

      // Gate read specifically for testUserA
      mockDriver.gatedReadKey = 'nuroved_diet_${testUserA.id}_${testUserA.id}';
      mockDriver.readGate = Completer<void>();

      // Start asynchronous load from disk (suspended at readGate)
      final loadFuture = dietController.loadPersistedPlan();

      // Before the read completes, user saves a fresh plan synchronously
      dietController.saveDietPlan(sampleDietPlanB);
      expect(dietController.savedDietPlan!['planName'], equals('Bob DASH Heart-Healthy Plan'));

      // Delayed read completes
      mockDriver.readGate!.complete();
      await loadFuture;

      // In-flight read MUST NOT overwrite the newer in-memory plan
      expect(dietController.savedDietPlan, isNotNull);
      expect(dietController.savedDietPlan!['planName'], equals('Bob DASH Heart-Healthy Plan'));
    });

    test('16c [F02 Regression]. In-flight read does not overwrite fresh in-memory plan saved asynchronously via saveDietPlanAsync()', () async {
      await secureDietStorage.savePlan(testUserA.id, testUserA.id, sampleDietPlanA);

      final dietController = DietController.instance;

      // Gate read specifically for testUserA
      mockDriver.gatedReadKey = 'nuroved_diet_${testUserA.id}_${testUserA.id}';
      mockDriver.readGate = Completer<void>();

      // Start asynchronous load from disk (suspended at readGate)
      final loadFuture = dietController.loadPersistedPlan();

      // Before the read completes, user saves a fresh plan asynchronously
      final saveFuture = dietController.saveDietPlanAsync(sampleDietPlanB);
      expect(dietController.savedDietPlan!['planName'], equals('Bob DASH Heart-Healthy Plan'));

      // Delayed read completes
      mockDriver.readGate!.complete();
      await loadFuture;
      await saveFuture;

      // In-flight read MUST NOT overwrite the newer in-memory plan
      expect(dietController.savedDietPlan, isNotNull);
      expect(dietController.savedDietPlan!['planName'], equals('Bob DASH Heart-Healthy Plan'));
    });

    test('17 [F03 Regression]. Concurrent index updates across multiple subjects are strictly serialized without data loss', () async {
      // Execute 5 concurrent saves across distinct subjects
      final futures = <Future<void>>[];
      for (int i = 1; i <= 5; i++) {
        futures.add(
          secureDietStorage.savePlan(
            testUserA.id,
            'member-$i',
            {'planName': 'Plan $i'},
          ),
        );
      }

      await Future.wait(futures);

      final index = await secureDietStorage.getIndex(testUserA.id);
      expect(index.length, equals(5));
      for (int i = 1; i <= 5; i++) {
        expect(index, contains('member-$i'));
        final plan = await secureDietStorage.getPlan(testUserA.id, 'member-$i');
        expect(plan!['planName'], equals('Plan $i'));
      }
    });

    test('18 [F03 Regression]. Concurrent save and delete operations maintain index integrity without deadlock', () async {
      await secureDietStorage.savePlan(testUserA.id, 'member-1', sampleDietPlanA);

      // Concurrently delete member-1 and save member-2
      await Future.wait([
        secureDietStorage.deletePlan(testUserA.id, 'member-1'),
        secureDietStorage.savePlan(testUserA.id, 'member-2', sampleDietPlanB),
      ]);

      final index = await secureDietStorage.getIndex(testUserA.id);
      expect(index, isNot(contains('member-1')));
      expect(index, contains('member-2'));
      expect(await secureDietStorage.getPlan(testUserA.id, 'member-1'), isNull);
      expect(await secureDietStorage.getPlan(testUserA.id, 'member-2'), isNotNull);
    });

    test('19 [F04 Regression]. Pending background write does not recreate data after clearAllForUser()', () async {
      final dietController = DietController.instance;
      mockDriver.writeGate = Completer<void>();

      // Start asynchronous write
      final saveFuture = dietController.saveDietPlanAsync(sampleDietPlanA);

      // Write is in flight; release write gate while clearAllForUser is called
      Timer(const Duration(milliseconds: 10), () {
        mockDriver.writeGate?.complete();
      });

      await dietController.clearAllForUser(testUserA.id);
      await saveFuture;

      // No plan or index must remain on disk
      expect(dietController.hasSavedPlan, isFalse);
      expect(await secureDietStorage.getPlan(testUserA.id, testUserA.id), isNull);
      expect(await secureDietStorage.getIndex(testUserA.id), isEmpty);
    });
  });
}
