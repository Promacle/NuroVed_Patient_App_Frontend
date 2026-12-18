import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../../utils/app_logger.dart';
import 'ocr_temporary_file_scavenger.dart';

/// Abstract interface for on-device OCR text recognition engines.
abstract class OcrEngine {
  /// Extracts textual characters and sentences from raw image bytes.
  Future<String> recognizeTextFromBytes(Uint8List imageBytes);

  /// Extracts text from a local image file path.
  Future<String> recognizeTextFromFile(String filePath);
}

/// Production on-device OCR engine using Google ML Kit Text Recognition.
class MlKitOcrEngine implements OcrEngine {
  TextRecognizer? _textRecognizer;
  final Future<Directory> Function()? _tempDirProvider;
  final Future<String> Function(File file)? _recognizerProcessOverride;
  final bool _isTestMode;
  final bool Function()? _iosBundleChecker;

  MlKitOcrEngine({
    Future<Directory> Function()? tempDirProvider,
    Future<String> Function(File file)? recognizerProcessOverride,
    bool isTestMode = false,
    bool Function()? iosBundleChecker,
  })  : _tempDirProvider = tempDirProvider,
        _recognizerProcessOverride = recognizerProcessOverride,
        _isTestMode = isTestMode,
        _iosBundleChecker = iosBundleChecker;

  /// Returns `true` if the runtime platform supports on-device OCR recognition.
  /// On iOS, verifies that [LatinOCRResources.bundle] is actually present in the
  /// compiled app bundle before attempting native initialization, preventing SIGABRT.
  static bool isPlatformOcrSupported({
    bool isTestMode = false,
    bool Function()? iosBundleChecker,
  }) {
    if (isTestMode) return true;
    if (kIsWeb) return false;
    if (!Platform.isAndroid && !Platform.isIOS) return false;

    if (Platform.isIOS) {
      if (iosBundleChecker != null) {
        return iosBundleChecker();
      }
      try {
        final appDir = File(Platform.resolvedExecutable).parent.path;
        final bundleDir = Directory('$appDir/LatinOCRResources.bundle');
        return bundleDir.existsSync();
      } catch (_) {
        return false;
      }
    }

    return true;
  }

  TextRecognizer get _recognizer =>
      _textRecognizer ??= TextRecognizer(script: TextRecognitionScript.latin);

  @override
  Future<String> recognizeTextFromBytes(Uint8List imageBytes) async {
    if (!_isTestMode &&
        _recognizerProcessOverride == null &&
        !isPlatformOcrSupported(
          isTestMode: _isTestMode,
          iosBundleChecker: _iosBundleChecker,
        )) {
      if (!kIsWeb && Platform.isIOS) {
        AppLogger.warning(
          '[MlKitOcrEngine] LatinOCRResources.bundle not detected in iOS app bundle; skipping OCR safely.',
        );
      }
      return '';
    }

    File? tempFile;
    try {
      final baseDir = await OcrTemporaryFileScavenger.resolveBaseTempDir(
        provider: _tempDirProvider,
      );
      final ocrDir = Directory(
        '${baseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}',
      );
      if (!ocrDir.existsSync()) {
        ocrDir.createSync(recursive: true);
      }

      final filename = OcrTemporaryFileScavenger.generateSecureOcrFilename();
      tempFile = File('${ocrDir.path}/$filename');
      OcrTemporaryFileScavenger.registerActiveSessionFile(tempFile.path);

      tempFile.writeAsBytesSync(imageBytes, flush: true);

      if (_recognizerProcessOverride != null) {
        return await _recognizerProcessOverride(tempFile);
      }

      final inputImage = InputImage.fromFilePath(tempFile.path);
      final RecognizedText recognizedText = await _recognizer.processImage(
        inputImage,
      );
      return recognizedText.text;
    } catch (e, stack) {
      AppLogger.warning('[MlKitOcrEngine] OCR recognition error', e, stack);
      return '';
    } finally {
      if (tempFile != null) {
        OcrTemporaryFileScavenger.unregisterActiveSessionFile(tempFile.path);
        if (tempFile.existsSync()) {
          try {
            tempFile.deleteSync();
          } catch (e, stack) {
            AppLogger.warning(
              '[MlKitOcrEngine] Failed to delete OCR temp file: ${tempFile.path}',
              e,
              stack,
            );
          }
        }
      }
    }
  }

  @override
  Future<String> recognizeTextFromFile(String filePath) async {
    if (!_isTestMode &&
        _recognizerProcessOverride == null &&
        !isPlatformOcrSupported(
          isTestMode: _isTestMode,
          iosBundleChecker: _iosBundleChecker,
        )) {
      if (!kIsWeb && Platform.isIOS) {
        AppLogger.warning(
          '[MlKitOcrEngine] LatinOCRResources.bundle not detected in iOS app bundle; skipping OCR safely.',
        );
      }
      return '';
    }

    try {
      if (_recognizerProcessOverride != null) {
        return await _recognizerProcessOverride(File(filePath));
      }

      final inputImage = InputImage.fromFilePath(filePath);
      final RecognizedText recognizedText = await _recognizer.processImage(
        inputImage,
      );
      return recognizedText.text;
    } catch (e, stack) {
      AppLogger.warning(
        '[MlKitOcrEngine] OCR recognition error from file',
        e,
        stack,
      );
      return '';
    }
  }

  /// Closes and releases native ML Kit resources.
  Future<void> dispose() async {
    await _textRecognizer?.close();
    _textRecognizer = null;
  }
}

/// Deterministic mock OCR engine for testing without native hardware or platform channels.
class MockOcrEngine implements OcrEngine {
  final Map<String, String> _mockResponsesByPattern;
  final String? _defaultResponse;

  MockOcrEngine({
    Map<String, String>? mockResponsesByPattern,
    String? defaultResponse,
  }) : _mockResponsesByPattern = mockResponsesByPattern ?? {},
       _defaultResponse = defaultResponse;

  @override
  Future<String> recognizeTextFromBytes(Uint8List imageBytes) async {
    return _defaultResponse ?? '';
  }

  @override
  Future<String> recognizeTextFromFile(String filePath) async {
    for (final entry in _mockResponsesByPattern.entries) {
      if (filePath.contains(entry.key)) {
        return entry.value;
      }
    }
    return _defaultResponse ?? '';
  }
}
