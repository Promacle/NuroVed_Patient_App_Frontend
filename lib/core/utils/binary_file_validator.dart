import 'dart:convert';
import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Enumeration of verified document binary formats.
enum ValidatedDocumentType { pdf, image, invalid }

/// Inspection and validation result for raw document binary bytes.
class BinaryValidationResult {
  final ValidatedDocumentType type;
  final bool isValid;
  final String? errorMessage;
  final String detectedMimeType;
  final int byteLength;

  const BinaryValidationResult({
    required this.type,
    required this.isValid,
    this.errorMessage,
    required this.detectedMimeType,
    required this.byteLength,
  });

  bool get isPdf => type == ValidatedDocumentType.pdf;
  bool get isImage => type == ValidatedDocumentType.image;
}

/// Represents the parsed pixel dimensions of an image.
class ImageDimensions {
  final int width;
  final int height;

  const ImageDimensions({required this.width, required this.height});

  /// Total pixel count (width * height).
  int get totalPixels => width * height;

  @override
  String toString() => '${width}x$height';
}

/// Validation result for image dimensions and decompression bomb protection.
class ImageDimensionValidationResult {
  final bool isValid;
  final ImageDimensions? dimensions;
  final String? errorMessage;

  const ImageDimensionValidationResult({
    required this.isValid,
    this.dimensions,
    this.errorMessage,
  });

  const ImageDimensionValidationResult.valid(this.dimensions)
      : isValid = true,
        errorMessage = null;

  const ImageDimensionValidationResult.invalid(String message)
      : isValid = false,
        dimensions = null,
        errorMessage = message;
}

/// Production-grade binary signature (magic bytes) validator for medical documents.
///
/// Ensures byte streams passed to renderers and OCR engines are genuine binary files
/// and detects HTTP error pages (HTML/JSON) masquerading under HTTP 200 responses.
class BinaryFileValidator {
  BinaryFileValidator._();

