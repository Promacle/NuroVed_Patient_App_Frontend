import 'dart:io';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import '../../utils/app_logger.dart';

/// Service coordinating hardware document scanning and fallback image acquisition.
class DocumentScannerService {
  final ImagePicker _imagePicker;
  final Future<List<String>?> Function({int maxPages})? _nativeScannerOverride;
  final Future<String?> Function()? _cameraCaptureOverride;
  final Future<String?> Function()? _galleryPickerOverride;

  DocumentScannerService({
    ImagePicker? imagePicker,
    Future<List<String>?> Function({int maxPages})? nativeScannerOverride,
    Future<String?> Function()? cameraCaptureOverride,
    Future<String?> Function()? galleryPickerOverride,
  }) : _imagePicker = imagePicker ?? ImagePicker(),
       _nativeScannerOverride = nativeScannerOverride,
       _cameraCaptureOverride = cameraCaptureOverride,
       _galleryPickerOverride = galleryPickerOverride;

  static final Set<String> _activeScanFiles = <String>{};

  /// Registers an in-flight temporary scan/camera file path.
  static void registerActiveScanFile(String path) {
    _activeScanFiles.add(path);
  }

  /// Unregisters a temporary scan file path upon normal consumption or deletion.
  static void unregisterActiveScanFile(String path) {
    _activeScanFiles.remove(path);
  }

  /// Read-only snapshot of actively tracked in-flight scan files.
  static Set<String> get activeScanFiles =>
      Set<String>.unmodifiable(_activeScanFiles);

  /// Clears active scan files tracking for testing.
  @visibleForTesting
  static void resetActiveScanFilesForTesting() {
    _activeScanFiles.clear();
  }

  /// Scans physical documents using the platform native document scanner
  /// (Google ML Kit on Android, Apple VisionKit on iOS).
  ///
  /// Returns a list of scanned image file paths, or null if the user cancelled
  /// or if native scanning is not supported on the host device.
  Future<List<String>?> scanNativeDocuments({int maxPages = 20}) async {
    if (_nativeScannerOverride != null) {
      final pictures = await _nativeScannerOverride(maxPages: maxPages);
      if (pictures != null) {
        for (final p in pictures) {
          registerActiveScanFile(p);
        }
      }
      return pictures;
    }

    // Native document scanning is only available on physical Android & iOS devices
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return null;
    }

    try {
      final List<String>? pictures = await CunningDocumentScanner.getPictures(
        noOfPages: maxPages,
        androidScannerMode: AndroidScannerMode.full,
      );
      if (pictures != null) {
        for (final p in pictures) {
          registerActiveScanFile(p);
        }
      }
      return pictures;
    } catch (e, stack) {
      AppLogger.warning(
        '[DocumentScannerService] Native scanner unavailable or failed',
        e,
        stack,
      );
      return null;
    }
  }

  /// Captures an image using the standard camera as a robust fallback.
  Future<String?> captureFromCamera() async {
    if (_cameraCaptureOverride != null) {
      final path = await _cameraCaptureOverride();
      if (path != null) {
        registerActiveScanFile(path);
      }
      return path;
    }
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 95,
      );
      final path = photo?.path;
      if (path != null) {
        registerActiveScanFile(path);
      }
      return path;
    } catch (e, stack) {
      AppLogger.warning(
        '[DocumentScannerService] Camera capture failed',
        e,
        stack,
      );
      return null;
    }
  }

  /// Picks an existing document photo from the device photo gallery.
  Future<String?> pickFromGallery() async {
    if (_galleryPickerOverride != null) {
      return await _galleryPickerOverride();
    }
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 95,
      );
      return image?.path;
    } catch (e, stack) {
      AppLogger.warning(
        '[DocumentScannerService] Gallery pick failed',
        e,
        stack,
      );
      return null;
    }
  }

  /// Captures document pages using the native hardware document scanner (with edge
  /// detection and perspective correction), falling back to camera capture when unsupported.
  Future<List<Uint8List>?> captureDocumentPages({int maxPages = 20}) async {
    final nativePaths = await scanNativeDocuments(maxPages: maxPages);
    if (nativePaths != null && nativePaths.isNotEmpty) {
      final List<Uint8List> pagesBytes = [];
      for (final path in nativePaths) {
        try {
          final file = File(path);
          if (await file.exists()) {
            pagesBytes.add(await file.readAsBytes());
          }
        } catch (e, stack) {
          AppLogger.error(
            '[DocumentScannerService] Failed to read native scan file',
            e,
            stack,
          );
        } finally {
          await _safeDeleteFile(path, tag: 'DocumentScannerService');
        }
      }
      if (pagesBytes.isNotEmpty) {
        return pagesBytes;
      }
    }

    // Fallback to camera capture with in-app scanner studio edge detection & enhancement
    final cameraPath = await captureFromCamera();
    if (cameraPath != null) {
      Uint8List? cameraBytes;
      try {
        final file = File(cameraPath);
        if (await file.exists()) {
          cameraBytes = await file.readAsBytes();
        }
      } catch (e, stack) {
        AppLogger.error(
          '[DocumentScannerService] Failed to read camera file',
          e,
          stack,
        );
      } finally {
        await _safeDeleteFile(cameraPath, tag: 'DocumentScannerService');
      }
      if (cameraBytes != null) {
        return [cameraBytes];
      }
    }
    return null;
  }

  Future<void> _safeDeleteFile(String path, {required String tag}) async {
    unregisterActiveScanFile(path);
    try {
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[$tag] Failed to delete temporary scan file',
        e,
        stack,
      );
    }
  }

  /// Imports a document image from the user's photo gallery.
  Future<Uint8List?> captureSinglePageFromGallery() async {
    final galleryPath = await pickFromGallery();
    if (galleryPath != null) {
      try {
        final file = File(galleryPath);
        if (await file.exists()) {
          return await file.readAsBytes();
        }
      } catch (e, stack) {
        AppLogger.error(
          '[DocumentScannerService] Failed to read gallery image',
          e,
          stack,
        );
      }
    }
    return null;
  }
}
