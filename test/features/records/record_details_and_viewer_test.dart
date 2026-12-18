import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_extraction_models.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/record_details_screen.dart';
import 'package:nuroved_patient/features/records/screens/secure_document_viewer_screen.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeRecordsRepository fakeRepo;
  late RecordsController controller;

  // Valid 1x1 transparent PNG bytes for Flutter ImageCodec
  final validPngBytes = Uint8List.fromList(<int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    0x00,
    0x00,
    0x00,
    0x01,
    0x00,
    0x00,
    0x00,
    0x01,
    0x08,
    0x06,
    0x00,
    0x00,
    0x00,
    0x1F,
    0x15,
    0xC4,
    0x89,
    0x00,
    0x00,
    0x00,
    0x0A,
    0x49,
    0x44,
    0x41,
    0x54,
    0x78,
    0x9C,
    0x63,
    0x00,
    0x01,
    0x00,
    0x00,
    0x05,
    0x00,
    0x01,
    0x0D,
    0x0A,
    0x2D,
    0xB4,
    0x00,
    0x00,
    0x00,
    0x00,
    0x49,
    0x45,
    0x4E,
    0x44,
    0xAE,
    0x42,
    0x60,
    0x82,
  ]);

  setUp(() {
    ProfileController.resetForTesting(repository: FakeProfileRepository());
    fakeRepo = FakeRecordsRepository();
    RecordsController.resetForTesting(repository: fakeRepo);
    controller = RecordsController.instance;
  });

  group(
    'Phase 5 & 6: RecordsController Clinical Persistence, Search & Duplicates',
    () {
      test('persists extractedData and fileHash in MedicalRecord', () async {
        const extractedData = ExtractedDocumentData(
          patientName: 'Priya Patel',
          providerName: 'Apollo Diagnostics',
          documentCategory: 'Lab',
          labResults: [
            LabTestResult(
              testName: 'Fasting Blood Sugar',
              value: '142',
              unit: 'mg/dL',
              referenceRange: '70-100',
              isAbnormal: true,
              flag: 'HIGH',
            ),
          ],
          medications: [
            MedicationItem(
              name: 'Metformin',
              dosage: '500 mg',
              frequency: 'Twice daily',
            ),
          ],
          findings: [
            ClinicalFinding(
              category: 'diagnosis',
              text: 'Type 2 Diabetes Mellitus',
            ),
          ],
          attentionResult: AttentionIndicatorResult(
            level: AttentionIndicatorLevel.reviewRecommended,
            reasons: [
              AttentionIndicatorReason(
                message: 'Elevated Fasting Blood Sugar (142 mg/dL)',
              ),
            ],
          ),
        );

        final file = AppPlatformFile(
          name: 'blood_test.png',
          size: validPngBytes.length,
          bytes: validPngBytes,
        );

        final result = await controller.uploadAndSaveRecord(
          title: 'Apollo Blood Test',
          recordType: 'Lab',
          date: '2026-05-15',
          file: file,
          extractedData: extractedData,
          fileHash: 'a1b2c3d4e5f67890',
        );

        expect(result.isSuccess, isTrue);
        final record = result.dataOrNull!;
        expect(record.fileHash, equals('a1b2c3d4e5f67890'));
        expect(record.extractedData, isNotNull);
        expect(record.extractedData!.patientName, equals('Priya Patel'));
        expect(record.extractedData!.labResults.length, equals(1));
        expect(
          record.extractedData!.labResults.first.testName,
          equals('Fasting Blood Sugar'),
        );
        expect(
          record.extractedData!.medications.first.name,
          equals('Metformin'),
        );
      });

      test(
        'detects duplicate candidate by file hash without blocking',
        () async {
          final file = AppPlatformFile(
            name: 'test_doc.png',
            size: validPngBytes.length,
            bytes: validPngBytes,
          );

          await controller.uploadAndSaveRecord(
            title: 'Original Document',
            recordType: 'Lab',
            date: '2026-05-15',
            file: file,
            fileHash: 'hash-xyz-999',
          );

          final candidate = controller.findDuplicateCandidate(
            fileHash: 'hash-xyz-999',
          );
          expect(candidate, isNotNull);
          expect(candidate!.title, equals('Original Document'));

          final noCandidate = controller.findDuplicateCandidate(
            fileHash: 'different-hash',
          );
          expect(noCandidate, isNull);
        },
      );

      test(
        'performs clinical search across extracted lab tests and medicines',
        () async {
          const extracted = ExtractedDocumentData(
            patientName: 'Karan Dave',
            providerName: 'Sterling Hospital',
            documentCategory: 'Prescription',
            medications: [
              MedicationItem(
                name: 'Atorvastatin',
                dosage: '20 mg',
                frequency: 'Night',
              ),
            ],
            findings: [
              ClinicalFinding(category: 'diagnosis', text: 'Hyperlipidemia'),
            ],
          );

          final file = AppPlatformFile(
            name: 'rx.png',
            size: validPngBytes.length,
            bytes: validPngBytes,
          );

          // Title does NOT contain "Atorvastatin" or "Hyperlipidemia"
          await controller.uploadAndSaveRecord(
            title: 'Follow Up Prescription',
            recordType: 'Medical Records',
            date: '2026-05-16',
            file: file,
            extractedData: extracted,
          );

          // Search by medication name
          await controller.loadRecords('Atorvastatin');
          expect(
            controller.records.any((r) => r.title == 'Follow Up Prescription'),
            isTrue,
          );

          // Search by diagnosis
          await controller.loadRecords('Hyperlipidemia');
          expect(
            controller.records.any((r) => r.title == 'Follow Up Prescription'),
            isTrue,
          );
        },
      );

      test(
        'getFileBytes retrieves stored bytes for valid storage path',
        () async {
          final file = AppPlatformFile(
            name: 'receipt.png',
            size: validPngBytes.length,
            bytes: validPngBytes,
          );

          final saveResult = await controller.uploadAndSaveRecord(
            title: 'Pharmacy Bill',
            recordType: 'Bills',
            date: '2026-05-17',
            file: file,
          );
          expect(saveResult.isSuccess, isTrue);

          final record = saveResult.dataOrNull!;
          final bytesResult = await controller.getFileBytes(
            record.storagePath!,
          );
          expect(bytesResult.isSuccess, isTrue);
          expect(bytesResult.dataOrNull, equals(validPngBytes));
        },
      );
    },
  );

  group('Phase 3: RecordDetailsScreen Hierarchy & UI', () {
    Widget buildTestScreen(MedicalRecord record) {
      return MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en', '')],
        home: RecordDetailsScreen(record: record),
      );
    }

    testWidgets(
      'renders all Phase 3 hierarchy components and extracted clinical data',
      (tester) async {
        const extracted = ExtractedDocumentData(
          patientName: 'Rajesh Sharma',
          patientAge: '48 Y',
          patientSex: 'Male',
          patientUhid: 'MC-994821',
          providerName: 'MetroCare Diagnostics & Laboratory',
          doctorName: 'Dr. Arvind Mehta',
          documentCategory: 'Lab Report',
          summary:
              'Lab document from MetroCare Diagnostics & Laboratory. Contains 2 test results.',
          labResults: [
            LabTestResult(
              testName: 'Fasting Blood Sugar',
              value: '168',
              unit: 'mg/dL',
              referenceRange: '70 - 100',
              flag: 'HIGH',
              isAbnormal: true,
            ),
            LabTestResult(
              testName: 'HbA1c',
              value: '8.4',
              unit: '%',
              referenceRange: '4.0 - 5.6',
              flag: 'HIGH',
              isAbnormal: true,
            ),
          ],
          medications: [
            MedicationItem(
              name: 'Metformin',
              dosage: '500 mg',
              frequency: 'twice daily',
            ),
          ],
          findings: [
            ClinicalFinding(
              category: 'diagnosis',
              text: 'Type 2 Diabetes Mellitus',
            ),
          ],
          attentionResult: AttentionIndicatorResult(
            level: AttentionIndicatorLevel.reviewRecommended,
            reasons: [
              AttentionIndicatorReason(
                message: 'Abnormal Lab Finding: Fasting Blood Sugar is HIGH',
              ),
            ],
          ),
        );

        final record = MedicalRecord(
          id: 'rec-test-101',
          title: 'MetroCare Lab Report',
          recordType: 'Lab',
          profileName: 'Self',
          date: '2026-05-14T00:00:00.000Z',
          doctorName: 'Dr. Arvind Mehta',
          hospitalName: 'MetroCare Diagnostics & Laboratory',
          storagePath: 'patient/rec-test-101/report.png',
          fileSize: validPngBytes.length,
          extractedData: extracted,
          fileHash: 'hash-abc-123',
        );

        await tester.pumpWidget(buildTestScreen(record));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // 1. Record Header
        expect(find.text('MetroCare Lab Report'), findsOneWidget);

        // 2. Patient & Provider Card
        expect(find.text('Rajesh Sharma'), findsOneWidget);
        expect(find.text('MetroCare Diagnostics & Laboratory'), findsWidgets);

        // 3. Document Summary
        expect(find.textContaining('Contains 2 test results'), findsOneWidget);

        // 4. Attention Indicators Card with Review Recommended title
        expect(find.text('Review Recommended'), findsOneWidget);
        expect(
          find.textContaining('Fasting Blood Sugar is HIGH'),
          findsOneWidget,
        );

        // 5. Clinical Results tabbed table
        expect(find.text('Fasting Blood Sugar'), findsOneWidget);
        expect(find.textContaining('168'), findsOneWidget);
        expect(find.text('HbA1c'), findsOneWidget);
        expect(find.textContaining('8.4'), findsOneWidget);

        // 6. Attached Document Card with View Document CTA
        expect(find.text('Attached Document'), findsOneWidget);
        expect(find.text('View Document'), findsOneWidget);

        // 7. Clinical Notes & Description
        expect(find.text('Clinical Notes & Description'), findsOneWidget);
      },
    );
  });

  group('Phase 4: SecureDocumentViewerScreen In-App Viewer', () {
    Widget buildViewerScreen(MedicalRecord record, {Uint8List? initialBytes}) {
      return MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en', '')],
        home: SecureDocumentViewerScreen(
          record: record,
          initialBytes: initialBytes,
        ),
      );
    }

    testWidgets(
      'loads and renders genuine PDF document via MedicalDocumentPdfViewer',
      (tester) async {
        const pdfContent = '''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >> endobj
xref
0 4
trailer << /Root 1 0 R >>
%%EOF''';
        final pdfBytes = Uint8List.fromList(pdfContent.codeUnits);

        final record = MedicalRecord(
          id: 'rec-test-pdf',
          title: 'Diagnostic Scan Report',
          recordType: 'Lab',
          profileName: 'Self',
          date: '2026-05-18',
          fileName: 'report.pdf',
          mimeType: 'application/pdf',
          storagePath: 'patient/scan.pdf',
        );

        await tester.pumpWidget(
          buildViewerScreen(record, initialBytes: pdfBytes),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        // Title rendered in AppBar
        expect(find.text('Diagnostic Scan Report'), findsOneWidget);

        // Zoom in and Zoom out buttons present
        expect(find.byIcon(Icons.zoom_in), findsOneWidget);
        expect(find.byIcon(Icons.zoom_out), findsOneWidget);

        // Real PDF viewer component rendered (NOT raw text dump)
        expect(
          find.byKey(const Key('pdf_viewer_rec-test-pdf')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('medical_pdf_viewer_test_container')),
          findsOneWidget,
        );
        expect(find.text('PDF Document Loaded'), findsOneWidget);
      },
    );

    testWidgets(
      'loads and renders genuine image document with interactive zoom',
      (tester) async {
        final record = MedicalRecord(
          id: 'rec-test-img',
          title: 'Prescription Photo',
          recordType: 'Prescription',
          profileName: 'Self',
          date: '2026-05-18',
          fileName: 'prescription.png',
          mimeType: 'image/png',
          storagePath: 'patient/rx.png',
        );

        await tester.pumpWidget(
          buildViewerScreen(record, initialBytes: validPngBytes),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Prescription Photo'), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);
      },
    );

    testWidgets(
      'detects HTML error page returned under HTTP 200 and prevents rendering',
      (tester) async {
        final htmlBytes = Uint8List.fromList(
          '<!DOCTYPE html><html><body>403 Forbidden - Access Denied</body></html>'
              .codeUnits,
        );

        final record = MedicalRecord(
          id: 'rec-html-error',
          title: 'Error Doc',
          recordType: 'Lab',
          profileName: 'Self',
          date: '2026-05-18',
          fileName: 'report.pdf',
          mimeType: 'application/pdf',
          storagePath: 'patient/error.pdf',
        );

        await tester.pumpWidget(
          buildViewerScreen(record, initialBytes: htmlBytes),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.textContaining('Server returned an HTML error or login page'),
          findsOneWidget,
        );
        expect(find.text('Retry Loading'), findsOneWidget);
      },
    );

    testWidgets('detects JSON error response and surfaces friendly message', (
      tester,
    ) async {
      final jsonBytes = Uint8List.fromList(
        '{"error": "Object not found", "statusCode": 404}'.codeUnits,
      );

      final record = MedicalRecord(
        id: 'rec-json-error',
        title: 'Missing Doc',
        recordType: 'Lab',
        profileName: 'Self',
        date: '2026-05-18',
        fileName: 'report.pdf',
        mimeType: 'application/pdf',
        storagePath: 'patient/missing.pdf',
      );

      await tester.pumpWidget(
        buildViewerScreen(record, initialBytes: jsonBytes),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.textContaining('Server returned a JSON error response'),
        findsOneWidget,
      );
    });

    testWidgets(
      'displays error state with retry button on invalid storage path',
      (tester) async {
        final record = MedicalRecord(
          id: 'rec-invalid',
          title: 'Missing File',
          recordType: 'Lab',
          profileName: 'Self',
          date: '2026-05-18',
          storagePath: 'non_existent_path.jpg',
        );

        await tester.pumpWidget(buildViewerScreen(record));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text('Storage file not found'), findsOneWidget);
        expect(find.text('Retry Loading'), findsOneWidget);
      },
    );
  });
}
