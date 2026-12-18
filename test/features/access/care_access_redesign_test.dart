import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/localization/locale_controller.dart';
import 'package:nuroved_patient/core/models/care_access_grant.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/features/access/screens/access_screen.dart';
import 'package:nuroved_patient/features/access/screens/hospital_details_screen.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late SharedPreferences testPrefs;
  late UserProfile testProfile;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    testPrefs = await SharedPreferences.getInstance();
    await LocaleController.instance.init(preferences: testPrefs);
    await LocaleController.instance.setLanguageCode('en', preferences: testPrefs);

    testProfile = const UserProfile(
      id: 'patient-test-uuid',
      name: 'Alice Patient',
      email: 'alice@example.com',
      phone: '+919876543210',
      dateOfBirth: '20/06/1990',
      gender: 'female',
      height: '165',
      weight: '60',
      bloodGroup: 'A+',
      allergies: [],
      chronicConditions: [],
    );

    fakeRepo = FakeProfileRepository(initialProfile: testProfile);
    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: testProfile,
    );
  });

  Widget buildTestApp({Widget child = const AccessScreen()}) {
    return ListenableBuilder(
      listenable: LocaleController.instance,
      builder: (context, _) {
        return MaterialApp(
          locale: LocaleController.instance.locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: child,
        );
      },
    );
  }

  group('Task 1: Care Access Page & Manage Access Redesign Tests', () {
    testWidgets('1. Empty state: displays 100% private reassurance when no grants exist', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Care Access'), findsOneWidget);
      expect(find.text('Your Records Are 100% Private'), findsOneWidget);
      expect(
        find.text('Nobody currently has access to your medical records or health timeline. Only you can view or grant access to your clinical documents.'),
        findsOneWidget,
      );
      expect(find.text('No active sharing sessions'), findsOneWidget);
      // Ensure no fake active cards are present
      expect(find.text('Apollo Hospitals'), findsNothing);
    });

    testWidgets('2. One active grant: renders structured card with metadata, badges & patient attribution', (tester) async {
      final activeGrant = CareAccessGrant(
        id: 'grant-apollo-1',
        patientId: testProfile.id,
        granteeEmail: 'apollo@clinic.com',
        granteeName: 'Apollo Hospitals',
        accessType: 'view_only',
        scopes: const ['medical_records', 'health_timeline'],
        purpose: 'Routine checkup review',
        status: 'active',
        createdAt: DateTime.now().subtract(const Duration(days: 2)),
        expiresAt: DateTime.now().add(const Duration(days: 28)),
      );

      fakeRepo = FakeProfileRepository(
        initialProfile: testProfile,
        initialCaregiver: activeGrant,
      );
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: testProfile,
        initialCaregiver: activeGrant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Card header
      expect(find.text('Apollo Hospitals'), findsOneWidget);
      expect(find.text('Healthcare Provider'), findsOneWidget);
      expect(find.text('Shared for Alice Patient'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);

      // Permission Chips
      expect(find.text('Medical Records'), findsOneWidget);
      expect(find.text('Health Timeline'), findsOneWidget);
      expect(find.text('Medications & Routine'), findsOneWidget);
      expect(find.text('Basic Profile'), findsOneWidget);

      // View Only
      expect(find.text('View Only'), findsWidgets);

      // Actions
      expect(find.text('View Details'), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      expect(find.byIcon(Icons.cancel_outlined), findsOneWidget);

      // Reassuring empty state should NOT be visible
      expect(find.text('Your Records Are 100% Private'), findsNothing);
    });

    testWidgets('3. Multiple grants: renders caregiver and session grants simultaneously', (tester) async {
      final initialGrant = CareAccessGrant(
        id: 'grant-apollo-1',
        patientId: testProfile.id,
        granteeEmail: 'apollo@clinic.com',
        granteeName: 'Apollo Hospitals',
        accessType: 'view_and_edit',
        scopes: const ['medical_records'],
        purpose: 'Consultation',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: initialGrant,
        ),
        initialProfile: testProfile,
        initialCaregiver: initialGrant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Apollo Hospitals'), findsOneWidget);

      // Grant another access via stepped accordion
      final selectHospitalTile = find.text('Select Hospital');
      await tester.ensureVisible(selectHospitalTile);
      await tester.tap(selectHospitalTile);
      await tester.pumpAndSettle();

      final zydusOption = find.text('Zydus Hospital');
      expect(zydusOption, findsOneWidget);
      await tester.tap(zydusOption);
      await tester.pumpAndSettle();

      // Tap CTA to grant
      final reviewButton = find.text('Review & Grant Access');
      await tester.ensureVisible(reviewButton);
      await tester.tap(reviewButton);
      await tester.pumpAndSettle();

      // Both grants should now be displayed
      expect(find.text('Zydus Hospital'), findsOneWidget);
      expect(find.text('Access Granted Successfully!'), findsOneWidget);
    });

    testWidgets('4. View Details: navigates to HospitalDetailsScreen with full scope breakdown', (tester) async {
      final activeGrant = CareAccessGrant(
        id: 'grant-apollo-details',
        patientId: testProfile.id,
        granteeEmail: 'apollo@clinic.com',
        granteeName: 'Apollo Hospitals',
        accessType: 'view_only',
        scopes: const ['medical_records'],
        purpose: 'Consultation',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 14)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: activeGrant,
        ),
        initialProfile: testProfile,
        initialCaregiver: activeGrant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      final detailsBtn = find.text('View Details');
      await tester.ensureVisible(detailsBtn);
      await tester.tap(detailsBtn);
      await tester.pumpAndSettle();

      // Verified inside HospitalDetailsScreen
      expect(find.byType(HospitalDetailsScreen), findsOneWidget);
      expect(find.text('Hospital Information'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Allowed'), findsWidgets);
      expect(find.text('Restricted'), findsWidgets);
      expect(find.text('Activity Log'), findsOneWidget);
    });

    testWidgets('5. Edit permissions: updates scopes via bottom sheet and persists to controller', (tester) async {
      final initialGrant = CareAccessGrant(
        id: 'grant-edit-test',
        patientId: testProfile.id,
        granteeEmail: 'doc@care.org',
        granteeName: 'Dr. Rahul Sharma',
        accessType: 'view_only',
        scopes: const ['medical_records'],
        purpose: 'Care review',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: initialGrant,
        ),
        initialProfile: testProfile,
        initialCaregiver: initialGrant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(ProfileController.instance.caregiverGrant!.hasScope('health_timeline'), isFalse);

      // Tap Edit button
      final editBtn = find.byIcon(Icons.edit_outlined);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      // Verify bottom sheet appears
      expect(find.text('Edit Permissions'), findsOneWidget);

      // Check Health Timeline
      final timelineTile = find.widgetWithText(CheckboxListTile, 'Health Timeline');
      expect(timelineTile, findsOneWidget);
      await tester.tap(timelineTile);
      await tester.pumpAndSettle();

      // Tap Save
      final saveBtn = find.text('Save Permissions');
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      // Verify update persisted
      expect(ProfileController.instance.caregiverGrant!.hasScope('health_timeline'), isTrue);
      expect(find.text('Permissions updated successfully'), findsOneWidget);
    });

    testWidgets('6. Revoke access: confirmation dialog safely terminates grant and returns to empty state', (tester) async {
      final grantToRevoke = CareAccessGrant(
        id: 'grant-to-revoke',
        patientId: testProfile.id,
        granteeEmail: 'temp@hospital.com',
        granteeName: 'Apollo Hospitals',
        accessType: 'view_only',
        scopes: const ['medical_records'],
        purpose: 'Consultation',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 7)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: grantToRevoke,
        ),
        initialProfile: testProfile,
        initialCaregiver: grantToRevoke,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(find.text('Apollo Hospitals'), findsOneWidget);

      // Tap Revoke icon button
      final revokeBtn = find.byIcon(Icons.cancel_outlined);
      await tester.tap(revokeBtn);
      await tester.pumpAndSettle();

      // Confirm dialog appears
      expect(find.text('Revoke Access?'), findsOneWidget);
      expect(
        find.textContaining('Are you sure you want to revoke access for Apollo Hospitals?'),
        findsOneWidget,
      );

      // Tap Confirm
      final confirmBtn = find.widgetWithText(TextButton, 'Revoke');
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      // Verify grant is revoked
      expect(ProfileController.instance.caregiverGrant!.status, 'revoked');
      expect(find.text('Access revoked for Apollo Hospitals'), findsOneWidget);

      // Now empty state should appear
      expect(find.text('Your Records Are 100% Private'), findsOneWidget);
      expect(find.text('Apollo Hospitals'), findsNothing);
    });

    testWidgets('7. Failed permission update: displays error snackbar', (tester) async {
      final grant = CareAccessGrant(
        id: 'grant-fail-edit',
        patientId: testProfile.id,
        granteeEmail: 'doc@care.org',
        granteeName: 'Dr. Fail',
        accessType: 'view_only',
        scopes: const ['medical_records'],
        purpose: 'Care review',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      final failingRepo = FakeProfileRepository(
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      ProfileController.resetForTesting(
        repository: failingRepo,
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Simulate failure on repo
      failingRepo.shouldFail = true;

      final editBtn = find.byIcon(Icons.edit_outlined);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      final saveBtn = find.text('Save Permissions');
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Failed to update permissions:'), findsOneWidget);
    });

    testWidgets('8. Failed revoke: displays error snackbar and retains grant card', (tester) async {
      final grant = CareAccessGrant(
        id: 'grant-fail-revoke',
        patientId: testProfile.id,
        granteeEmail: 'doc@care.org',
        granteeName: 'Dr. Sticky',
        accessType: 'view_only',
        scopes: const ['medical_records'],
        purpose: 'Care review',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      final failingRepo = FakeProfileRepository(
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      ProfileController.resetForTesting(
        repository: failingRepo,
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Simulate failure on repo
      failingRepo.shouldFail = true;

      final revokeBtn = find.byIcon(Icons.cancel_outlined);
      await tester.tap(revokeBtn);
      await tester.pumpAndSettle();

      final confirmBtn = find.widgetWithText(TextButton, 'Revoke');
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Failed to revoke access:'), findsOneWidget);
      // Card remains displayed
      expect(find.text('Dr. Sticky'), findsOneWidget);
    });

    testWidgets('9. Narrow 320px device: renders without any RenderFlex overflow', (tester) async {
      final grant = CareAccessGrant(
        id: 'grant-narrow-test',
        patientId: testProfile.id,
        granteeEmail: 'apollo@clinic.com',
        granteeName: 'Apollo Hospitals International',
        accessType: 'view_and_edit',
        scopes: const ['medical_records', 'health_timeline', 'medications', 'full_profile'],
        purpose: 'Complete medical records review',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: grant,
        ),
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      // 320px ultra-narrow viewport
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Apollo Hospitals International'), findsOneWidget);
      expect(find.text('View Details'), findsOneWidget);
    });

    testWidgets('10. 2.0x Text Scaling: renders without overflow', (tester) async {
      final grant = CareAccessGrant(
        id: 'grant-scale-test',
        patientId: testProfile.id,
        granteeEmail: 'apollo@clinic.com',
        granteeName: 'Apollo Hospitals',
        accessType: 'view_only',
        scopes: const ['medical_records', 'health_timeline'],
        purpose: 'Review',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: grant,
        ),
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: buildTestApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Apollo Hospitals'), findsOneWidget);
    });

    testWidgets('11. Multilingual verification in Gujarati and Hindi', (tester) async {
      final grant = CareAccessGrant(
        id: 'grant-l10n-test',
        patientId: testProfile.id,
        granteeEmail: 'apollo@clinic.com',
        granteeName: 'Apollo Hospitals',
        accessType: 'view_only',
        scopes: const ['medical_records', 'health_timeline'],
        purpose: 'Review',
        status: 'active',
        createdAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(days: 30)),
      );

      ProfileController.resetForTesting(
        repository: FakeProfileRepository(
          initialProfile: testProfile,
          initialCaregiver: grant,
        ),
        initialProfile: testProfile,
        initialCaregiver: grant,
      );

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(buildTestApp());
      await tester.pumpAndSettle();

      // Gujarati
      await LocaleController.instance.setLanguageCode('gu', preferences: testPrefs);
      await tester.pumpAndSettle();

      expect(find.text('કેર એક્સેસ'), findsOneWidget);
      expect(find.text('ઍક્સેસ મેનેજ કરો'), findsOneWidget);
      expect(find.text('સક્રિય'), findsOneWidget);
      expect(find.text('મેડિકલ રેકોર્ડ્સ'), findsOneWidget);
      expect(find.text('વિગતો જુઓ'), findsOneWidget);

      // Hindi
      await LocaleController.instance.setLanguageCode('hi', preferences: testPrefs);
      await tester.pumpAndSettle();

      expect(find.text('केयर एक्सेस'), findsOneWidget);
      expect(find.text('एक्सेस प्रबंधित करें'), findsOneWidget);
      expect(find.text('सक्रिय'), findsOneWidget);
      expect(find.text('मेडिकल रिकॉर्ड्स'), findsOneWidget);
      expect(find.text('विवरण देखें'), findsOneWidget);
    });
  });
}
