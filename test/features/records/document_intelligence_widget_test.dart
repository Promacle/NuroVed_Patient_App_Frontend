import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/intelligence/document_analysis_result.dart';
import 'package:nuroved_patient/core/services/intelligence/document_intelligence_service.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_engine.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/add_record_screen.dart';
import 'package:nuroved_patient/features/records/widgets/document_intelligence_card.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

Widget _wrapWithLocalization(
  Widget child, {
  Locale locale = const Locale('en'),
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en'), Locale('gu'), Locale('hi')],
    home: Material(child: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DocumentIntelligenceCard UI States', () {
    testWidgets('renders nothing when status is idle', (tester) async {
      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: DocumentAnalysisResult.idle(),
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () {},
            onDismissSuggestion: () {},
          ),
        ),
      );

      expect(find.byType(DocumentIntelligenceCard), findsOneWidget);
      expect(find.text('Document Intelligence'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('renders analyzing state with skip action', (tester) async {
      bool skipPressed = false;

      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: DocumentAnalysisResult.analyzing(),
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () {},
            onDismissSuggestion: () {},
            onSkip: () => skipPressed = true,
          ),
        ),
      );

      expect(find.text('Analyzing document...'), findsOneWidget);
      expect(find.text('Extracting text & details...'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(find.text('Skip'));
      await tester.pump();
      expect(skipPressed, isTrue);
    });

    testWidgets('renders failure state with retry button', (tester) async {
      bool retryPressed = false;

      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: DocumentAnalysisResult.failed('Failed to read image'),
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () => retryPressed = true,
            onDismissSuggestion: () {},
          ),
        ),
      );

      expect(find.text('Failed to read image'), findsOneWidget);
      expect(find.text('Retry Analysis'), findsOneWidget);

      await tester.tap(find.text('Retry Analysis'));
      await tester.pump();
      expect(retryPressed, isTrue);
    });

    testWidgets('renders no text found state with retry option', (
      tester,
    ) async {
      bool retryPressed = false;

      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: const DocumentAnalysisResult(
              status: AnalysisStatus.completed,
              rawText: '',
              classification: DocumentClassification(
                category: 'Other',
                mappedRecordType: 'Medical Records',
                confidence: ConfidenceLevel.unknown,
              ),
              metadata: ExtractedMetadata(),
            ),
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () => retryPressed = true,
            onDismissSuggestion: () {},
          ),
        ),
      );

      expect(
        find.text('No readable text detected in this document'),
        findsOneWidget,
      );
      expect(find.text('Retry Analysis'), findsOneWidget);

      await tester.tap(find.text('Retry Analysis'));
      await tester.pump();
      expect(retryPressed, isTrue);
    });

    testWidgets('renders completed state with extracted metadata chips', (
      tester,
    ) async {
      final completedResult = DocumentAnalysisResult(
        status: AnalysisStatus.completed,
        rawText: 'Sample medical text',
        classification: const DocumentClassification(
          category: 'Prescription',
          mappedRecordType: 'Medical Records',
          confidence: ConfidenceLevel.high,
          evidenceKeywords: ['prescription', 'dosage'],
        ),
        metadata: ExtractedMetadata(
          suggestedTitle: 'Lilavati Hospital - Prescription',
          documentDate: DateTime(2024, 2, 15),
          formattedDate: '15/02/2024',
          providerName: 'Lilavati Hospital',
          doctorName: 'Dr. Ramesh Mehta',
          detectedPatientName: 'Aarav Patel',
          shortDescription:
              'Prescription document from Lilavati Hospital issued by Dr. Ramesh Mehta.',
          confidence: ConfidenceLevel.high,
        ),
      );

      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: completedResult,
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () {},
            onDismissSuggestion: () {},
          ),
        ),
      );

      expect(find.text('Document Intelligence'), findsOneWidget);
      expect(find.text('High confidence'), findsOneWidget);
      expect(
        find.text('Review suggestions below before saving'),
        findsOneWidget,
      );

      // Metadata Chips
      expect(find.text('Lilavati Hospital - Prescription'), findsOneWidget);
      expect(find.text('15/02/2024'), findsOneWidget);
      expect(find.text('Dr. Ramesh Mehta'), findsOneWidget);
      expect(find.text('Lilavati Hospital'), findsOneWidget);
    });

    testWidgets(
      'shows category suggestion banner and handles switch & dismiss',
      (tester) async {
        String switchedTo = '';
        bool dismissed = false;

        final result = DocumentAnalysisResult(
          status: AnalysisStatus.completed,
          rawText: 'Lab blood test',
          classification: const DocumentClassification(
            category: 'Lab',
            mappedRecordType: 'Lab',
            confidence: ConfidenceLevel.high,
            evidenceKeywords: ['pathology', 'hemoglobin'],
          ),
          metadata: ExtractedMetadata(
            suggestedTitle: 'Blood Test',
            documentDate: DateTime(2024, 3, 10),
            formattedDate: '10/03/2024',
          ),
        );

        await tester.pumpWidget(
          _wrapWithLocalization(
            StatefulBuilder(
              builder: (context, setState) {
                return DocumentIntelligenceCard(
                  result: result,
                  currentSelectedRecordType: 'Medical Records',
                  onSwitchCategory: (val) {
                    switchedTo = val;
                  },
                  onRetry: () {},
                  onDismissSuggestion: () {
                    dismissed = true;
                  },
                );
              },
            ),
          ),
        );

        expect(find.text('Suggested category: Lab'), findsOneWidget);
        expect(find.text('Switch'), findsOneWidget);

        // Tap Switch
        await tester.tap(find.text('Switch'));
        await tester.pump();
        expect(switchedTo, 'Lab');

        // Tap Dismiss (close icon)
        await tester.tap(find.byIcon(Icons.close));
        await tester.pump();
        expect(dismissed, isTrue);
      },
    );

    testWidgets(
      'hides category suggestion when isCategorySuggestionDismissed is true',
      (tester) async {
        final result = DocumentAnalysisResult(
          status: AnalysisStatus.completed,
          rawText: 'Lab blood test',
          classification: const DocumentClassification(
            category: 'Lab',
            mappedRecordType: 'Lab',
            confidence: ConfidenceLevel.high,
          ),
          metadata: const ExtractedMetadata(),
        );

        await tester.pumpWidget(
          _wrapWithLocalization(
            DocumentIntelligenceCard(
              result: result,
              currentSelectedRecordType: 'Medical Records',
              isCategorySuggestionDismissed: true,
              onSwitchCategory: (_) {},
              onRetry: () {},
              onDismissSuggestion: () {},
            ),
          ),
        );

        expect(find.text('Suggested category: Lab'), findsNothing);
        expect(find.text('Switch'), findsNothing);
      },
    );

    testWidgets('displays patient mismatch advisory banner when detected', (
      tester,
    ) async {
      final mismatchResult = DocumentAnalysisResult(
        status: AnalysisStatus.completed,
        rawText: 'Patient Name: Anita Sharma',
        classification: const DocumentClassification(
          category: 'Prescription',
          mappedRecordType: 'Medical Records',
          confidence: ConfidenceLevel.high,
        ),
        metadata: const ExtractedMetadata(detectedPatientName: 'Anita Sharma'),
        patientNameMismatch: true,
        detectedMismatchName: 'Anita Sharma',
      );

      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: mismatchResult,
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () {},
            onDismissSuggestion: () {},
          ),
        ),
      );

      expect(
        find.text("Document indicates patient name 'Anita Sharma'"),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });
  });

  group('DocumentIntelligenceCard Localization Parity', () {
    final sampleResult = DocumentAnalysisResult(
      status: AnalysisStatus.completed,
      rawText: 'Sample',
      classification: const DocumentClassification(
        category: 'Lab',
        mappedRecordType: 'Lab',
        confidence: ConfidenceLevel.high,
      ),
      metadata: ExtractedMetadata(
        suggestedTitle: 'Lab Report',
        formattedDate: '10/05/2024',
        providerName: 'Apollo',
        doctorName: 'Dr. Shah',
      ),
    );

    testWidgets('renders Gujarati strings properly', (tester) async {
      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: sampleResult,
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () {},
            onDismissSuggestion: () {},
          ),
          locale: const Locale('gu'),
        ),
      );

      expect(find.text('દસ્તાવેજ બુદ્ધિશાળી વિશ્લેષણ'), findsOneWidget);
      expect(
        find.text('સાચવતા પહેલા નીચેના સૂચનોની સમીક્ષા કરો'),
        findsOneWidget,
      );
      expect(find.text('ઉચ્ચ ચોકસાઈ'), findsOneWidget);
      expect(find.text('બદલો'), findsOneWidget); // Switch
    });

    testWidgets('renders Hindi strings properly', (tester) async {
      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentIntelligenceCard(
            result: sampleResult,
            currentSelectedRecordType: 'Medical Records',
            onSwitchCategory: (_) {},
            onRetry: () {},
            onDismissSuggestion: () {},
          ),
          locale: const Locale('hi'),
        ),
      );

      expect(find.text('दस्तावेज़ विश्लेषण'), findsOneWidget);
      expect(
        find.text('सहेजने से पहले नीचे दिए गए सुझावों की समीक्षा करें'),
        findsOneWidget,
      );
      expect(find.text('उच्च सटीकता'), findsOneWidget);
      expect(find.text('बदलें'), findsOneWidget); // Switch
    });
  });

  group('AddRecordScreen Document Intelligence Integration', () {
    late FakeRecordsRepository fakeRecordsRepo;
    late FakeProfileRepository fakeProfileRepo;

    setUp(() {
      fakeProfileRepo = FakeProfileRepository(
        initialProfile: UserProfile.empty().copyWith(name: 'Ramesh Patel'),
      );
      ProfileController.resetForTesting(repository: fakeProfileRepo);

      fakeRecordsRepo = FakeRecordsRepository();
      RecordsController.resetForTesting(repository: fakeRecordsRepo);

      final sampleText = '''
Apollo Hospitals
Prescription
Dr. K. Sharma
Date: 15/03/2024
Patient Name: Ramesh Patel
Paracetamol 650mg
''';
      final mockOcr = MockOcrEngine(defaultResponse: sampleText);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);
    });

    testWidgets('attaching document triggers analysis and pre-fills form', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final testFile = AppPlatformFile(
        name: 'prescription.jpg',
        size: 2048,
        bytes: Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x00,
          0x10,
          0x4A,
          0x46,
        ]),
      );

      await tester.pumpWidget(
        _wrapWithLocalization(AddRecordScreen(initialFile: testFile)),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Confirm DocumentIntelligenceCard appears
      expect(find.byType(DocumentIntelligenceCard), findsOneWidget);
      expect(find.text('Document Intelligence'), findsOneWidget);

      // Confirm extracted chips
      expect(find.text('Apollo Hospitals - Prescription'), findsOneWidget);
      expect(find.text('15/03/2024'), findsOneWidget);
      expect(find.text('Dr. K. Sharma'), findsOneWidget);
      expect(find.text('Apollo Hospitals'), findsOneWidget);
    });
  });
}
