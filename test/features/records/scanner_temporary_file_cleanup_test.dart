import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/scanner/document_scanner_service.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/add_record_screen.dart';
import 'package:nuroved_patient/features/records/screens/document_scanner_screen.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

Uint8List _createSampleImageBytes({int width = 200, int height = 300}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(240, 240, 240));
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

Widget _wrapWithLocalization(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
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

  group('SEC-05 Phase 1: Native Scan & Camera Cleanup Unit Tests', () {
    test('1. Native scan files are deleted after successful byte extraction', () async {
      final tempDir = Directory.systemTemp.createTempSync('sec05_test_native_success_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final sampleBytes = _createSampleImageBytes();
      final tempFile = File('${tempDir.path}/scan1.jpg');
      tempFile.writeAsBytesSync(sampleBytes);
      expect(tempFile.existsSync(), isTrue);

      final service = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => [tempFile.path],
      );

      final result = await service.captureDocumentPages();

      expect(result, isNotNull);
      expect(result!.length, 1);
      expect(result.first, sampleBytes);
      expect(tempFile.existsSync(), isFalse,
          reason: 'Native scan file must be deleted immediately after bytes are extracted into memory');
    });

    test('2. Native scan files are deleted if reading fails', () async {
      final tempDir = Directory.systemTemp.createTempSync('sec05_test_native_fail_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final tempFile = File('${tempDir.path}/unreadable.jpg');
      tempFile.writeAsBytesSync([1, 2, 3]);

      if (!Platform.isWindows) {
        Process.runSync('chmod', ['000', tempFile.path]);
      }

      final service = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => [tempFile.path],
        cameraCaptureOverride: () async => null,
      );

      final result = await service.captureDocumentPages();

      expect(result, isNull);
      expect(tempFile.existsSync(), isFalse,
          reason: 'Native scan file must be cleaned up in finally even if byte read fails');
    });

    test('3. Camera temporary files are deleted after successful byte extraction', () async {
      final tempDir = Directory.systemTemp.createTempSync('sec05_test_cam_success_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final sampleBytes = _createSampleImageBytes();
      final cameraFile = File('${tempDir.path}/camera_photo.jpg');
      cameraFile.writeAsBytesSync(sampleBytes);
      expect(cameraFile.existsSync(), isTrue);

      final service = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => null,
        cameraCaptureOverride: () async => cameraFile.path,
      );

      final result = await service.captureDocumentPages();

      expect(result, isNotNull);
      expect(result!.length, 1);
      expect(result.first, sampleBytes);
      expect(cameraFile.existsSync(), isFalse,
          reason: 'Camera temporary file must be deleted immediately after bytes are read');
    });

    test('4. Camera temporary files are deleted after a read failure', () async {
      final tempDir = Directory.systemTemp.createTempSync('sec05_test_cam_fail_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final cameraFile = File('${tempDir.path}/camera_unreadable.jpg');
      cameraFile.writeAsBytesSync([1, 2, 3]);

      if (!Platform.isWindows) {
        Process.runSync('chmod', ['000', cameraFile.path]);
      }

      final service = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => null,
        cameraCaptureOverride: () async => cameraFile.path,
      );

      final result = await service.captureDocumentPages();

      expect(result, isNull);
      expect(cameraFile.existsSync(), isFalse,
          reason: 'Camera temporary file must be cleaned up in finally even if byte read fails');
    });
  });

  group('SEC-05 Phase 1: AddRecordScreen & DocumentScannerScreen Flow Tests', () {
    testWidgets('5. Initial native paths remain available while DocumentScannerScreen loads them', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('sec05_test_initial_load_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final sampleBytes = _createSampleImageBytes();
      final tempFile = File('${tempDir.path}/page1.jpg');
      tempFile.writeAsBytesSync(sampleBytes);

      await tester.pumpWidget(_wrapWithLocalization(
        DocumentScannerScreen(initialPagePaths: [tempFile.path]),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // Screen is active and displaying the document
      expect(find.byType(DocumentScannerScreen), findsOneWidget);
      expect(tempFile.existsSync(), isTrue,
          reason: 'File must remain intact on disk while DocumentScannerScreen is actively displaying it');
    });

    testWidgets('6. All original paths are cleaned up after successful scanner completion', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final tempDir = Directory.systemTemp.createTempSync('sec05_test_save_complete_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final sampleBytes = _createSampleImageBytes();
      final tempFile = File('${tempDir.path}/scanned_page.jpg');
      tempFile.writeAsBytesSync(sampleBytes);

      final scannerService = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => [tempFile.path],
      );

      await tester.pumpWidget(_wrapWithLocalization(
        AddRecordScreen(scannerService: scannerService),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Tap "Scan Document"
      await tester.tap(find.text('Scan Document'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify DocumentScannerScreen opened and file exists
      expect(find.byType(DocumentScannerScreen), findsOneWidget);
      expect(tempFile.existsSync(), isTrue);

      // Simulate successful scanner completion (route pops with compiled platform file)
      final dummyPdf = AppPlatformFile(
        name: 'scanned_doc.pdf',
        bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D]), // %PDF-
        size: 5,
      );
      Navigator.of(tester.element(find.byType(DocumentScannerScreen))).pop(dummyPdf);
      await tester.pumpAndSettle();

      // Returned to AddRecordScreen
      expect(find.byType(DocumentScannerScreen), findsNothing);
      expect(find.byType(AddRecordScreen), findsOneWidget);
      expect(tempFile.existsSync(), isFalse,
          reason: 'All temporary scan files must be deleted when scanner successfully completes');
    });

    testWidgets('7. All original paths are cleaned up after cancellation or Back navigation', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final tempDir = Directory.systemTemp.createTempSync('sec05_test_cancel_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final sampleBytes = _createSampleImageBytes();
      final tempFile = File('${tempDir.path}/cancel_page.jpg');
      tempFile.writeAsBytesSync(sampleBytes);

      final scannerService = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => [tempFile.path],
      );

      await tester.pumpWidget(_wrapWithLocalization(
        AddRecordScreen(scannerService: scannerService),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Tap "Scan Document"
      await tester.tap(find.text('Scan Document'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      // Tap Close icon in DocumentScannerScreen AppBar
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      expect(find.byType(DocumentScannerScreen), findsNothing);
      expect(find.byType(AddRecordScreen), findsOneWidget);
      expect(tempFile.existsSync(), isFalse,
          reason: 'All temporary scan files must be deleted when scanner is cancelled or dismissed');
    });

    testWidgets('8. Cleanup still occurs if scanner navigation or loading throws an exception', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final tempDir = Directory.systemTemp.createTempSync('sec05_test_exception_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final tempFile1 = File('${tempDir.path}/err1.jpg');
      final tempFile2 = File('${tempDir.path}/err2.jpg');
      tempFile1.writeAsBytesSync([1, 2, 3]);
      tempFile2.writeAsBytesSync([4, 5, 6]);

      final scannerService = DocumentScannerService(
        nativeScannerOverride: ({int maxPages = 20}) async => [tempFile1.path, tempFile2.path],
      );

      await tester.pumpWidget(_wrapWithLocalization(
        AddRecordScreen(scannerService: scannerService),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Trigger document scan
      await tester.tap(find.text('Scan Document'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      // Pop / exit the scanner screen
      if (find.byIcon(Icons.close).evaluate().isNotEmpty) {
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
      }

      expect(tempFile1.existsSync(), isFalse,
          reason: 'File 1 must be cleaned up in finally block regardless of errors');
      expect(tempFile2.existsSync(), isFalse,
          reason: 'File 2 must be cleaned up in finally block regardless of errors');
    });
  });
}
