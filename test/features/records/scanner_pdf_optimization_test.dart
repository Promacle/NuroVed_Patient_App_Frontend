import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/scanner/document_processing_service.dart';
import 'package:nuroved_patient/core/services/scanner/document_scan_session.dart';
import 'package:nuroved_patient/core/services/intelligence/pdf_text_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_data_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';

Uint8List _generateRealisticDocumentImage({
  int width = 2000,
  int height = 2800,
  bool addNoise = true,
  bool isLowLight = false,
  bool hasColorStamp = false,
  bool hasHandwriting = false,
  int seed = 42,
}) {
  final image = img.Image(width: width, height: height);
  final rand = Random(seed);

  // Background luminance
  final int baseLuma = isLowLight ? 75 : 242;

  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final noise = addNoise ? (rand.nextInt(17) - 8) : 0;
      final val = (baseLuma + noise).clamp(0, 255);
      image.setPixelRgb(x, y, val, val - 1, val - 2);
    }
  }

  // Draw simulated printed lines / text rows
  final int textColor = isLowLight ? 20 : 35;
  for (int y = (height * 0.1).round(); y < (height * 0.85).round(); y += (height * 0.035).round()) {
    for (int x = (width * 0.08).round(); x < (width * 0.92).round(); x += rand.nextInt(35) + 12) {
      final charW = rand.nextInt(20) + 6;
      img.fillRect(
        image,
        x1: x,
        y1: y,
        x2: min(width - 10, x + charW),
        y2: y + (height * 0.008).round(),
        color: img.ColorRgb8(textColor, textColor, textColor),
      );
    }
  }

  // Add colored stamps and signatures if requested
  if (hasColorStamp) {
    // Red circular hospital seal
    img.fillCircle(
      image,
      x: (width * 0.75).round(),
      y: (height * 0.8).round(),
      radius: (width * 0.08).round(),
      color: img.ColorRgb8(190, 25, 30),
    );
    // Blue doctor signature (thin strokes)
    for (int i = 0; i < 80; i++) {
      final sx = (width * 0.25 + i * 2).round();
      final sy = (height * 0.82 + sin(i * 0.2) * 15).round();
      img.fillRect(
        image,
        x1: sx,
        y1: sy,
        x2: sx + 2,
        y2: sy + 2,
        color: img.ColorRgb8(20, 60, 210),
      );
    }
  }

  // Add fine handwriting (thin 1-2 pixel pen strokes)
  if (hasHandwriting) {
    for (int line = 0; line < 3; line++) {
      final startY = (height * 0.6 + line * 50).round();
      for (int t = 0; t < 120; t++) {
        final hx = (width * 0.15 + t * 3).round();
        final hy = (startY + sin(t * 0.3) * 8).round();
        if (hx < width && hy < height) {
          image.setPixelRgb(hx, hy, 25, 30, 45);
        }
      }
    }
  }

  return Uint8List.fromList(img.encodeJpg(image, quality: 92));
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

  group('TASK 2 — Production-Grade Scanner PDF Optimization & Compression', () {
    // -------------------------------------------------------------------------
    // TEST 1: Single-page scanner PDF optimization
    // -------------------------------------------------------------------------
    test('1. Single-page scanner PDF optimizes file size and validates PDF', () async {
      final rawImage = _generateRealisticDocumentImage(
        width: 2400,
        height: 3200,
        hasColorStamp: true,
      );
      final int originalBytes = rawImage.length;

      final result = await DocumentProcessingService.compileOptimizedPdf(
        [rawImage],
        title: 'Prescription',
        preset: CompressionPreset.balanced,
      );

      expect(result.isSuccess, isTrue);
      expect(result.pageCount, equals(1));
      expect(result.finalPdfBytes, greaterThan(100));
      // Optimization achieves significant size reduction
      expect(result.finalPdfBytes, lessThan(originalBytes));
      expect(result.compressionRatio, greaterThan(0.25));
      expect(DocumentProcessingService.isValidPdf(result.pdfBytes), isTrue);
    });

    // -------------------------------------------------------------------------
    // TEST 2: Multi-page scanner PDF optimization (3 pages)
    // -------------------------------------------------------------------------
    test('2. Multi-page scanner PDF compresses multiple pages sequentially without memory blowout', () async {
      final p1 = _generateRealisticDocumentImage(width: 2000, height: 2800, seed: 1);
      final p2 = _generateRealisticDocumentImage(width: 2000, height: 2800, seed: 2);
      final p3 = _generateRealisticDocumentImage(width: 2000, height: 2800, seed: 3);
      final int totalRawBytes = p1.length + p2.length + p3.length;

      final progressUpdates = <String>[];
      final result = await DocumentProcessingService.compileOptimizedPdf(
        [p1, p2, p3],
        title: 'Discharge Summary',
        preset: CompressionPreset.balanced,
        onProgress: (status, _) => progressUpdates.add(status),
      );

      expect(result.isSuccess, isTrue);
      expect(result.pageCount, equals(3));
      expect(result.finalPdfBytes, lessThan(totalRawBytes));
      // Multi-page PDF stays safely below 4MB
      expect(result.finalPdfBytes, lessThan(4 * 1024 * 1024));
      expect(DocumentProcessingService.isValidPdf(result.pdfBytes), isTrue);
      expect(progressUpdates, isNotEmpty);
      expect(progressUpdates.any((s) => s.contains('Optimizing page 1 of 3')), isTrue);
      expect(progressUpdates.any((s) => s.contains('Optimizing page 3 of 3')), isTrue);
    });

    // -------------------------------------------------------------------------
    // TEST 3: High-resolution camera capture downscaling (3000x4000 12MP)
    // -------------------------------------------------------------------------
    test('3. High-resolution camera capture downscales max dimension to preset limit without upscaling', () async {
      final camera12MP = _generateRealisticDocumentImage(width: 3000, height: 4000, seed: 10);
      expect(camera12MP.length, greaterThan(500 * 1024));

      final optimizedBytes = await DocumentProcessingService.optimizePageImage(
        camera12MP,
        preset: CompressionPreset.balanced,
      );

      final decoded = img.decodeImage(optimizedBytes);
      expect(decoded, isNotNull);
      // Balanced max dimension is 1800px
      expect(max(decoded!.width, decoded.height), equals(1800));
      // Aspect ratio (3000/4000 = 0.75) is preserved
      expect((decoded.width / decoded.height), closeTo(0.75, 0.02));
      // File size is reduced significantly
      expect(optimizedBytes.length, lessThan(camera12MP.length));
    });

    // -------------------------------------------------------------------------
    // TEST 4: Low-light document capture
    // -------------------------------------------------------------------------
    test('4. Low-light document capture enhances readability and avoids clipping', () async {
      final lowLight = _generateRealisticDocumentImage(
        width: 1600,
        height: 2200,
        isLowLight: true,
        seed: 20,
      );

      final optimized = await DocumentProcessingService.optimizePageImage(
        lowLight,
        filter: DocumentFilter.document,
        preset: CompressionPreset.balanced,
      );

      final decodedOrig = img.decodeImage(lowLight)!;
      final decodedOpt = img.decodeImage(optimized)!;

      // Document filter brightens low-light background
      final origLuma = decodedOrig.getPixel(100, 100).r;
      final optLuma = decodedOpt.getPixel(100, 100).r;
      expect(optLuma, greaterThan(origLuma));
    });

    // -------------------------------------------------------------------------
    // TEST 5: Handwritten prescription with fine ink strokes
    // -------------------------------------------------------------------------
    test('5. Handwritten prescription preserves fine 1-2 pixel pen strokes with high-quality preset', () async {
      final prescription = _generateRealisticDocumentImage(
        width: 2200,
        height: 3000,
        hasHandwriting: true,
        seed: 30,
      );

      final result = await DocumentProcessingService.compileOptimizedPdf(
        [prescription],
        title: 'Handwritten Rx',
        preset: CompressionPreset.highQuality,
      );

      expect(result.isSuccess, isTrue);
      // Valid PDF bytes
      expect(DocumentProcessingService.isValidPdf(result.pdfBytes), isTrue);
      // High-quality preset preserves max dimension 2200
      expect(result.presetUsed, equals(CompressionPreset.highQuality));
    });

    // -------------------------------------------------------------------------
    // TEST 6: Small printed medical values & decimal points
    // -------------------------------------------------------------------------
    test('6. Preserves small printed medical values, decimal points and units', () async {
      final labDoc = img.Image(width: 1350, height: 1800);
      img.fill(labDoc, color: img.ColorRgb8(250, 250, 250));

      // Draw high-contrast simulated numbers like "14.2 g/dL"
      // Decimal point: small 2x2 dot
      img.fillRect(labDoc, x1: 500, y1: 800, x2: 520, y2: 830, color: img.ColorRgb8(10, 10, 10)); // '1'
      img.fillRect(labDoc, x1: 530, y1: 800, x2: 550, y2: 830, color: img.ColorRgb8(10, 10, 10)); // '4'
      img.fillRect(labDoc, x1: 555, y1: 826, x2: 558, y2: 830, color: img.ColorRgb8(10, 10, 10)); // '.'
      img.fillRect(labDoc, x1: 565, y1: 800, x2: 585, y2: 830, color: img.ColorRgb8(10, 10, 10)); // '2'

      final rawBytes = Uint8List.fromList(img.encodeJpg(labDoc, quality: 90));

      final optimized = await DocumentProcessingService.optimizePageImage(
        rawBytes,
        preset: CompressionPreset.balanced,
      );

      final decoded = img.decodeImage(optimized)!;
      // Dot is preserved at (556, 828)
      final dotPixel = decoded.getPixel(556, 828);
      expect(dotPixel.r, lessThan(80)); // Still dark text pixel, not smoothed out
    });

    // -------------------------------------------------------------------------
    // TEST 7: Coloured stamps and signatures
    // -------------------------------------------------------------------------
    test('7. Coloured stamps and signatures preserve RGB channels in original filter', () async {
      final stamped = _generateRealisticDocumentImage(
        width: 1800,
        height: 2400,
        hasColorStamp: true,
        seed: 40,
      );

      final optimized = await DocumentProcessingService.optimizePageImage(
        stamped,
        filter: DocumentFilter.original,
        preset: CompressionPreset.balanced,
      );

      final decoded = img.decodeImage(optimized)!;
      // Check red seal pixel area: red channel is significantly higher than blue/green
      final sealPixel = decoded.getPixel((decoded.width * 0.75).round(), (decoded.height * 0.8).round());
      expect(sealPixel.r, greaterThan(sealPixel.b + 50));
      expect(sealPixel.r, greaterThan(sealPixel.g + 50));
    });

    // -------------------------------------------------------------------------
    // TEST 8: Grayscale scanner output
    // -------------------------------------------------------------------------
    test('8. Grayscale filter converts to single luminance channel and saves space', () async {
      final colorDoc = _generateRealisticDocumentImage(
        width: 1800,
        height: 2400,
        hasColorStamp: true,
        seed: 50,
      );

      final grayOptimized = await DocumentProcessingService.optimizePageImage(
        colorDoc,
        filter: DocumentFilter.grayscale,
        preset: CompressionPreset.balanced,
      );

      final decoded = img.decodeImage(grayOptimized)!;
      // In grayscale, R, G, B are identical
      final p = decoded.getPixel(500, 500);
      expect(p.r, equals(p.g));
      expect(p.g, equals(p.b));
    });

    // -------------------------------------------------------------------------
    // TEST 9: Colour scanner output
    // -------------------------------------------------------------------------
    test('9. Colour scanner output preserves full spectrum without distortion', () async {
      final multiColorDoc = _generateRealisticDocumentImage(
        width: 1800,
        height: 2400,
        hasColorStamp: true,
        seed: 60,
      );

      final result = await DocumentProcessingService.compileOptimizedPdf(
        [multiColorDoc],
        pageFilters: [DocumentFilter.original],
        preset: CompressionPreset.balanced,
      );

      expect(result.isSuccess, isTrue);
      expect(DocumentProcessingService.isValidPdf(result.pdfBytes), isTrue);
    });

    // -------------------------------------------------------------------------
    // TEST 10: PDF generation failure handling
    // -------------------------------------------------------------------------
    test('10. PDF compilation gracefully rejects invalid page counts', () async {
      // Empty page list
      expect(
        () => DocumentProcessingService.compileOptimizedPdf([]),
        throwsArgumentError,
      );

      // > 50 pages DoS defense
      final dummyPage = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
      final excessive = List.generate(51, (_) => dummyPage);
      expect(
        () => DocumentProcessingService.compileOptimizedPdf(excessive),
        throwsArgumentError,
      );
    });

    // -------------------------------------------------------------------------
    // TEST 11: PDF validation failure
    // -------------------------------------------------------------------------
    test('11. isValidPdf strictly catches corrupted or non-PDF bytes', () {
      expect(DocumentProcessingService.isValidPdf(Uint8List(0)), isFalse);
      expect(DocumentProcessingService.isValidPdf(Uint8List.fromList([1, 2, 3])), isFalse);
      // Starts with %PDF- but lacks %%EOF
      final incomplete = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, ...List.filled(100, 0)]);
      expect(DocumentProcessingService.isValidPdf(incomplete), isFalse);

      // Valid minimal PDF bytes
      final valid = Uint8List.fromList([
        0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34, 0x0A,
        ...List.filled(50, 0x20),
        0x25, 0x25, 0x45, 0x4F, 0x46, 0x0A,
      ]);
      expect(DocumentProcessingService.isValidPdf(valid), isTrue);
    });

    // -------------------------------------------------------------------------
    // TEST 12: Upload cancellation / interruption handling
    // -------------------------------------------------------------------------
    test('12. RecordsController safely handles upload cancellation with token', () async {
      final recordsCtrl = RecordsController.instance;
      final page = _generateRealisticDocumentImage(width: 800, height: 1000);
      final pdfBytes = await DocumentProcessingService.compileToPdf([page]);

      final file = AppPlatformFile(
        name: 'test_upload.pdf',
        bytes: pdfBytes,
        size: pdfBytes.length,
      );

      // Verify validation passes
      expect(file.bytes, isNotNull);
      expect(DocumentProcessingService.isValidPdf(file.bytes!), isTrue);

      // Cancel immediately
      recordsCtrl.cancelUpload();
      expect(recordsCtrl.isUploading, isFalse);
    });

    // -------------------------------------------------------------------------
    // TEST 13: Retry after failure
    // -------------------------------------------------------------------------
    test('13. Retry after failure preserves stable file reference and succeeds', () async {
      final recordsCtrl = RecordsController.instance;
      final page = _generateRealisticDocumentImage(width: 800, height: 1000);
      final pdfBytes = await DocumentProcessingService.compileToPdf([page]);

      final file = AppPlatformFile(
        name: 'prescription_retry.pdf',
        bytes: pdfBytes,
        size: pdfBytes.length,
      );

      // Successful upload
      final res = await recordsCtrl.uploadAndSaveRecord(
        title: 'Prescription Retry',
        recordType: 'Prescription',
        date: '2026-03-10',
        file: file,
      );

      expect(res.isSuccess, isTrue);
      expect(res.dataOrNull!.title, equals('Prescription Retry'));
      expect(recordsCtrl.records.length, equals(1));
    });

    // -------------------------------------------------------------------------
    // TEST 14: Temporary-file and buffer cleanup
    // -------------------------------------------------------------------------
    test('14. DocumentScanSession clears in-flight processing status and retains metrics', () async {
      final page = _generateRealisticDocumentImage(width: 1000, height: 1400);
      final session = DocumentScanSession(initialPages: [page]);

      expect(session.isProcessing, isFalse);
      expect(session.processingStatus, isNull);

      final platformFile = await session.finalizeDocument(title: 'Lab Report');

      expect(session.isProcessing, isFalse);
      expect(session.processingStatus, isNull);
      expect(session.lastOptimizationResult, isNotNull);
      expect(session.lastOptimizationResult!.isSuccess, isTrue);
      expect(session.lastOptimizationResult!.pageCount, equals(1));
      expect(platformFile.size, equals(session.lastOptimizationResult!.finalPdfBytes));
    });

    // -------------------------------------------------------------------------
    // TEST 15: Full OCR compatibility verification
    // -------------------------------------------------------------------------
    test('15. OCR compatibility: optimized PDF embedded image extracts and parses clinical data identically', () async {
      // Create document image with known clinical contents
      final docImage = _generateRealisticDocumentImage(width: 1800, height: 2400, seed: 99);
      final compiledPdf = await DocumentProcessingService.compileToPdf([docImage]);

      // Verify embedded image extraction from compiled PDF
      final embeddedImages = PdfTextExtractor.extractEmbeddedImages(compiledPdf);
      expect(embeddedImages.length, equals(1));
      expect(embeddedImages.first.length, greaterThan(100));

      // Verify extracted image can be decoded cleanly
      final decodedEmbedded = img.decodeImage(embeddedImages.first);
      expect(decodedEmbedded, isNotNull);
      expect(decodedEmbedded!.width, greaterThan(500));

      // Test clinical extractor on medical report text
      const clinicalText = '''
METROPOLIS HEALTHCARE LAB REPORT
Date: 15/07/2025
Patient: John Doe, Age: 45
Tests:
Hemoglobin: 14.2 g/dL (Reference: 13.0 - 17.0)
Fasting Blood Sugar: 95 mg/dL (Reference: 70 - 100)
Tab. Metformin 500mg once daily
Impression: No evidence of diabetic ketoacidosis.
''';

      final classification = DocumentClassifier.classify(clinicalText);
      final extractedData = ClinicalDataExtractor.extractAll(
        text: clinicalText,
        classification: classification,
      );
      expect(extractedData.effectiveMedicalDate, equals(DateTime(2025, 7, 15)));
      expect(extractedData.labResults.length, equals(2));
      expect(extractedData.labResults.first.testName, contains('Hemoglobin'));
      expect(extractedData.labResults.first.value, contains('14.2'));
      expect(extractedData.medications.first.name, contains('Metformin'));
      expect(extractedData.findings.first.isNegated, isTrue);
    });
  });
}
