import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_visits_repository.dart';
import 'package:nuroved_patient/features/home/screens/main_layout.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/visits/controllers/visits_controller.dart';
import 'package:nuroved_patient/features/visits/screens/add_visit_screen.dart';
import 'package:nuroved_patient/features/visits/screens/select_related_records.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeVisitsRepository fakeVisitsRepo;
  late FakeRecordsRepository fakeRecordsRepo;
  late FakeProfileRepository fakeProfileRepo;
  late VisitsController visitsCtrl;
  late RecordsController recordsCtrl;
  late ProfileController profileCtrl;

  setUp(() async {
    AppRouter.authRepository = FakeAuthRepository(initialUser: UserProfile.empty());

    fakeProfileRepo = FakeProfileRepository();
    ProfileController.resetForTesting(repository: fakeProfileRepo);
    profileCtrl = ProfileController.instance;

    fakeRecordsRepo = FakeRecordsRepository();
    RecordsController.resetForTesting(repository: fakeRecordsRepo);
    recordsCtrl = RecordsController.instance;

    fakeVisitsRepo = FakeVisitsRepository(recordsRepository: fakeRecordsRepo);
    VisitsController.resetForTesting(repository: fakeVisitsRepo, empty: true);
    visitsCtrl = VisitsController.instance;

    // Seed test profile
    await profileCtrl.addFamilyMember(
      const FamilyMember(
        id: 'member-001',
        name: 'Jane Doe',
        relation: 'Spouse',
      ),
    );
  });

  Widget buildLocalizedWidget({
    required Widget child,
    Locale locale = const Locale('en'),
  }) {
    return MaterialApp(
      locale: locale,
      supportedLocales: const [
        Locale('en'),
        Locale('gu'),
        Locale('hi'),
      ],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: child,
    );
  }

  Future<List<MedicalRecord>> seedTestRecords() async {
    final activeId = profileCtrl.activeSubjectId.isNotEmpty
        ? profileCtrl.activeSubjectId
        : profileCtrl.profile.id;

    final r1 = MedicalRecord(
      id: 'rec-001',
      userId: profileCtrl.profile.id,
      subjectId: activeId,
      profileName: 'Self',
      title: 'Blood Glucose Test',
      recordType: 'Lab Report',
      date: '2026-03-01',
      createdAt: DateTime.now(),
    );
    final r2 = MedicalRecord(
      id: 'rec-002',
      userId: profileCtrl.profile.id,
      subjectId: activeId,
      profileName: 'Self',
      title: 'ECG Report',
      recordType: 'Cardiology',
      date: '2026-03-05',
      createdAt: DateTime.now(),
    );
    final r3 = MedicalRecord(
      id: 'rec-003',
      userId: profileCtrl.profile.id,
      subjectId: activeId,
      profileName: 'Self',
      title: 'MRI Brain Scan',
      recordType: 'Radiology',
      date: '2026-03-10',
      createdAt: DateTime.now(),
    );

    await fakeRecordsRepo.addRecord(r1);
    await fakeRecordsRepo.addRecord(r2);
    await fakeRecordsRepo.addRecord(r3);
    await recordsCtrl.loadRecords();

    return [r1, r2, r3];
  }

  group('Task 3: Multiple Medical Record Selection in SelectRelatedRecordsScreen', () {
    testWidgets('1. Selects single record and updates button label to "Attach 1 Record"', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: SelectRelatedRecordsScreen(
            profileName: records.first.profileName,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Button is initially disabled
      final confirmFinder = find.byType(ElevatedButton).last;
      expect(tester.widget<ElevatedButton>(confirmFinder).enabled, isFalse);

      // Tap first record card
      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();

      // Button is enabled and displays "Attach 1 Record"
      expect(tester.widget<ElevatedButton>(confirmFinder).enabled, isTrue);
      expect(find.text('Attach 1 Record'), findsOneWidget);
    });

    testWidgets('2. Selects multiple records in one session and shows "Attach 3 Records"', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: SelectRelatedRecordsScreen(
            profileName: records.first.profileName,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap 3 records
      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ECG Report'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MRI Brain Scan'));
      await tester.pumpAndSettle();

      expect(find.text('Attach 3 Records'), findsOneWidget);
      expect(find.text('3 records selected'), findsOneWidget);
    });

    testWidgets('3. Deselects a record and decrements count label', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: SelectRelatedRecordsScreen(
            profileName: records.first.profileName,
            initialSelectedRecordIds: [records[0].id, records[1].id],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pre-selected with 2 records
      expect(find.text('Attach 2 Records'), findsOneWidget);

      // Deselect ECG Report
      await tester.tap(find.text('ECG Report'));
      await tester.pumpAndSettle();

      expect(find.text('Attach 1 Record'), findsOneWidget);
    });

    testWidgets('4. Select All and Deselect All toggle all records', (tester) async {
      await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const SelectRelatedRecordsScreen(
            profileName: 'Self',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Select All
      await tester.tap(find.text('Select All'));
      await tester.pumpAndSettle();

      expect(find.text('Attach 3 Records'), findsOneWidget);
      expect(find.text('Deselect All'), findsOneWidget);

      // Tap Deselect All
      await tester.tap(find.text('Deselect All'));
      await tester.pumpAndSettle();

      expect(find.text('Select All'), findsOneWidget);
      expect(find.text('0 records selected'), findsOneWidget);
    });

    testWidgets('5. Search filtering isolates matching records and preserves selections', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: SelectRelatedRecordsScreen(
            profileName: records.first.profileName,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Search "glucose"
      await tester.enterText(find.byType(TextField).first, 'glucose');
      await tester.pumpAndSettle();

      expect(find.text('Blood Glucose Test'), findsOneWidget);
      expect(find.text('ECG Report'), findsNothing);
      expect(find.text('MRI Brain Scan'), findsNothing);

      // Select glucose
      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();
      expect(find.text('Attach 1 Record'), findsOneWidget);

      // Clear search
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();

      expect(find.text('Blood Glucose Test'), findsOneWidget);
      expect(find.text('ECG Report'), findsOneWidget);
      expect(find.text('MRI Brain Scan'), findsOneWidget);
      expect(find.text('Attach 1 Record'), findsOneWidget);
    });

    testWidgets('6. Confirmation button returns List<MedicalRecord> to caller', (tester) async {
      final records = await seedTestRecords();
      List<MedicalRecord>? returnedResult;

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  final res = await Navigator.push<List<MedicalRecord>>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => SelectRelatedRecordsScreen(
                        profileName: records.first.profileName,
                      ),
                    ),
                  );
                  returnedResult = res;
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      // Select 2 records
      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ECG Report'));
      await tester.pumpAndSettle();

      // Tap Attach 2 Records
      await tester.tap(find.text('Attach 2 Records'));
      await tester.pumpAndSettle();

      // Picker popped and returned result
      expect(returnedResult, isNotNull);
      expect(returnedResult!.length, 2);
      expect(returnedResult!.any((r) => r.title == 'Blood Glucose Test'), isTrue);
      expect(returnedResult!.any((r) => r.title == 'ECG Report'), isTrue);
    });

    testWidgets('7. Cancel / Back does not alter caller attachments', (tester) async {
      final records = await seedTestRecords();
      List<MedicalRecord>? returnedResult = [records.first];

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  final res = await Navigator.push<List<MedicalRecord>>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => SelectRelatedRecordsScreen(
                        profileName: records.first.profileName,
                        initialSelectedRecordIds: [records.first.id],
                      ),
                    ),
                  );
                  if (res != null) {
                    returnedResult = res;
                  }
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      // Tap back button
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      // Result remains unchanged
      expect(returnedResult!.length, 1);
      expect(returnedResult!.first.title, 'Blood Glucose Test');
    });
  });

  group('Task 3: AddVisitScreen Redesign, Multi-Attachment & Navigation Defense', () {
    testWidgets('8. Attaching multiple records renders interactive attached list with count', (tester) async {
      await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const Scaffold(body: AddVisitScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open Attach Records
      await tester.ensureVisible(find.text('Attach Records'));
      await tester.tap(find.text('Attach Records'));
      await tester.pumpAndSettle();

      // Select 2 records
      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MRI Brain Scan'));
      await tester.pumpAndSettle();

      // Confirm
      await tester.tap(find.text('Attach 2 Records'));
      await tester.pumpAndSettle();

      // AddVisitScreen shows Attached Records section with 2 records
      expect(find.text('Attached Records'), findsOneWidget);
      expect(find.text('Blood Glucose Test'), findsOneWidget);
      expect(find.text('MRI Brain Scan'), findsOneWidget);
    });

    testWidgets('9. Individual remove button removes attached record without deleting original', (tester) async {
      await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const Scaffold(body: AddVisitScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Attach 2 records
      await tester.ensureVisible(find.text('Attach Records'));
      await tester.tap(find.text('Attach Records'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ECG Report'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Attach 2 Records'));
      await tester.pumpAndSettle();

      expect(find.text('Blood Glucose Test'), findsOneWidget);
      expect(find.text('ECG Report'), findsOneWidget);

      // Tap remove on first attachment via tooltip or icon
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final removeButtons = find.byIcon(Icons.close_rounded);
      expect(removeButtons, findsNWidgets(2));
      await tester.ensureVisible(removeButtons.last);
      await tester.tap(removeButtons.last);
      await tester.pumpAndSettle();

      // Blood Glucose Test removed from screen
      expect(find.text('Blood Glucose Test'), findsNothing);
      expect(find.text('ECG Report'), findsOneWidget);

      // Original medical record still exists in repository
      final allRecords = recordsCtrl.records;
      expect(allRecords.any((r) => r.title == 'Blood Glucose Test'), isTrue);
    });

    testWidgets('10. Creates visit with multiple attached records and persists all canonical IDs', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(builder: (_) => const AddVisitScreen()),
                ),
                child: const Text('Open Screen'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Screen'));
      await tester.pumpAndSettle();

      // Enter Title & Description
      await tester.tap(find.text('Visit details'));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);
      await tester.enterText(textFields.at(0), 'Multidisciplinary Consultation');
      await tester.enterText(textFields.at(1), 'Reviewing labs and MRI findings.');
      await tester.pumpAndSettle();

      // Attach 2 records
      await tester.ensureVisible(find.text('Attach Records'));
      await tester.tap(find.text('Attach Records'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MRI Brain Scan'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Attach 2 Records'));
      await tester.pumpAndSettle();

      // Save visit
      await tester.ensureVisible(find.text('Save Visit'));
      await tester.tap(find.text('Save Visit'));
      await tester.pumpAndSettle();

      // Successfully saved and popped
      expect(find.text('Doctor visit added successfully!'), findsOneWidget);
      expect(find.text('Open Screen'), findsOneWidget);

      // Verify persistence in repository
      final createdVisit = visitsCtrl.visits.firstWhere(
        (v) => v.title == 'Multidisciplinary Consultation',
      );
      expect(createdVisit.relatedRecordIds.length, 2);
      expect(createdVisit.relatedRecordIds.contains(records[0].id), isTrue);
      expect(createdVisit.relatedRecordIds.contains(records[2].id), isTrue);

      // Verify getRelatedRecords retrieves both records
      final related = await visitsCtrl.getRelatedRecords(createdVisit.id);
      expect(related.length, 2);
      expect(related.any((r) => r.title == 'Blood Glucose Test'), isTrue);
      expect(related.any((r) => r.title == 'MRI Brain Scan'), isTrue);
    });

    testWidgets('11. Creates visit without records (0 attachments supported)', (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          child: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(builder: (_) => const AddVisitScreen()),
                ),
                child: const Text('Open Screen'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Screen'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Visit details'));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);
      await tester.enterText(textFields.at(0), 'Routine Blood Pressure Check');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save Visit'));
      await tester.tap(find.text('Save Visit'));
      await tester.pumpAndSettle();

      expect(find.text('Doctor visit added successfully!'), findsOneWidget);

      final created = visitsCtrl.visits.firstWhere(
        (v) => v.title == 'Routine Blood Pressure Check',
      );
      expect(created.relatedRecordIds, isEmpty);
    });

    testWidgets('12. Defends against bottom navigation bar in MainLayout hierarchy', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await seedTestRecords();

      await tester.pumpWidget(
        MaterialApp(
          onGenerateRoute: (settings) => AppRouter.generateRoute(settings),
          home: const MainLayout(initialIndex: 3),
          supportedLocales: const [
            Locale('en'),
            Locale('gu'),
            Locale('hi'),
          ],
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Tap FAB to open AddVisitScreen
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(find.text('Add New Visit'), findsOneWidget);

      // Verify Save button is visible and tappable above floating nav
      await tester.ensureVisible(find.text('Save Visit'));
      expect(find.text('Save Visit'), findsOneWidget);

      // Open Attach Records inside tab navigator
      await tester.ensureVisible(find.text('Attach Records'));
      await tester.tap(find.text('Attach Records'));
      await tester.pumpAndSettle();

      // In SelectRelatedRecordsScreen, select a record
      await tester.ensureVisible(find.text('Blood Glucose Test'));
      await tester.tap(find.text('Blood Glucose Test'));
      await tester.pumpAndSettle();

      // Confirmation button is accessible and visible above navigation bar
      final attachBtn = find.text('Attach 1 Record');
      expect(attachBtn, findsOneWidget);
      await tester.tap(attachBtn);
      await tester.pumpAndSettle();

      // Returned safely to AddVisitScreen
      expect(find.text('Add New Visit'), findsOneWidget);
      expect(find.text('Attached Records'), findsOneWidget);
    });

    testWidgets('13. Renders without RenderFlex overflow on narrow 320px device', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const Scaffold(body: AddVisitScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('14. Resilient under 2.0x text scaling without layout crash', (tester) async {
      await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: const Scaffold(body: AddVisitScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('15. Full Gujarati localization rendering and multi-record label', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          locale: const Locale('gu'),
          child: SelectRelatedRecordsScreen(
            profileName: records.first.profileName,
            initialSelectedRecordIds: [records[0].id, records[1].id, records[2].id],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Gujarati multi-attachment button
      expect(find.text('3 રેકોર્ડ્સ જોડો'), findsOneWidget);
      expect(find.text('3 રેકોર્ડ્સ પસંદ કર્યા'), findsOneWidget);
      expect(find.text('બધા નાપસંદ કરો'), findsOneWidget);
    });

    testWidgets('16. Full Hindi localization rendering and multi-record label', (tester) async {
      final records = await seedTestRecords();

      await tester.pumpWidget(
        buildLocalizedWidget(
          locale: const Locale('hi'),
          child: SelectRelatedRecordsScreen(
            profileName: records.first.profileName,
            initialSelectedRecordIds: [records[0].id, records[1].id, records[2].id],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hindi multi-attachment button
      expect(find.text('3 रिकॉर्ड जोड़ें'), findsOneWidget);
      expect(find.text('3 रिकॉर्ड चुने गए'), findsOneWidget);
      expect(find.text('सभी अचयनित करें'), findsOneWidget);
    });
  });
}