  /// Validates [bytes] against standard document file signatures.
  ///
  /// Optionally passes [claimedFileName] and [claimedMimeType] to cross-check expectations.
  static BinaryValidationResult validate(
    Uint8List? bytes, {
    String? claimedFileName,
    String? claimedMimeType,
  }) {
    if (bytes == null || bytes.isEmpty) {
      return const BinaryValidationResult(
        type: ValidatedDocumentType.invalid,
        isValid: false,
        errorMessage: 'Document byte stream is empty (0 bytes).',
        detectedMimeType: 'application/octet-stream',
        byteLength: 0,
      );
    }

    final length = bytes.length;

    // Minimum sensible file size for headers
    if (length < 8) {
      return BinaryValidationResult(
        type: ValidatedDocumentType.invalid,
        isValid: false,
        errorMessage:
            'Document is too small to be a valid PDF or image ($length bytes).',
        detectedMimeType: 'application/octet-stream',
        byteLength: length,
      );
    }

    // 1. Detect HTML error responses returned under HTTP 200
    // Check first 128 bytes for HTML markers: "<!DOCTYPE html" or "<html"
    final headerSnippet = latin1
        .decode(
          bytes.sublist(0, length > 128 ? 128 : length),
          allowInvalid: true,
        )
        .trimLeft()
        .toLowerCase();

    if (headerSnippet.startsWith('<!doctype html') ||
        headerSnippet.startsWith('<html') ||
        headerSnippet.contains('<head>') ||
        headerSnippet.contains('<body>')) {
      return BinaryValidationResult(
        type: ValidatedDocumentType.invalid,
        isValid: false,
        errorMessage:
            'Server returned an HTML error or login page instead of the medical document.',
        detectedMimeType: 'text/html',
        byteLength: length,
      );
    }

    // 2. Detect JSON error responses (e.g., Supabase / API error)
    if (headerSnippet.startsWith('{') &&
        (headerSnippet.contains('"error"') ||
            headerSnippet.contains('"message"') ||
            headerSnippet.contains('"statuscode"'))) {
      return BinaryValidationResult(
        type: ValidatedDocumentType.invalid,
        isValid: false,
        errorMessage:
            'Server returned a JSON error response instead of the medical document.',
        detectedMimeType: 'application/json',
        byteLength: length,
      );
    }

    ValidatedDocumentType detectedType = ValidatedDocumentType.invalid;
    String detectedMime = 'application/octet-stream';

    // 3. Verify PDF magic bytes: %PDF- (0x25, 0x50, 0x44, 0x46)
    if (bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46) {
      detectedType = ValidatedDocumentType.pdf;
      detectedMime = 'application/pdf';
    }
    // 4. Verify JPEG magic bytes: 0xFF, 0xD8, 0xFF
    else if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      detectedType = ValidatedDocumentType.image;
      detectedMime = 'image/jpeg';
    }
    // 5. Verify PNG magic bytes: 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A
    else if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      detectedType = ValidatedDocumentType.image;
      detectedMime = 'image/png';
    }
    // 6. Verify WebP magic bytes: "RIFF" .... "WEBP"
    else if (length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      detectedType = ValidatedDocumentType.image;
      detectedMime = 'image/webp';
    } else {
      return BinaryValidationResult(
        type: ValidatedDocumentType.invalid,
        isValid: false,
        errorMessage:
            'Unrecognized or corrupted file format. Expected a valid PDF or image file.',
        detectedMimeType: 'application/octet-stream',
        byteLength: length,
      );
    }

    // 7. Cross-check against claimedFileName if provided
    if (claimedFileName != null && claimedFileName.contains('.')) {
      final ext = claimedFileName.split('.').last.toLowerCase();
      if ((ext == 'jpg' || ext == 'jpeg') && detectedMime != 'image/jpeg') {
        return BinaryValidationResult(
          type: ValidatedDocumentType.invalid,
          isValid: false,
          errorMessage: 'File content signature does not match JPEG format.',
          detectedMimeType: detectedMime,
          byteLength: length,
        );
      }
      if (ext == 'png' && detectedMime != 'image/png') {
        return BinaryValidationResult(
          type: ValidatedDocumentType.invalid,
          isValid: false,
          errorMessage: 'File content signature does not match PNG format.',
          detectedMimeType: detectedMime,
          byteLength: length,
        );
      }
      if (ext == 'pdf' && detectedMime != 'application/pdf') {
        return BinaryValidationResult(
          type: ValidatedDocumentType.invalid,
          isValid: false,
          errorMessage: 'File content signature does not match PDF format.',
          detectedMimeType: detectedMime,
          byteLength: length,
        );
      }
      if (ext == 'webp' && detectedMime != 'image/webp') {
        return BinaryValidationResult(
          type: ValidatedDocumentType.invalid,
          isValid: false,
          errorMessage: 'File content signature does not match WebP format.',
          detectedMimeType: detectedMime,
          byteLength: length,
        );
      }
    }

    // 8. Cross-check against claimedMimeType if provided
    if (claimedMimeType != null && claimedMimeType.isNotEmpty) {
      var cleanClaimed = claimedMimeType.trim().toLowerCase();
      if (cleanClaimed == 'image/jpg') cleanClaimed = 'image/jpeg';
      if (cleanClaimed != detectedMime) {
        return BinaryValidationResult(
          type: ValidatedDocumentType.invalid,
          isValid: false,
          errorMessage:
              'Declared MIME type ($cleanClaimed) does not match detected content ($detectedMime).',
          detectedMimeType: detectedMime,
          byteLength: length,
        );
      }
    }

    return BinaryValidationResult(
      type: detectedType,
      isValid: true,
      detectedMimeType: detectedMime,
      byteLength: length,
    );
  }

  /// Default maximum allowed image width (4096 pixels).
  static const int defaultMaxImageWidth = 4096;

  /// Default maximum allowed image height (4096 pixels).
  static const int defaultMaxImageHeight = 4096;

  /// Default maximum allowed image total pixel count (16 Megapixels / 16,000,000 pixels).
  static const int defaultMaxImagePixels = 16000000;

  /// Extracts image dimensions directly from binary headers without full raster decompression.
  ///
  /// Supports PNG (IHDR chunk) and JPEG (Start of Frame SOF markers).
  /// Fails closed (returns null) on truncated, corrupted, or unsupported headers.
  static ImageDimensions? extractImageDimensions(Uint8List bytes) {
    if (bytes.length < 8) return null;

    // 1. PNG Header Parsing
    // Signature: 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A (8 bytes)
    // IHDR length (4 bytes) + IHDR chunk tag 'IHDR' (4 bytes) + width (4 bytes) + height (4 bytes) = 24 bytes
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      if (bytes.length < 24) return null;

      // Verify chunk type is IHDR: 'I'(0x49) 'H'(0x48) 'D'(0x44) 'R'(0x52)
      if (bytes[12] != 0x49 ||
          bytes[13] != 0x48 ||
          bytes[14] != 0x44 ||
          bytes[15] != 0x52) {
        return null;
      }

      final byteData = ByteData.sublistView(bytes, 16, 24);
      final width = byteData.getUint32(0, Endian.big);
      final height = byteData.getUint32(4, Endian.big);
      return ImageDimensions(width: width, height: height);
    }

    // 2. JPEG Header Parsing
    // SOI: 0xFF, 0xD8
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      int offset = 2;
      final length = bytes.length;

      while (offset < length - 1) {
        // Find marker start 0xFF
        if (bytes[offset] != 0xFF) {
          return null; // Malformed marker stream
        }

        // Skip any fill bytes 0xFF
        while (offset < length && bytes[offset] == 0xFF) {
          offset++;
        }

        if (offset >= length) return null;

        final marker = bytes[offset++];

        // Markers without length fields: SOI (0xD8), EOI (0xD9), RST0-RST7 (0xD0-0xD7), TEM (0x01)
        if (marker == 0xD8 || marker == 0xD9) {
          break; // EOI reached before SOF
        }
        if (marker >= 0xD0 && marker <= 0xD7) {
          continue;
        }
        if (marker == 0x01) {
          continue;
        }

        // Segment has a 2-byte length field
        if (offset + 2 > length) return null; // Truncated length

        final segmentLength = (bytes[offset] << 8) | bytes[offset + 1];
        if (segmentLength < 2) return null; // Corrupted length

        // Start of Frame (SOF) markers that define width and height:
        // SOF0..SOF3 (0xC0..0xC3), SOF5..SOF7 (0xC5..0xC7), SOF9..SOF11 (0xC9..0xCB), SOF13..SOF15 (0xCD..0xCF)
        // Note: 0xC4 is DHT (Huffman Table), 0xC8 is JPG (extension), 0xCC is DAC (Arithmetic Conditioning)
        final isSof = (marker >= 0xC0 && marker <= 0xCF) &&
            marker != 0xC4 &&
            marker != 0xC8 &&
            marker != 0xCC;

        if (isSof) {
          // SOF payload:
          // 2 bytes: segment length (already at offset)
          // 1 byte: data precision (offset + 2)
          // 2 bytes: height (offset + 3, offset + 4)
          // 2 bytes: width (offset + 5, offset + 6)
          if (offset + 7 > length) return null; // Truncated SOF

          final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
          final width = (bytes[offset + 5] << 8) | bytes[offset + 6];
          return ImageDimensions(width: width, height: height);
        }

        // Start of Scan (SOS = 0xDA): compressed entropy data begins, headers end
        if (marker == 0xDA) {
          break;
        }

        offset += segmentLength;
      }
      return null;
    }

    return null;
  }

  /// Validates that image [bytes] do not exceed configured width, height, or pixel limits.
  ///
  /// Safeguards against decompression bombs by inspecting image headers before any
  /// memory-intensive raster decoding takes place.
  static ImageDimensionValidationResult validateImageDimensions(
    Uint8List? bytes, {
    int maxWidth = defaultMaxImageWidth,
    int maxHeight = defaultMaxImageHeight,
    int maxPixels = defaultMaxImagePixels,
  }) {
    if (bytes == null || bytes.isEmpty) {
      return const ImageDimensionValidationResult.invalid(
        'Image byte stream is empty (0 bytes).',
      );
    }

    final dimensions = extractImageDimensions(bytes);
    if (dimensions == null) {
      return const ImageDimensionValidationResult.invalid(
        'Corrupted, truncated, or malformed image data: Unable to establish image dimensions.',
      );
    }

    final width = dimensions.width;
    final height = dimensions.height;

    // 1. Reject non-positive or zero dimensions
    if (width <= 0 || height <= 0) {
      return ImageDimensionValidationResult.invalid(
        'Image dimensions must be positive non-zero integers (${width}x$height).',
      );
    }

    // 2. Reject width exceeding limit
    if (width > maxWidth) {
      return ImageDimensionValidationResult.invalid(
        'Image width ($width px) exceeds maximum allowed limit of $maxWidth px.',
      );
    }

    // 3. Reject height exceeding limit
    if (height > maxHeight) {
      return ImageDimensionValidationResult.invalid(
        'Image height ($height px) exceeds maximum allowed limit of $maxHeight px.',
      );
    }

    // 4. Integer-overflow-safe pixel count check.
    // Division check ensures multiplication can never wrap around into negative numbers.
    if (height > 0 && width > maxPixels ~/ height) {
      final total = width * height;
      final totalStr = total > 0 ? ' ($total px)' : '';
      return ImageDimensionValidationResult.invalid(
        'Image total pixel count$totalStr exceeds maximum allowed limit of $maxPixels pixels.',
      );
    }

    final totalPixels = width * height;
    if (totalPixels > maxPixels) {
      return ImageDimensionValidationResult.invalid(
        'Image total pixel count ($totalPixels px) exceeds maximum allowed limit of $maxPixels pixels.',
      );
    }

    return ImageDimensionValidationResult.valid(dimensions);
  }

  /// Validates whether [bytes] represents a well-formed, complete, and decodable image.
  ///
  /// Safeguards against decompression bombs by validating dimensions before full raster decoding.
  /// Returns `true` if the image can be successfully decoded without errors,
  /// and `false` if it is malformed, truncated, corrupt, or exceeds dimension limits.
  static bool isValidImageBytes(Uint8List bytes) {
    if (bytes.length < 8) return false;

    // Guard against decompression bombs before full raster decoding
    final dimCheck = validateImageDimensions(bytes);
    if (!dimCheck.isValid) return false;

    try {
      final image = img.decodeImage(bytes);
      return image != null;
    } catch (_) {
      return false;
    }
  }
}
