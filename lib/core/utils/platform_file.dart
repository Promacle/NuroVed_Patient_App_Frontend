import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nuroved_patient/core/utils/binary_file_validator.dart';

/// Platform-safe representation of an image or file asset that works across Web, Android, iOS, and Desktop.
class AppPlatformFile {
  final String name;
  final String? path;
  final Uint8List? bytes;
  final int size;

  const AppPlatformFile({
    required this.name,
    this.path,
    this.bytes,
    required this.size,
  });

  /// Extracts file extension in lowercase without leading dot (e.g. 'pdf', 'png', 'jpg').
  String get extension {
    final dotIndex = name.lastIndexOf('.');
    if (dotIndex != -1 && dotIndex < name.length - 1) {
      return name.substring(dotIndex + 1).toLowerCase();
    }
    return '';
  }

  /// Returns safe filename stripped of path separators, relative path traversal indicators,
  /// URL control characters ('?', '#', '&', '%'), and non-printable control characters.
  String get sanitizedName {
    var baseName = name.trim();
    final lastSlash = baseName.lastIndexOf(RegExp(r'[\/\\]'));
    if (lastSlash != -1 && lastSlash < baseName.length - 1) {
      baseName = baseName.substring(lastSlash + 1);
    }
    var clean = baseName.replaceAll(RegExp(r'[\/\\]'), '_');
    clean = clean.replaceAll(RegExp(r'\.{2,}'), '');
    // Neutralize URL delimiters, percent, and control characters
    clean = clean.replaceAll(RegExp(r'[\x00-\x1F\x7F?#&%]'), '_');
    clean = clean.trim();
    if (clean.isEmpty || clean.replaceAll('.', '').trim().isEmpty) {
      return 'document';
    }
    return clean;
  }

  /// Detected MIME type based on binary signature (magic bytes) inspection.
  ///
  /// Uses [BinaryFileValidator] to inspect in-memory [bytes].
  /// Returns actual detected MIME (e.g. 'image/jpeg', 'image/png', 'application/pdf')
  /// or 'application/octet-stream' if bytes are missing, empty, or unrecognized.
  ///
  /// To inspect only the extension-declared MIME type without binary verification,
  /// see [declaredMimeType].
  String get mimeType {
    if (bytes == null || bytes!.isEmpty) {
      return 'application/octet-stream';
    }
    return BinaryFileValidator.validate(bytes).detectedMimeType;
  }

  /// Declared MIME type inferred solely from file extension (unverified).
  ///
  /// WARNING: This does NOT inspect file bytes and cannot guarantee content integrity.
  /// Use [mimeType] for content-verified MIME detection.
  String get declaredMimeType {
    final ext = extension;
    switch (ext) {
      case 'pdf':
        return 'application/pdf';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      default:
        return 'application/octet-stream';
    }
  }

  /// Whether the file is a verified PDF document based on binary magic bytes (%PDF-).
  ///
  /// Returns false if [bytes] is null, empty, or not a genuine PDF byte stream.
  bool get isPdf {
    if (bytes == null || bytes!.isEmpty) return false;
    return BinaryFileValidator.validate(bytes).isPdf;
  }

  /// Whether the file is a verified image (JPEG, PNG, WebP) based on binary magic bytes.
  ///
  /// Returns false if [bytes] is null, empty, or not a genuine image byte stream.
  bool get isImage {
    if (bytes == null || bytes!.isEmpty) return false;
    return BinaryFileValidator.validate(bytes).isImage;
  }

  /// Whether the file extension declares a PDF format (.pdf).
  ///
  /// WARNING: This only checks the filename extension and does NOT verify file contents.
  bool get isDeclaredPdf => extension == 'pdf';

  /// Whether the file extension declares an image format (.jpg, .jpeg, .png, .webp).
  ///
  /// WARNING: This only checks the filename extension and does NOT verify file contents.
  bool get isDeclaredImage =>
      extension == 'jpg' ||
      extension == 'jpeg' ||
      extension == 'png' ||
      extension == 'webp';

  /// Factory creating [AppPlatformFile] asynchronously from an [XFile] (from ImagePicker or Camera).
  static Future<AppPlatformFile> fromXFile(XFile file) async {
    final bytes = await file.readAsBytes();
    return AppPlatformFile(
      name: file.name,
      path: kIsWeb ? null : file.path,
      bytes: bytes,
      size: bytes.length,
    );
  }

  /// Factory creating [AppPlatformFile] safely from a `file_picker` PlatformFile.
  /// Never accesses `dart:io.File` on web.
  static Future<AppPlatformFile> fromPlatformFile(dynamic platformFile) async {
    Uint8List? fileBytes;
    if (platformFile.bytes != null) {
      fileBytes = platformFile.bytes as Uint8List;
    }

    final int fileSize = fileBytes?.length ?? (platformFile.size as int? ?? 0);
    return AppPlatformFile(
      name: platformFile.name as String? ?? 'document',
      path: kIsWeb ? null : platformFile.path as String?,
      bytes: fileBytes,
      size: fileSize,
    );
  }

  /// Returns an [ImageProvider] that does not rely on dart:io File paths.
  ///
  /// Returns null if bytes are unavailable, empty, or not verified image bytes.
  ImageProvider? toImageProvider() {
    if (bytes != null && bytes!.isNotEmpty && isImage) {
      return MemoryImage(bytes!);
    }
    return null;
  }
}

/// Token used to signal cancellation of an in-flight storage upload.
class UploadCancelToken {
  bool _isCancelled = false;
  bool get isCancelled => _isCancelled;

  void cancel() {
    _isCancelled = true;
  }
}
