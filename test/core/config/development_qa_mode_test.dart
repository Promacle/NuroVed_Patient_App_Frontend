import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nuroved_patient/app/app_binding.dart';
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/repositories/auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_visits_repository.dart';
import 'package:nuroved_patient/core/repositories/profile_repository.dart';
import 'package:nuroved_patient/core/repositories/records_repository.dart';
import 'package:nuroved_patient/core/repositories/visits_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:nuroved_patient/core/widgets/backend_status_banner.dart';
import 'package:nuroved_patient/core/widgets/configuration_error_screen.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/visits/controllers/visits_controller.dart';

class MockTestSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> data = {};

  @override
  Future<String?> read({required String key}) async => data[key];

  @override
  Future<void> write({required String key, required String value}) async => data[key] = value;

  @override
  Future<void> delete({required String key}) async => data.remove(key);

  @override
  Future<void> deleteAll() async => data.clear();

  @override
  Future<bool> containsKey({required String key}) async => data.containsKey(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppConfig.resetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC-DEV-01: Development QA Mode & Mock Mode Isolation Tests', () {
    testWidgets(
      '1. Development QA mode launches without Supabase URL or key when ENABLE_DEV_MOCKS=true',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          enableDevMocks: true,
          supabaseUrl: '',
          supabaseAnonKey: '',
          appEnv: 'development',
        );

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                return const MaterialApp(
                  home: Scaffold(body: Text('QA Mode Active')),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsNothing);
        expect(find.text('QA Mode Active'), findsOneWidget);
        expect(AppRouter.authRepository, isA<FakeAuthRepository>());
      },
    );

    testWidgets(
      '2. Explicit mock mode selects and registers all required fake repositories',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          enableDevMocks: true,
          supabaseUrl: '',
          supabaseAnonKey: '',
        );

        late AuthRepository authRepo;
        late ProfileRepository profileRepo;
        late RecordsRepository recordsRepo;
        late VisitsRepository visitsRepo;

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                authRepo = Provider.of<AuthRepository>(context, listen: false);
                profileRepo = Provider.of<ProfileRepository>(context, listen: false);
                recordsRepo = Provider.of<RecordsRepository>(context, listen: false);
                visitsRepo = Provider.of<VisitsRepository>(context, listen: false);
                return const MaterialApp(
                  home: Scaffold(body: Text('Repos Bound')),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(authRepo, isA<FakeAuthRepository>());
        expect(profileRepo, isA<FakeProfileRepository>());
        expect(recordsRepo, isA<FakeRecordsRepository>());
        expect(visitsRepo, isA<FakeVisitsRepository>());
        expect(AppRouter.authRepository, equals(authRepo));
      },
    );

    testWidgets(
      '3. Mock registration takes precedence over configured Supabase credentials in debug mode',
      (WidgetTester tester) async {
        // Provide valid-looking credentials alongside ENABLE_DEV_MOCKS=true
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          enableDevMocks: true,
          supabaseUrl: 'https://accidental-real.supabase.co',
          supabaseAnonKey: 'accidental_real_anon_key_1234567890',
          appEnv: 'development',
        );

        late AuthRepository authRepo;
        late ProfileRepository profileRepo;

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                authRepo = Provider.of<AuthRepository>(context, listen: false);
                profileRepo = Provider.of<ProfileRepository>(context, listen: false);
                return const MaterialApp(home: Scaffold(body: Text('Active')));
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Must still select fake repositories to avoid accidental real Supabase calls
        expect(authRepo, isA<FakeAuthRepository>());
        expect(profileRepo, isA<FakeProfileRepository>());
      },
    );

    test('4. Predictable test fixtures are consistently associated with test-user-uuid-1', () {
      final profile = FakeProfileRepository.defaultTestProfile;
      expect(profile.id, equals('test-user-uuid-1'));
      expect(profile.name, equals('Test Patient'));
      expect(profile.email, equals('test@example.com'));
      expect(profile.bloodGroup, equals('O+'));
      expect(profile.allergies, contains('Penicillin'));
      expect(profile.chronicConditions, contains('Asthma'));
      expect(profile.nurovedId, equals('NV-TEST-USER'));

      final family = FakeProfileRepository.defaultTestFamily;
      expect(family.length, equals(2));
      expect(family[0].name, equals('Sunita Patel'));
      expect(family[0].relation, equals('Spouse'));
      expect(family[0].id, equals('family-member-uuid-1'));
      expect(family[1].name, equals('Aarav Patel'));
      expect(family[1].relation, equals('Child'));
      expect(family[1].id, equals('family-member-uuid-2'));

      final requests = FakeProfileRepository.defaultTestRequests;
      expect(requests.length, equals(1));
      expect(requests[0].senderName, equals('Ramesh Patel'));
      expect(requests[0].senderNurovedId, equals('NV-8821-4402'));
      expect(requests[0].recipientId, equals('test-user-uuid-1'));

      final records = FakeRecordsRepository.defaultTestRecords;
      expect(records.length, equals(3));
      expect(records[0].userId, equals('test-user-uuid-1'));
      expect(records[0].subjectId, equals('test-user-uuid-1'));
      expect(records[1].userId, equals('test-user-uuid-1'));
      expect(records[1].subjectId, equals('test-user-uuid-1'));
      expect(records[2].subjectId, equals('family-member-uuid-1'));
    });

    test('5. FakeAuthRepository preserves SEC-01A: does not touch SecureAuthStorage', () async {
      final testDriver = MockTestSecureStorageDriver();
      final secureStorage = SecureAuthStorage(driver: testDriver);

      final fakeAuth = FakeAuthRepository();

      // Sign in with fake auth
      final result = await fakeAuth.signIn(
        email: 'test@example.com',
        password: 'password123',
      );
      expect(result.isSuccess, isTrue);

      // Verify SecureAuthStorage is completely untouched
      expect(await secureStorage.hasCredentials(), isFalse);
      expect(await secureStorage.getAccessToken(), isNull);
      expect(await secureStorage.getRefreshToken(), isNull);
      expect(testDriver.data, isEmpty);

      // Verify fake auth used isolated SharedPreferences key
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('nuroved_fake_session_token'), isTrue);
      expect(prefs.containsKey(SecureAuthStorage.keyAccessToken), isFalse);
      expect(prefs.containsKey(SecureAuthStorage.keyRefreshToken), isFalse);

      fakeAuth.dispose();
    });

    test('6. Family switching and record subject filtering work seamlessly with test fixtures', () async {
      AppConfig.setTestOverrides(isReleaseMode: false, enableDevMocks: true);

      final fakeAuth = FakeAuthRepository();
      final fakeProfile = FakeProfileRepository(
        authRepository: fakeAuth,
        initialProfile: FakeProfileRepository.defaultTestProfile,
        initialFamily: FakeProfileRepository.defaultTestFamily,
        initialRequests: FakeProfileRepository.defaultTestRequests,
      );
      final fakeRecords = FakeRecordsRepository(
        initialRecords: FakeRecordsRepository.defaultTestRecords,
      );

      ProfileController.resetForTesting(
        repository: fakeProfile,
        initialProfile: FakeProfileRepository.defaultTestProfile,
        initialFamily: FakeProfileRepository.defaultTestFamily,
      );
      final profileCtrl = ProfileController.instance;

      RecordsController.resetForTesting(repository: fakeRecords);
      final recordsCtrl = RecordsController.instance;

      // 1. Initial active subject is Primary Patient (Self)
      expect(profileCtrl.isMainPatientActive, isTrue);
      expect(profileCtrl.activeSubjectId, equals('test-user-uuid-1'));
      expect(profileCtrl.profile.name, equals('Test Patient'));

      await recordsCtrl.loadRecords();
      // Primary user records (test-1 and test-2)
      expect(recordsCtrl.records.length, equals(2));
      expect(recordsCtrl.records.every((r) => r.subjectId == 'test-user-uuid-1'), isTrue);

      // 2. Switch subject to Sunita Patel (Spouse)
      profileCtrl.switchSubject('family-member-uuid-1');
      expect(profileCtrl.isMainPatientActive, isFalse);
      expect(profileCtrl.activeSubjectId, equals('family-member-uuid-1'));
      expect(profileCtrl.activeProfileName, equals('Sunita Patel'));

      await recordsCtrl.loadRecords();
      // Sunita Patel record (test-3)
      expect(recordsCtrl.records.length, equals(1));
      expect(recordsCtrl.records.first.id, equals('rec-test-3'));
      expect(recordsCtrl.records.first.title, contains('Dental'));

      // 3. Switch subject to Aarav Patel (Child - has no records)
      profileCtrl.switchSubject('family-member-uuid-2');
      expect(profileCtrl.activeSubjectId, equals('family-member-uuid-2'));
      await recordsCtrl.loadRecords();
      expect(recordsCtrl.records, isEmpty);

      // 4. Switch back to Self
      profileCtrl.switchSubjectToSelf();
      expect(profileCtrl.isMainPatientActive, isTrue);
      expect(profileCtrl.activeSubjectId, equals('test-user-uuid-1'));
      await recordsCtrl.loadRecords();
      expect(recordsCtrl.records.length, equals(2));

      fakeAuth.dispose();
    });

    test('7. Logout purges in-memory state and subsequent login does not leak previous state', () async {
      AppConfig.setTestOverrides(isReleaseMode: false, enableDevMocks: true);

      final fakeAuth = FakeAuthRepository();
      final authCtrl = AuthController(authRepository: fakeAuth);

      // Log in as Test Patient
      authCtrl.emailController.text = 'test@example.com';
      authCtrl.passwordController.text = 'password123';
      final loginSuccess = await authCtrl.signIn();
      expect(loginSuccess, isTrue);
      expect(authCtrl.isAuthenticated, isTrue);
      expect(authCtrl.currentUser?.name, equals('Test Patient'));

      // Mutate profile and records
      final profileCtrl = ProfileController.instance;
      await profileCtrl.updateProfile(
        profileCtrl.profile.copyWith(name: 'Modified Name'),
      );
      expect(profileCtrl.profile.name, equals('Modified Name'));

      // Logout
      await authCtrl.logout();
      expect(authCtrl.isAuthenticated, isFalse);
      expect(authCtrl.currentUser, isNull);
      expect(profileCtrl.profile.name, equals('Not provided'));
      expect(profileCtrl.familyMembersList, isEmpty);
      expect(profileCtrl.incomingRequests, isEmpty);
      expect(RecordsController.instance.records, isEmpty);
      expect(VisitsController.instance.visits, isEmpty);

      authCtrl.dispose();
      fakeAuth.dispose();
    });

    test('8. Visits repository and controller operate with synthetic visits in QA mode', () async {
      final fakeRecords = FakeRecordsRepository(
        initialRecords: FakeRecordsRepository.defaultTestRecords,
      );
      final fakeVisits = FakeVisitsRepository(recordsRepository: fakeRecords);
      VisitsController.resetForTesting(repository: fakeVisits);
      final visitsCtrl = VisitsController.instance;

      expect(visitsCtrl.visits.isNotEmpty, isTrue);
      expect(visitsCtrl.visits.any((v) => v.doctorName == 'Dr. Priya Mehta'), isTrue);

      // Lookup related records for visit
      final firstVisit = visitsCtrl.visits.first;
      final related = await fakeVisits.getRelatedRecords(firstVisit.id);
      expect(related.isSuccess, isTrue);
    });

    testWidgets(
      '9. Missing configuration without explicit mock flag fails closed in debug mode',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          enableDevMocks: false,
          supabaseUrl: '',
          supabaseAnonKey: '',
        );

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Protected'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Configuration Required'), findsOneWidget);
        expect(find.text('Protected'), findsNothing);
      },
    );

    testWidgets(
      '10. Release mode rejects ENABLE_DEV_MOCKS=true and fails closed',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          enableDevMocks: true,
          supabaseUrl: '',
          supabaseAnonKey: '',
          appEnv: 'production',
        );

        expect(AppConfig.isDevMocksEnabled, isFalse);

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Release Secret'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Service Unavailable'), findsOneWidget);
        expect(find.text('Release Secret'), findsNothing);
      },
    );

    testWidgets(
      '11. BackendStatusBanner is visible in mock mode, clearly distinguishing QA build from production',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          enableDevMocks: true,
          supabaseUrl: '',
          supabaseAnonKey: '',
        );

        expect(AppConfig.isBackendConfigured, isFalse);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: BackendStatusBanner(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BackendStatusBanner), findsOneWidget);
        expect(find.textContaining('Backend Not Configured'), findsOneWidget);
      },
    );
  });
}
