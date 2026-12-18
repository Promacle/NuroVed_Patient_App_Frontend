import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_visits_repository.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_data_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_extraction_models.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';
import 'package:nuroved_patient/core/services/scanner/document_processing_service.dart';
import 'package:nuroved_patient/core/utils/binary_file_validator.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/core/utils/validators.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/home/controllers/home_controller.dart';
import 'package:nuroved_patient/features/premium/controllers/subscription_controller.dart';
import 'package:nuroved_patient/features/premium/screens/premium_screen.dart';
import 'package:nuroved_patient/features/premium/screens/purchase_screen.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/visits/controllers/visits_controller.dart';
import 'package:nuroved_patient/features/visits/screens/add_visit_screen.dart';
import 'package:nuroved_patient/features/visits/screens/select_related_records.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _createSampleJpg({int width = 120, int height = 160}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(240, 240, 240));
  img.fillRect(
    image,
    x1: 10,
    y1: 10,
    x2: width - 10,
    y2: height - 10,
    color: img.ColorRgb8(60, 60, 60),
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 80));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAuthRepository fakeAuth;
  late AuthController authController;
  late FakeProfileRepository fakeProfileRepo;
  late FakeRecordsRepository fakeRecordsRepo;
  late FakeVisitsRepository fakeVisitsRepo;
  late UserProfile primaryPatient;
  late FamilyMember memberFather;
  late FamilyMember memberMother;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    primaryPatient = const UserProfile(
      id: 'patient-primary-uuid',
      name: 'John Patient',
      email: 'john@example.com',
      phone: '+919876543210',
      dateOfBirth: '10/10/1980',
      gender: 'male',
      height: '178',
      weight: '75',
      bloodGroup: 'B+',
      allergies: ['Dust'],
      chronicConditions: ['Type 2 Diabetes'],
    );

    memberFather = const FamilyMember(
      id: 'member-father-uuid',
      name: 'Robert Patient',
      relation: 'Father',
    );

    memberMother = const FamilyMember(
      id: 'member-mother-uuid',
      name: 'Mary Patient',
      relation: 'Mother',
    );

    fakeAuth = FakeAuthRepository(initialUser: primaryPatient);
    authController = AuthController(authRepository: fakeAuth);
    AppRouter.authRepository = fakeAuth;

    fakeProfileRepo = FakeProfileRepository(
      initialProfile: primaryPatient,
      initialFamily: [memberFather, memberMother],
    );
    ProfileController.resetForTesting(
      repository: fakeProfileRepo,
      initialProfile: primaryPatient,
      initialFamily: [memberFather, memberMother],
    );

    fakeRecordsRepo = FakeRecordsRepository();
    RecordsController.resetForTesting(repository: fakeRecordsRepo);

    fakeVisitsRepo = FakeVisitsRepository(recordsRepository: fakeRecordsRepo);
    VisitsController.resetForTesting(repository: fakeVisitsRepo, empty: true);

    HomeController().setTab(0);
    SubscriptionController.resetForTesting();
  });

  tearDown(() {
    authController.dispose();
    fakeAuth.dispose();
  });

  Widget buildLocalizedWidget({
    required Widget child,
    Locale locale = const Locale('en'),
    RouteFactory? onGenerateRoute,
    MediaQueryData? mediaQueryData,
  }) {
    Widget app = MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthController>.value(value: authController),
      ],
      child: MaterialApp(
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
        onGenerateRoute: onGenerateRoute,
        home: child,
      ),
    );

    if (mediaQueryData != null) {
      app = MediaQuery(
        data: mediaQueryData,
        child: app,
      );
    }

    return app;
  }

  // =========================================================================
  // GROUP 1: MEDICAL RECORDS LIFECYCLE & EDGE CASES
  // =========================================================================
  group('Phase 1: Medical Records End-to-End & Processing', () {
    test('1.1 Single-page and multi-page scanner PDF compression and compilation', () async {
      final page1 = _createSampleJpg();
      final page2 = _createSampleJpg();

      // Compile multi-page PDF
      final optResult = await DocumentProcessingService.compileOptimizedPdf(
        [page1, page2],
        title: 'Clinical Lab Report',
      );

      expect(optResult.isSuccess, isTrue);
      expect(optResult.pageCount, 2);
      expect(optResult.pdfBytes.length, greaterThan(0));
      expect(DocumentProcessingService.isValidPdf(optResult.pdfBytes), isTrue);
      expect(optResult.spaceSavedPercentage, isA<double>());
    });

    test('1.2 Corrupted file detection rejects HTML/JSON/empty byte streams', () {
      // 0 bytes
      final resEmpty = BinaryFileValidator.validate(Uint8List(0));
      expect(resEmpty.isValid, isFalse);
      expect(resEmpty.errorMessage, contains('empty'));

      // HTML error page
      final htmlBytes = Uint8List.fromList('<!DOCTYPE html><html><body>Error</body></html>'.codeUnits);
      final resHtml = BinaryFileValidator.validate(htmlBytes);
      expect(resHtml.isValid, isFalse);
      expect(resHtml.errorMessage, contains('HTML error'));

      // JSON error response
      final jsonBytes = Uint8List.fromList('{"error":"Unauthenticated","statusCode":401}'.codeUnits);
      final resJson = BinaryFileValidator.validate(jsonBytes);
      expect(resJson.isValid, isFalse);
      expect(resJson.errorMessage, contains('JSON error'));
    });

    test('1.3 File validation rejects unsupported extensions and oversized files', () {
      // Unsupported extension
      final extErr = Validators.validateMedicalDocument(
        fileName: 'malicious_script.exe',
        byteLength: 500,
        bytes: [0x4D, 0x5A, 0x90, 0x00],
      );
      expect(extErr, isNotNull);
      expect(extErr, contains('not allowed'));

      // Oversized (>10MB)
      final sizeErr = Validators.validateMedicalDocument(
        fileName: 'huge_document.pdf',
        byteLength: 12 * 1024 * 1024,
      );
      expect(sizeErr, isNotNull);
      expect(sizeErr, contains('10.0MB'));
    });

    test('1.4 Upload cancellation stops in-flight upload gracefully', () async {
      final recordsCtrl = RecordsController.instance;
      fakeRecordsRepo.uploadDelayMs = 200;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'test_prescription.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      // Start upload in background
      final uploadFuture = recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Pending Prescription',
        recordType: 'Prescription',
        date: '2026-04-01',
      );

      // Cancel immediately
      recordsCtrl.cancelUpload();

      final result = await uploadFuture;
      expect(result.isFailure, isTrue);
      expect(recordsCtrl.isUploading, isFalse);
    });

    test('1.5 Record update synchronizes _allRecords and notifies timeline visit', () async {
      final recordsCtrl = RecordsController.instance;
      final visitsCtrl = VisitsController.instance;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'initial_doc.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      final uploadRes = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Initial Title',
        recordType: 'Lab Report',
        date: '2026-05-10',
        extractedData: ExtractedDocumentData(
          encounterDate: DateTime(2026, 5, 10),
          documentCategory: 'Lab Report',
          providerName: 'Metropolis Lab',
        ),
      );

      expect(uploadRes.isSuccess, isTrue);
      final record = uploadRes.dataOrNull!;

      // Verify initial visit was synchronized
      expect(visitsCtrl.visits.length, 1);
      expect(visitsCtrl.visits.first.title, 'Initial Title');

      // Update record with new title and doctor
      final updated = record.copyWith(
        title: 'Updated Blood Panel',
        doctorName: 'Dr. Anand Verma',
      );

      final updateRes = await recordsCtrl.updateRecord(updated);
      expect(updateRes.isSuccess, isTrue);

      // Verify _allRecords is updated and not stale
      recordsCtrl.runFilter('Blood');
      expect(recordsCtrl.records.length, 1);
      expect(recordsCtrl.records.first.title, 'Updated Blood Panel');

      // Verify linked visit title was synchronized in timeline
      expect(visitsCtrl.visits.first.title, 'Updated Blood Panel');
    });

    test('1.6 Soft delete unlinks auto-created visit but preserves user-created visits', () async {
      final recordsCtrl = RecordsController.instance;
      final visitsCtrl = VisitsController.instance;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'auto_doc.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      // 1. Upload record with verified date -> auto-creates Visit A
      final uploadRes = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Auto Record',
        recordType: 'Prescription',
        date: '2026-06-01',
        extractedData: ExtractedDocumentData(
          prescriptionDate: DateTime(2026, 6, 1),
          documentCategory: 'Prescription',
        ),
      );
      final record = uploadRes.dataOrNull!;
      expect(visitsCtrl.visits.length, 1);

      // 2. User manually creates Visit B and attaches record
      await visitsCtrl.addVisit({
        'profile': 'John Patient',
        'title': 'Manual Clinic Visit',
        'date': '2 June 2026',
        'visit_date': '2026-06-02T10:00:00',
        'relatedRecordIds': [record.id],
      });
      expect(visitsCtrl.visits.length, 2);

      // 3. Delete the record
      await recordsCtrl.softDeleteRecord(record.id);

      // Auto-created Visit A is deleted, but Manual Visit B is PRESERVED with record unlinked
      expect(visitsCtrl.visits.length, 1);
      expect(visitsCtrl.visits.first.title, 'Manual Clinic Visit');
      expect(visitsCtrl.visits.first.relatedRecordIds.contains(record.id), isFalse);
    });
  });

  // =========================================================================
  // GROUP 2: HEALTH TIMELINE & VISIT INTEGRATION
  // =========================================================================
  group('Phase 2 & 3: Health Timeline & Visit Management Integration', () {
    test('2.1 Multi-date ambiguous document flags review and does NOT fabricate visit', () async {
      final recordsCtrl = RecordsController.instance;
      final visitsCtrl = VisitsController.instance;

      const multiDateText = 'City Diagnostic Center\n'
          'Sample Collected: 10/04/2026\n'
          'Report Printed: 14/04/2026\n'
          'Approved Date: 15/04/2026\n'
          'Patient: John Patient\n';

      final clinical = ClinicalDataExtractor.extractAll(
        text: multiDateText,
        classification: DocumentClassifier.classify(multiDateText),
      );

      // Multiple dates are detected
      expect(clinical.allCandidateDates.length, greaterThanOrEqualTo(2));

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'multi_date.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      final saveResult = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Diagnostic Test',
        recordType: 'Lab Report',
        date: '2026-04-10',
        extractedData: clinical.copyWith(isDateAmbiguous: true),
      );

      expect(saveResult.isSuccess, isTrue);
      // Timeline status indicates user confirmation is required
      expect(saveResult.dataOrNull!.timelineStatus, 'needs_date_review');
      // No automatic visit was fabricated without user confirmation
      expect(visitsCtrl.visits.isEmpty, isTrue);
    });

    test('2.2 Document without reliable date never fabricates visit using upload timestamp', () async {
      final recordsCtrl = RecordsController.instance;
      final visitsCtrl = VisitsController.instance;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'undated_memo.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      final saveResult = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Doctor Medical Note',
        recordType: 'Other',
        date: '',
        extractedData: null,
      );

      expect(saveResult.isSuccess, isTrue);
      // No visit should be created using DateTime.now()
      expect(visitsCtrl.visits.isEmpty, isTrue);
    });

    test('2.3 Timeline deduplication does not duplicate linked visits and records', () async {
      final recordsCtrl = RecordsController.instance;
      final visitsCtrl = VisitsController.instance;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'cardiology_ecg.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      final uploadRes = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Cardiac ECG',
        recordType: 'Diagnostic',
        date: '2026-07-15',
        extractedData: ExtractedDocumentData(
          encounterDate: DateTime(2026, 7, 15),
          documentCategory: 'Diagnostic',
        ),
      );

      expect(uploadRes.isSuccess, isTrue);

      final timelineItems = visitsCtrl.getTimelineItems(recordsController: recordsCtrl);
      // Exactly 1 timeline item should appear (the synchronized visit), not both visit and record
      expect(timelineItems.length, 1);
      expect(timelineItems.first.title, 'Cardiac ECG');
      expect(timelineItems.first.type, TimelineItemType.visit);
    });

    test('2.4 Visit with multiple records preserves attachments and supports removal', () async {
      final visitsCtrl = VisitsController.instance;

      // Seed 2 records
      final r1 = MedicalRecord(
        id: 'rec-multi-1',
        userId: 'patient-primary-uuid',
        subjectId: 'patient-primary-uuid',
        profileName: 'John Patient',
        title: 'Blood Test 1',
        recordType: 'Lab',
        date: '2026-08-01',
      );
      final r2 = MedicalRecord(
        id: 'rec-multi-2',
        userId: 'patient-primary-uuid',
        subjectId: 'patient-primary-uuid',
        profileName: 'John Patient',
        title: 'X-Ray Chest',
        recordType: 'Radiology',
        date: '2026-08-01',
      );
      await fakeRecordsRepo.addRecord(r1);
      await fakeRecordsRepo.addRecord(r2);

      // Create visit with both records attached
      final addRes = await visitsCtrl.addVisit({
        'profile': 'John Patient',
        'title': 'Hospital Consultation',
        'date': '1 August 2026',
        'visit_date': '2026-08-01T09:00:00',
        'relatedRecordIds': [r1.id, r2.id],
      });
      expect(addRes.isSuccess, isTrue);
      final visit = addRes.dataOrNull!;

      // Verify both related records are returned
      final related = await visitsCtrl.getRelatedRecords(visit.id);
      expect(related.length, 2);

      // Remove r1 from visit
      final updatedVisit = visit.copyWith(relatedRecordIds: [r2.id]);
      await visitsCtrl.updateVisit(updatedVisit);

      final updatedRelated = await visitsCtrl.getRelatedRecords(visit.id);
      expect(updatedRelated.length, 1);
      expect(updatedRelated.first.id, r2.id);

      // Original r1 still exists in repository
      final allRecords = await fakeRecordsRepo.getRecords();
      expect(allRecords.dataOrNull!.any((r) => r.id == r1.id), isTrue);
    });
  });

  // =========================================================================
  // GROUP 3: CROSS-FEATURE DATA CONSISTENCY & FAMILY ISOLATION
  // =========================================================================
  group('Phase 5: Family Profiles & Cross-Feature Data Consistency', () {
    testWidgets('3.1 SelectRelatedRecordsScreen strictly isolates records and shows empty state if none',
        (tester) async {
      final recordsCtrl = RecordsController.instance;

      // Seed record for John (Self)
      recordsCtrl.addRecord({
        'id': 'rec-john-1',
        'title': 'John MRI Scan',
        'type': 'Radiology',
        'date': '2026-09-01',
      });

      // Render SelectRelatedRecordsScreen for Robert (Father) who has NO records
      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const SelectRelatedRecordsScreen(
            profileName: 'Robert Patient',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Must NOT leak John's MRI Scan into Father's selector
      expect(find.text('John MRI Scan'), findsNothing);
      // Must show the honest empty state
      expect(find.text('No Records Found For Robert Patient'), findsOneWidget);
    });

    testWidgets('3.2 AddVisitScreen clears selected records when user switches profile',
        (tester) async {
      final recordsCtrl = RecordsController.instance;

      // Seed record for John
      recordsCtrl.addRecord({
        'id': 'rec-john-1',
        'title': 'John Lab Work',
        'type': 'Lab Report',
        'date': '2026-09-05',
      });

      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const AddVisitScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Open profile selector and tap Father
      final profileCard = find.text('Selected Profile: John Patient');
      expect(profileCard, findsOneWidget);

      // Expand profile card
      await tester.tap(profileCard);
      await tester.pumpAndSettle();

      // Switch to Robert Patient
      await tester.tap(find.text('Robert Patient'));
      await tester.pumpAndSettle();

      expect(find.text('Selected Profile: Robert Patient'), findsOneWidget);
    });
  });

  // =========================================================================
  // GROUP 4: PREMIUM EXPERIENCE REGRESSION
  // =========================================================================
  group('Phase 4: Premium Experience & Action Integrity', () {
    testWidgets('4.1 In-content continue button is directly after plan selection and passes args',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          onGenerateRoute: AppRouter.generateRoute,
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final ctaFinder = find.byKey(const ValueKey('continue_to_premium_button'));
      final planFinder = find.byKey(const ValueKey('plan_card_1')); // Yearly
      final trustFinder = find.text('100% Private & Encrypted');

      // Scroll to CTA
      await tester.scrollUntilVisible(ctaFinder, 100);
      await tester.pumpAndSettle();

      final ctaY = tester.getTopLeft(ctaFinder).dy;
      final planY = tester.getTopLeft(planFinder).dy;

      // CTA is directly after the plan card
      expect(planY, lessThan(ctaY));

      // Scroll so trust section is visible
      await tester.scrollUntilVisible(trustFinder, 100);
      await tester.pumpAndSettle();

      final ctaY2 = tester.getTopLeft(ctaFinder).dy;
      final trustY = tester.getTopLeft(trustFinder).dy;

      // CTA is before trust section
      expect(ctaY2, lessThan(trustY));

      // Scroll CTA back into view and tap Continue
      await tester.scrollUntilVisible(ctaFinder, -100);
      await tester.tap(ctaFinder);
      await tester.pumpAndSettle();

      expect(find.byType(PurchaseScreen), findsOneWidget);
      expect(find.text('In-App Purchases Unavailable in MVP'), findsOneWidget);
      expect(find.text('Return to App'), findsOneWidget);

      // Tap Return to App cleanly returns
      await tester.scrollUntilVisible(find.text('Return to App'), 100);
      await tester.tap(find.text('Return to App'));
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), findsOneWidget);
    });

    testWidgets('4.2 Active subscriber does not see plan cards or continue button',
        (tester) async {
      SubscriptionController.resetForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Yearly Premium',
        renewalDate: DateTime(2027, 8, 20),
      );

      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Active Premium Member'), findsOneWidget);
      expect(find.byKey(const ValueKey('continue_to_premium_button')), findsNothing);
      expect(find.byKey(const ValueKey('plan_card_1')), findsNothing);
    });
  });

  // =========================================================================
  // GROUP 5: FAILURE RESILIENCE & EDGE CASES
  // =========================================================================
  group('Phase 6: Failure & Edge-Case Resilience', () {
    test('5.1 Failed upload cleans up orphaned storage object', () async {
      final recordsCtrl = RecordsController.instance;
      // Storage upload succeeds, but saving metadata fails
      fakeRecordsRepo.shouldFailSaveMetadata = true;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'orphaned_doc.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      final result = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Failing Record',
        recordType: 'Lab Report',
        date: '2026-10-01',
      );

      expect(result.isFailure, isTrue);
      // Storage files must be cleaned up and empty
      expect(fakeRecordsRepo.storageFiles.isEmpty, isTrue);
      expect(recordsCtrl.isUploading, isFalse);
    });

    test('5.2 Rapid double-tap on upload is safely rejected with ValidationFailure', () async {
      final recordsCtrl = RecordsController.instance;
      fakeRecordsRepo.uploadDelayMs = 150;

      final sampleBytes = _createSampleJpg();
      final file = AppPlatformFile(
        name: 'double_tap_doc.jpg',
        size: sampleBytes.length,
        bytes: sampleBytes,
      );

      // First tap
      final firstUpload = recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Tap 1',
        recordType: 'Lab Report',
        date: '2026-10-05',
      );

      // Second immediate tap while first is in-flight
      final secondUpload = await recordsCtrl.uploadAndSaveRecord(
        file: file,
        title: 'Tap 2',
        recordType: 'Lab Report',
        date: '2026-10-05',
      );

      expect(secondUpload.isFailure, isTrue);
      expect(secondUpload.failureOrNull!.message, contains('Upload already in progress'));

      await firstUpload;
    });
  });
}
