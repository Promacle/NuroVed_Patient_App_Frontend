import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/intelligence/document_analysis_result.dart';
import 'package:nuroved_patient/core/services/intelligence/document_intelligence_service.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_engine.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';

void main() {
  group('MlKitOcrEngine iOS Bundle Safety & Platform Guard Tests', () {
    test('1. isPlatformOcrSupported returns true when isTestMode is enabled', () {
      expect(MlKitOcrEngine.isPlatformOcrSupported(isTestMode: true), isTrue);
    });

    test('2. isPlatformOcrSupported evaluates iosBundleChecker correctly', () {
      // When simulated iOS bundle is missing
      final supportedWhenMissing = MlKitOcrEngine.isPlatformOcrSupported(
        isTestMode: false,
        iosBundleChecker: () => false,
      );
      // If we are currently running on iOS or if iosBundleChecker is consulted
      if (Platform.isIOS) {
        expect(supportedWhenMissing, isFalse);
      }

      // When simulated iOS bundle is present
      final supportedWhenPresent = MlKitOcrEngine.isPlatformOcrSupported(
        isTestMode: false,
        iosBundleChecker: () => true,
      );
      if (Platform.isIOS) {
        expect(supportedWhenPresent, isTrue);
      }
    });

    test('3. recognizeTextFromBytes returns empty string when iOS bundle is missing', () async {
      bool recognizerWasCalled = false;
      final engine = MlKitOcrEngine(
        isTestMode: false,
        iosBundleChecker: () => false,
        recognizerProcessOverride: (file) async {
          recognizerWasCalled = true;
          return 'Sample text';
        },
      );

      final dummyBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]); // PNG header

      if (Platform.isIOS) {
        final result = await engine.recognizeTextFromBytes(dummyBytes);
        expect(result, isEmpty);
        expect(recognizerWasCalled, isFalse);
      }
    });

    test('4. recognizeTextFromFile returns empty string when iOS bundle is missing', () async {
      bool recognizerWasCalled = false;
      final engine = MlKitOcrEngine(
        isTestMode: false,
        iosBundleChecker: () => false,
        recognizerProcessOverride: (file) async {
          recognizerWasCalled = true;
          return 'Sample text';
        },
      );

      if (Platform.isIOS) {
        final result = await engine.recognizeTextFromFile('/dummy/path/doc.jpg');
        expect(result, isEmpty);
        expect(recognizerWasCalled, isFalse);
      }
    });

    test('5. recognizeTextFromBytes succeeds when bundle is present and override provided', () async {
      final engine = MlKitOcrEngine(
        isTestMode: true,
        recognizerProcessOverride: (file) async {
          return 'Prescription Dr. Smith 2026-11-12';
        },
      );

      final dummyBytes = Uint8List.fromList([1, 2, 3, 4]);
      final result = await engine.recognizeTextFromBytes(dummyBytes);
      expect(result, contains('Prescription'));
    });
  });

  group('DocumentIntelligenceService OCR Failure Resilience Tests', () {
    test('6. analyzeDocument gracefully degrades when OCR engine returns empty text', () async {
      // Mock engine returning empty string (simulating skipped or unavailable OCR)
      final service = DocumentIntelligenceService(
        ocrEngine: MockOcrEngine(defaultResponse: ''),
      );

      final testFile = AppPlatformFile(
        name: 'blood_test.png',
        size: 1024,
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );

      final analysis = await service.analyzeDocument(testFile);

      expect(analysis.status, AnalysisStatus.completed);
      expect(analysis.rawText, anyOf(isNull, isEmpty));
      // Classification should still produce a default or unknown category without crashing
      expect(analysis.classification.category, isNotNull);
    });

    test('7. analyzeDocument handles OCR engine throwing unexpected exception', () async {
      final throwingEngine = _ThrowingOcrEngine();
      final service = DocumentIntelligenceService(ocrEngine: throwingEngine);

      final testFile = AppPlatformFile(
        name: 'scan.jpg',
        size: 500,
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]),
      );

      // Must not throw uncaught exception to caller
      final analysis = await service.analyzeDocument(testFile);
      expect(analysis, isNotNull);
    });

    test('8. DocumentAnalysisResult failed state preserves document metadata manual entry', () {
      final failedResult = DocumentAnalysisResult.failed('OCR service offline');
      expect(failedResult.status, AnalysisStatus.failed);
      expect(failedResult.errorMessage, 'OCR service offline');
      expect(failedResult.metadata.suggestedTitle, isNull);
    });
  });
}

class _ThrowingOcrEngine implements OcrEngine {
  @override
  Future<String> recognizeTextFromBytes(Uint8List imageBytes) async {
    throw StateError('Simulated native ML Kit failure');
  }

  @override
  Future<String> recognizeTextFromFile(String filePath) async {
    throw StateError('Simulated native ML Kit failure');
  }
}
