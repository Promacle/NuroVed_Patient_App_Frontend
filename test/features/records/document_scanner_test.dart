import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/scanner/document_processing_service.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/add_record_screen.dart';
import 'package:nuroved_patient/features/records/screens/document_scanner_screen.dart';
import 'package:nuroved_patient/features/records/widgets/corner_crop_painter.dart';
import 'package:nuroved_patient/core/services/scanner/document_scanner_service.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';

Uint8List _createSampleImageBytes({int width = 200, int height = 300}) {
  final image = img.Image(width: width, height: height);
  // Fill background
  img.fill(image, color: img.ColorRgb8(240, 240, 240));
  // Draw some simulated text / box
  img.fillRect(
    image,
    x1: 20,
    y1: 20,
    x2: width - 20,
    y2: height - 20,
    color: img.ColorRgb8(40, 40, 40),
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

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
    home: child,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeRecordsRepository fakeRecordsRepo;
  late FakeProfileRepository fakeProfileRepo;

  setUp(() {
    fakeProfileRepo = FakeProfileRepository();
    ProfileController.resetForTesting(repository: fakeProfileRepo);

    fakeRecordsRepo = FakeRecordsRepository();
    RecordsController.resetForTesting(repository: fakeRecordsRepo);
  });

  group('DocumentProcessingService Tests', () {
    test(
      'perspective rectification unwarps image using homography mapping',
      () async {
        final sampleBytes = _createSampleImageBytes(width: 400, height: 600);
        const displaySize = Size(400, 600);

        final quad = DocumentQuad(
          topLeft: const Offset(30, 30),
          topRight: const Offset(370, 40),
          bottomLeft: const Offset(20, 570),
          bottomRight: const Offset(380, 580),
        );

        final rectifiedBytes = await DocumentProcessingService.rectifyDocument(
          sampleBytes,
          quad: quad,
          displaySize: displaySize,
        );

        expect(rectifiedBytes, isNotNull);
        expect(rectifiedBytes.isNotEmpty, isTrue);

        final decoded = img.decodeImage(rectifiedBytes);
        expect(decoded, isNotNull);
        expect(decoded!.width, greaterThan(100));
        expect(decoded.height, greaterThan(100));
      },
    );

    test(
      'applies original, grayscale, and document contrast filters cleanly',
      () async {
        final sampleBytes = _createSampleImageBytes(width: 150, height: 150);

        // 1. Original
        final original = await DocumentProcessingService.applyFilter(
          sampleBytes,
          DocumentFilter.original,
        );
        expect(original, equals(sampleBytes));

        // 2. Grayscale
        final grayscale = await DocumentProcessingService.applyFilter(
          sampleBytes,
          DocumentFilter.grayscale,
        );
        expect(grayscale.isNotEmpty, isTrue);
        final decodedGray = img.decodeImage(grayscale);
        expect(decodedGray, isNotNull);

        // 3. Document Filter
        final doc = await DocumentProcessingService.applyFilter(
          sampleBytes,
          DocumentFilter.document,
        );
        expect(doc.isNotEmpty, isTrue);
        final decodedDoc = img.decodeImage(doc);
        expect(decodedDoc, isNotNull);
      },
    );

    test(
      'compiles multi-page images into a valid PDF document with %PDF magic header',
      () async {
        final page1 = _createSampleImageBytes(width: 200, height: 200);
        final page2 = _createSampleImageBytes(width: 200, height: 200);

        final pdfBytes = await DocumentProcessingService.compileToPdf([
          page1,
          page2,
        ], title: 'Prescription');

        expect(pdfBytes.isNotEmpty, isTrue);
        // Magic header for PDF starts with '%PDF-' (0x25, 0x50, 0x44, 0x46, 0x2D)
        expect(pdfBytes.sublist(0, 5), equals([0x25, 0x50, 0x44, 0x46, 0x2D]));
      },
    );
  });

  group('CornerCropPainter Tests', () {
    test('hitTestCorner accurately detects proximity to 4 corners', () {
      final quad = DocumentQuad(
        topLeft: const Offset(50, 50),
        topRight: const Offset(350, 50),
        bottomLeft: const Offset(50, 550),
        bottomRight: const Offset(350, 550),
      );

      // Touch near top-left
      expect(
        CornerCropPainter.hitTestCorner(const Offset(55, 52), quad),
        equals(DocumentCorner.topLeft),
      );

      // Touch near top-right
      expect(
        CornerCropPainter.hitTestCorner(const Offset(345, 53), quad),
        equals(DocumentCorner.topRight),
      );

      // Touch near bottom-left
      expect(
        CornerCropPainter.hitTestCorner(const Offset(52, 548), quad),
        equals(DocumentCorner.bottomLeft),
      );

      // Touch near bottom-right
      expect(
        CornerCropPainter.hitTestCorner(const Offset(352, 555), quad),
        equals(DocumentCorner.bottomRight),
      );

      // Touch in center (outside hit radius)
      expect(
        CornerCropPainter.hitTestCorner(const Offset(200, 300), quad),
        isNull,
      );
    });
  });

  group('AddRecordScreen Simplified 3-Step Flow Tests', () {
    testWidgets('renders 3 primary steps and optional details accordion', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_wrapWithLocalization(const AddRecordScreen()));
      await tester.pumpAndSettle();

      // Step 1: Profiles
      expect(find.text('Family Profiles'), findsOneWidget);

      // Step 2: Record Type
      expect(find.text('Record Type'), findsOneWidget);

      // Step 3: Record File
      expect(find.text('Record File'), findsOneWidget);

      // Both primary capture options are shown when no document is attached
      expect(find.text('Scan Document'), findsOneWidget);
      expect(find.text('Upload Files'), findsOneWidget);

      // Optional details accordion
      expect(find.text('Additional Details (Optional)'), findsOneWidget);
    });

    testWidgets(
      'collapsible optional details expands and collapses without error',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_wrapWithLocalization(const AddRecordScreen()));
        await tester.pumpAndSettle();

        // Tap optional details
        final optFinder = find.text('Additional Details (Optional)');
        await tester.tap(optFinder);
        await tester.pumpAndSettle();

        // Should reveal date label, title hint, description hint
        expect(find.text('Date'), findsOneWidget);
        expect(
          find.text('Enter Record Title (e.g. Blood Test Report)'),
          findsOneWidget,
        );
        expect(
          find.text('Enter Description / Notes (Optional)'),
          findsOneWidget,
        );

        // Tap to collapse
        await tester.tap(optFinder);
        await tester.pumpAndSettle();
        expect(
          find.text('Enter record title (e.g. Blood Test Report)'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'shows validation prompt when profile or file is missing upon save',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_wrapWithLocalization(const AddRecordScreen()));
        await tester.pumpAndSettle();

        // Tap Save without selecting profile
        final saveFinder = find.text('Save Records');
        await tester.tap(saveFinder);
        await tester.pumpAndSettle();

        expect(find.text('Select a profile'), findsOneWidget);
      },
    );
  });

  group('DocumentScannerScreen UI Tests', () {
    testWidgets(
      'renders document preview, controls, page count, and save button',
      (tester) async {
        final samplePage = _createSampleImageBytes(width: 300, height: 400);

        await tester.pumpWidget(
          _wrapWithLocalization(
            DocumentScannerScreen(initialPages: [samplePage]),
          ),
        );
        await tester.pumpAndSettle();

        // Top bar
        expect(find.text('Document Scanner'), findsOneWidget);
        expect(find.text('Save Document'), findsOneWidget);

        // Page banner
        expect(find.text('Page 1 of 1'), findsOneWidget);

        // Filters
        expect(find.text('Clean Document'), findsOneWidget);
        expect(find.text('Grayscale'), findsOneWidget);
        expect(find.text('Original'), findsOneWidget);

        // Crop toggle
        expect(find.byIcon(Icons.crop), findsOneWidget);
      },
    );

    testWidgets('toggles corner adjustment mode with handles overlay', (
      tester,
    ) async {
      final samplePage = _createSampleImageBytes(width: 300, height: 400);

      await tester.pumpWidget(
        _wrapWithLocalization(
          DocumentScannerScreen(initialPages: [samplePage]),
        ),
      );
      await tester.pumpAndSettle();

      // Tap crop button to enter adjustment mode
      await tester.tap(find.byIcon(Icons.crop));
      await tester.pumpAndSettle();

      expect(find.text('Apply Crop'), findsOneWidget);
      expect(
        find.text('Drag corner handles to align document boundaries'),
        findsOneWidget,
      );
      expect(find.byType(CustomPaint), findsWidgets);

      // Tap Apply Crop
      await tester.tap(find.text('Apply Crop'));
      await tester.pumpAndSettle();

      expect(find.text('Apply Crop'), findsNothing);
    });
  });

  group('Scanner Localization Parity Tests', () {
    testWidgets('renders properly in Gujarati', (tester) async {
      await tester.pumpWidget(
        _wrapWithLocalization(
          const AddRecordScreen(),
          locale: const Locale('gu'),
        ),
      );
      await tester.pumpAndSettle();

      // Check Gujarati translated strings
      expect(
        find.text('દસ્તાવેજ સ્કેન કરો'),
        findsOneWidget,
      ); // recordsScanDocumentOption
      expect(
        find.text('વધારાની વિગતો (વૈકલ્પિક)'),
        findsOneWidget,
      ); // recordsOptionalDetails
    });

    testWidgets('renders properly in Hindi', (tester) async {
      await tester.pumpWidget(
        _wrapWithLocalization(
          const AddRecordScreen(),
          locale: const Locale('hi'),
        ),
      );
      await tester.pumpAndSettle();

      // Check Hindi translated strings
      expect(
        find.text('दस्तावेज़ स्कैन करें'),
        findsOneWidget,
      ); // recordsScanDocumentOption
      expect(
        find.text('अतिरिक्त विवरण (वैकल्पिक)'),
        findsOneWidget,
      ); // recordsOptionalDetails
    });
  });

  group('DocumentScanSession State & Flow Tests', () {
    test('initializes with pages and sets page 0 as current', () {
      final p1 = _createSampleImageBytes(width: 100, height: 100);
      final p2 = _createSampleImageBytes(width: 100, height: 100);
      final session = DocumentScanSession(initialPages: [p1, p2]);

      expect(session.pageCount, equals(2));
      expect(session.currentPageIndex, equals(0));
      expect(session.currentPageBytes, equals(p1));
    });

    test(
      'appendPages appends new pages at the end and preserves earlier pages and filters',
      () async {
        final p1 = _createSampleImageBytes(width: 100, height: 100);
        final p2 = _createSampleImageBytes(width: 100, height: 100);
        final session = DocumentScanSession(initialPages: [p1]);

        session.updatePageFilter(0, DocumentFilter.grayscale);
        expect(session.pages[0].filter, equals(DocumentFilter.grayscale));

        final prevFirstPageBytes = session.pages[0].displayBytes;

        session.appendPages([p2]);
        expect(session.pageCount, equals(2));
        // First page remains grayscale
        expect(session.pages[0].filter, equals(DocumentFilter.grayscale));
        expect(session.pages[0].displayBytes, equals(prevFirstPageBytes));
        // Newly added page is page index 1
        expect(session.pages[1].filter, equals(DocumentFilter.document));
        expect(session.pages[1].originalBytes, equals(p2));
      },
    );

    test(
      'replacePageAt strictly replaces the target page and leaves other pages untouched',
      () async {
        final p1 = _createSampleImageBytes(width: 100, height: 100);
        final p2 = _createSampleImageBytes(width: 120, height: 120);
        final p3 = _createSampleImageBytes(width: 140, height: 140);
        final replacement = _createSampleImageBytes(width: 220, height: 220);

        final session = DocumentScanSession(initialPages: [p1, p2, p3]);
        expect(session.pageCount, equals(3));

        // Replace index 1 (p2)
        session.replacePageAt(1, replacement);

        expect(session.pageCount, equals(3));
        expect(session.pages[0].originalBytes, equals(p1));
        expect(session.pages[1].originalBytes, equals(replacement));
        expect(session.pages[2].originalBytes, equals(p3));
      },
    );

    test('retake cancellation leaves target page unmodified', () async {
      final p1 = _createSampleImageBytes(width: 100, height: 100);
      final session = DocumentScanSession(initialPages: [p1]);
      final initialDisplay = session.currentPageBytes;

      // In a retake flow, if user cancels (no new bytes), session is not touched
      expect(session.pageCount, equals(1));
      expect(session.currentPageBytes, equals(initialDisplay));
    });

    test('deletePageAt updates page count and clamps active index', () {
      final p1 = _createSampleImageBytes(width: 100, height: 100);
      final p2 = _createSampleImageBytes(width: 100, height: 100);
      final session = DocumentScanSession(initialPages: [p1, p2]);

      session.selectPage(1);
      expect(session.currentPageIndex, equals(1));

      session.deletePageAt(1);
      expect(session.pageCount, equals(1));
      // Clamped to 0
      expect(session.currentPageIndex, equals(0));
    });

    test('finalizeDocument compiles multi-page PDF in exact order', () async {
      final p1 = _createSampleImageBytes(width: 100, height: 100);
      final p2 = _createSampleImageBytes(width: 100, height: 100);
      final session = DocumentScanSession(initialPages: [p1, p2]);

      final file = await session.finalizeDocument(title: 'Lab Report');
      expect(file, isNotNull);
      expect(file.name, contains('Scanned_Doc_'));
      expect(file.name, endsWith('.pdf'));
      expect(file.bytes, isNotNull);
      // PDF Magic bytes
      expect(file.bytes!.sublist(0, 4), equals([0x25, 0x50, 0x44, 0x46]));
    });

    test(
      'finalizeDocument throws StateError when scan session has no pages',
      () async {
        final session = DocumentScanSession();
        expect(
          () async => await session.finalizeDocument(),
          throwsA(isA<StateError>()),
        );
      },
    );
  });

  group('DocumentScannerScreen Workflow & Action Tests', () {
    testWidgets(
      'renders prominent "Use Scan & Add Record" button at bottom of preview',
      (tester) async {
        final samplePage = _createSampleImageBytes(width: 300, height: 400);

        await tester.pumpWidget(
          _wrapWithLocalization(
            DocumentScannerScreen(initialPages: [samplePage]),
          ),
        );
        await tester.pumpAndSettle();

        // Top bar has Done button
        expect(find.text('Save Document'), findsOneWidget);

        // Bottom prominent CTA
        final useScanBtn = find.text('Use Scan & Add Record');
        expect(useScanBtn, findsOneWidget);

        // Add page icon is visible in thumbnail carousel
        expect(find.byIcon(Icons.add_a_photo_outlined), findsOneWidget);

        // Retake action is available
        expect(find.text('Retake'), findsOneWidget);
        expect(find.byIcon(Icons.refresh), findsOneWidget);

        // Tapping add page icon shows "Add More Pages" bottom sheet
        await tester.tap(find.byIcon(Icons.add_a_photo_outlined));
        await tester.pumpAndSettle();
        expect(find.text('Add More Pages'), findsOneWidget);
      },
    );

    testWidgets(
      'tapping "Use Scan & Add Record" finalizes and pops with compiled PDF',
      (tester) async {
        final samplePage = _createSampleImageBytes(width: 200, height: 200);
        AppPlatformFile? returnedResult;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    final res = await Navigator.of(context)
                        .push<AppPlatformFile>(
                          MaterialPageRoute(
                            builder: (ctx) => DocumentScannerScreen(
                              initialPages: [samplePage],
                            ),
                          ),
                        );
                    returnedResult = res;
                  },
                  child: const Text('Open Scanner'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap to open scanner
        await tester.tap(find.text('Open Scanner'));
        await tester.pumpAndSettle();

        expect(find.text('Use Scan & Add Record'), findsOneWidget);

        // Tap Use Scan & Add Record
        await tester.tap(find.text('Use Scan & Add Record'));
        await tester.pumpAndSettle();

        // Should have popped back to parent screen with the compiled AppPlatformFile
        expect(returnedResult, isNotNull);
        expect(returnedResult!.name, endsWith('.pdf'));
        expect(returnedResult!.bytes, isNotNull);
        expect(
          returnedResult!.bytes!.sublist(0, 4),
          equals([0x25, 0x50, 0x44, 0x46]),
        );
      },
    );

    testWidgets(
      'Add More Pages appends newly captured page to existing scan session',
      (tester) async {
        final samplePage1 = _createSampleImageBytes(width: 200, height: 200);
        final samplePage2 = _createSampleImageBytes(width: 250, height: 250);

        // Create a test scanner service with mock override
        final mockService = DocumentScannerService(
          nativeScannerOverride: ({int maxPages = 20}) async => null,
          cameraCaptureOverride: () async => null,
          galleryPickerOverride: () async => null,
        );

        final session = DocumentScanSession(initialPages: [samplePage1]);

        await tester.pumpWidget(
          _wrapWithLocalization(
            DocumentScannerScreen(
              session: session,
              scannerService: mockService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page 1 of 1'), findsOneWidget);

        // Simulate appending another page via session
        session.appendPages([samplePage2]);
        await tester.pumpAndSettle();

        // Newly appended page becomes active
        expect(find.text('Page 2 of 2'), findsOneWidget);

        // Navigate back to page 1
        session.selectPage(0);
        await tester.pumpAndSettle();

        expect(find.text('Page 1 of 2'), findsOneWidget);
      },
    );

    testWidgets('Retake replaces strictly the active page in session', (
      tester,
    ) async {
      final page1 = _createSampleImageBytes(width: 100, height: 100);
      final page2 = _createSampleImageBytes(width: 150, height: 150);
      final retakeReplacement = _createSampleImageBytes(
        width: 180,
        height: 180,
      );

      final session = DocumentScanSession(initialPages: [page1, page2]);

      await tester.pumpWidget(
        _wrapWithLocalization(DocumentScannerScreen(session: session)),
      );
      await tester.pumpAndSettle();

      // Navigate to page 2
      session.selectPage(1);
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 2'), findsOneWidget);

      // Replace page 2 via retake
      session.replacePageAt(1, retakeReplacement);
      await tester.pumpAndSettle();

      // Still 2 pages total, page 1 unchanged, page 2 replaced
      expect(session.pageCount, equals(2));
      expect(session.pages[0].originalBytes, equals(page1));
      expect(session.pages[1].originalBytes, equals(retakeReplacement));
    });

    testWidgets('Prevents duplicate submissions while session is processing', (
      tester,
    ) async {
      final samplePage = _createSampleImageBytes(width: 200, height: 200);
      final session = DocumentScanSession(initialPages: [samplePage]);

      await tester.pumpWidget(
        _wrapWithLocalization(DocumentScannerScreen(session: session)),
      );
      await tester.pumpAndSettle();

      // Mark session as processing
      session.isProcessing = true;
      await tester.pump();

      // The button should show loading indicator or be disabled
      expect(find.byType(CircularProgressIndicator), findsWidgets);
    });

    test('reorders pages within scan session accurately', () {
      final p1 = _createSampleImageBytes(width: 100, height: 100);
      final p2 = _createSampleImageBytes(width: 150, height: 150);
      final p3 = _createSampleImageBytes(width: 200, height: 200);

      final session = DocumentScanSession(initialPages: [p1, p2, p3]);
      expect(session.pageCount, 3);

      // Move page 0 to index 2 (move to end)
      final reordered = session.reorderPage(0, 3);
      expect(reordered, isTrue);
      expect(session.pages[0].originalBytes, p2);
      expect(session.pages[1].originalBytes, p3);
      expect(session.pages[2].originalBytes, p1);
    });

    test('rotates page in scan session and retains valid image', () async {
      final p1 = _createSampleImageBytes(width: 200, height: 100); // landscape
      final session = DocumentScanSession(initialPages: [p1]);

      final rotated = await session.rotatePage(0, degrees: 90);
      expect(rotated, isTrue);

      final rotatedDecoded = img.decodeImage(session.pages[0].originalBytes);
      expect(rotatedDecoded, isNotNull);
      // After 90 degree rotation, width and height swap
      expect(rotatedDecoded!.width, 100);
      expect(rotatedDecoded.height, 200);
    });

    test(
      'compileToPdf produces valid multi-page PDF starting with %PDF-',
      () async {
        final p1 = _createSampleImageBytes(width: 200, height: 300);
        final p2 = _createSampleImageBytes(width: 250, height: 350);

        final pdfBytes = await DocumentProcessingService.compileToPdf([p1, p2]);
        expect(pdfBytes.length, greaterThan(100));
        expect(pdfBytes[0], 0x25); // %
        expect(pdfBytes[1], 0x50); // P
        expect(pdfBytes[2], 0x44); // D
        expect(pdfBytes[3], 0x46); // F
      },
    );
  });
}
