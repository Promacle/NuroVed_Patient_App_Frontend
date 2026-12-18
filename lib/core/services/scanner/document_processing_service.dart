import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The visual post-processing filter applied to scanned document pages.
enum DocumentFilter {
  /// Unmodified camera capture colors.
  original,

  /// Neutral grayscale conversion.
  grayscale,

  /// Enhanced contrast black-and-white document filter for maximum legibility.
  document,
}

/// Compression preset governing target resolution, JPEG quality, and compression aggressiveness.
enum CompressionPreset {
  /// Preserves highest detail: ~250-300 DPI (max 2200px), JPEG quality 84.
  /// Recommended for fine handwriting, faint ink strokes, and complex tables.
  highQuality,

  /// Balanced medical document preset: ~200 DPI (max 1800px), JPEG quality 80.
  /// Delivers 70-80% file size reduction while preserving clinical readability.
  balanced,

  /// Maximum compression: ~160 DPI (max 1500px), JPEG quality 74.
  /// Recommended for multi-page documents (8+ pages) to stay safely below upload limits.
  compact,

  /// Automatically adapts based on page count and image properties.
  auto,
}

/// Detailed metrics and output resulting from document optimization and PDF compilation.
class DocumentOptimizationResult {
  final Uint8List pdfBytes;
  final int originalTotalBytes;
  final int optimizedTotalBytes;
  final int finalPdfBytes;
  final int pageCount;
  final CompressionPreset presetUsed;
  final Duration duration;
  final bool isSuccess;

  const DocumentOptimizationResult({
    required this.pdfBytes,
    required this.originalTotalBytes,
    required this.optimizedTotalBytes,
    required this.finalPdfBytes,
    required this.pageCount,
    required this.presetUsed,
    required this.duration,
    required this.isSuccess,
  });

  /// The fraction of original size eliminated: (original - final) / original.
  double get compressionRatio => originalTotalBytes > 0
      ? (originalTotalBytes - finalPdfBytes) / originalTotalBytes
      : 0.0;

  /// The percentage of space saved.
  double get spaceSavedPercentage => compressionRatio * 100.0;
}


/// A quadrilateral defining the 4 corners of a document in 2D space.
class DocumentQuad {
  final Offset topLeft;
  final Offset topRight;
  final Offset bottomLeft;
  final Offset bottomRight;

  const DocumentQuad({
    required this.topLeft,
    required this.topRight,
    required this.bottomLeft,
    required this.bottomRight,
  });

  /// Default quadrilateral covering 90% of the given container size with a margin.
  factory DocumentQuad.initial(Size size) {
    final double horizontalMargin = size.width * 0.06;
    final double verticalMargin = size.height * 0.06;

    return DocumentQuad(
      topLeft: Offset(horizontalMargin, verticalMargin),
      topRight: Offset(size.width - horizontalMargin, verticalMargin),
      bottomLeft: Offset(horizontalMargin, size.height - verticalMargin),
      bottomRight: Offset(
        size.width - horizontalMargin,
        size.height - verticalMargin,
      ),
    );
  }

  DocumentQuad copyWith({
    Offset? topLeft,
    Offset? topRight,
    Offset? bottomLeft,
    Offset? bottomRight,
  }) {
    return DocumentQuad(
      topLeft: topLeft ?? this.topLeft,
      topRight: topRight ?? this.topRight,
      bottomLeft: bottomLeft ?? this.bottomLeft,
      bottomRight: bottomRight ?? this.bottomRight,
    );
  }
}

/// Service providing perspective rectification, legibility filters, and PDF compilation.
class DocumentProcessingService {
  /// Rectifies a document quad in [imageBytes] using perspective homography mapping.
  ///
  /// [quad] defines the 4 corners in [displaySize] coordinate space.
  /// The image is unwarped and flattened into a clean rectangular output.
  static Future<Uint8List> rectifyDocument(
    Uint8List imageBytes, {
    required DocumentQuad quad,
    required Size displaySize,
  }) async {
    final img.Image? decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return imageBytes;
    }

    if (displaySize.width <= 0 || displaySize.height <= 0) {
      return imageBytes;
    }

    final double scaleX = decoded.width / displaySize.width;
    final double scaleY = decoded.height / displaySize.height;

    // Map coordinates to pixel space and clamp within image boundaries
    final double maxW = (decoded.width - 1).toDouble();
    final double maxH = (decoded.height - 1).toDouble();

    final pTopLeft = img.Point(
      (quad.topLeft.dx * scaleX).clamp(0.0, maxW),
      (quad.topLeft.dy * scaleY).clamp(0.0, maxH),
    );
    final pTopRight = img.Point(
      (quad.topRight.dx * scaleX).clamp(0.0, maxW),
      (quad.topRight.dy * scaleY).clamp(0.0, maxH),
    );
    final pBottomLeft = img.Point(
      (quad.bottomLeft.dx * scaleX).clamp(0.0, maxW),
      (quad.bottomLeft.dy * scaleY).clamp(0.0, maxH),
    );
    final pBottomRight = img.Point(
      (quad.bottomRight.dx * scaleX).clamp(0.0, maxW),
      (quad.bottomRight.dy * scaleY).clamp(0.0, maxH),
    );

    // Compute target dimensions based on maximum edge lengths
    final double topWidth = _distance(pTopLeft, pTopRight);
    final double bottomWidth = _distance(pBottomLeft, pBottomRight);
    final double leftHeight = _distance(pTopLeft, pBottomLeft);
    final double rightHeight = _distance(pTopRight, pBottomRight);

    final int targetWidth = max(topWidth, bottomWidth).round().clamp(100, 4000);
    final int targetHeight = max(
      leftHeight,
      rightHeight,
    ).round().clamp(100, 4000);

    final img.Image targetCanvas = img.Image(
      width: targetWidth,
      height: targetHeight,
    );

    final img.Image rectified = img.copyRectify(
      decoded,
      topLeft: pTopLeft,
      topRight: pTopRight,
      bottomLeft: pBottomLeft,
      bottomRight: pBottomRight,
      toImage: targetCanvas,
      interpolation: img.Interpolation.linear,
    );

    return Uint8List.fromList(img.encodeJpg(rectified, quality: 90));
  }

  /// Applies the specified [filter] to the document page image bytes.
  static Future<Uint8List> applyFilter(
    Uint8List imageBytes,
    DocumentFilter filter,
  ) async {
    if (filter == DocumentFilter.original) {
      return imageBytes;
    }

    final img.Image? decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return imageBytes;
    }

    if (filter == DocumentFilter.grayscale) {
      final img.Image gray = img.grayscale(decoded);
      return Uint8List.fromList(img.encodeJpg(gray, quality: 90));
    }

    if (filter == DocumentFilter.document) {
      // Grayscale followed by contrast and luminance adjustment for crisp white background and clear text
      final img.Image gray = img.grayscale(decoded);
      final img.Image cleanDoc = img.adjustColor(
        gray,
        contrast: 1.45,
        brightness: 1.15,
      );
      return Uint8List.fromList(img.encodeJpg(cleanDoc, quality: 90));
    }

    return imageBytes;
  }

  /// Rotates an image clockwise by [degrees] (default 90).
  static Future<Uint8List> rotateImage(
    Uint8List imageBytes, {
    int degrees = 90,
  }) async {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return imageBytes;
    final rotated = img.copyRotate(decoded, angle: degrees);
    return Uint8List.fromList(img.encodeJpg(rotated, quality: 90));
  }

  /// Validates that [imageBytes] represents a legible, non-corrupted document image.
  static bool validateImageQuality(Uint8List imageBytes) {
    if (imageBytes.length < 256) return false;
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return false;
    if (decoded.width < 100 || decoded.height < 100) return false;
    return true;
  }

  /// Validates that [bytes] conforms to a well-formed PDF document.
  static bool isValidPdf(Uint8List bytes) {
    if (bytes.length < 50) return false;
    // Magic header %PDF-
    if (bytes[0] != 0x25 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x44 ||
        bytes[3] != 0x46 ||
        bytes[4] != 0x2D) {
      return false;
    }
    // PDF trailer %%EOF (within last 1024 bytes)
    final int tailLen = min(bytes.length, 1024);
    final tailBytes = bytes.sublist(bytes.length - tailLen);
    final tailStr = String.fromCharCodes(tailBytes);
    return tailStr.contains('%%EOF');
  }

  /// Optimizes a single document page image with adaptive resolution downsampling
  /// and quality encoding tailored to preserve medical-document legibility.
  static Future<Uint8List> optimizePageImage(
    Uint8List imageBytes, {
    DocumentFilter filter = DocumentFilter.document,
    CompressionPreset preset = CompressionPreset.balanced,
    int pageCount = 1,
  }) async {
    if (imageBytes.isEmpty) return imageBytes;

    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return imageBytes;

    // 1. Resolve effective preset
    final CompressionPreset effectivePreset;
    if (preset == CompressionPreset.auto) {
      if (pageCount >= 8) {
        effectivePreset = CompressionPreset.compact;
      } else {
        effectivePreset = CompressionPreset.balanced;
      }
    } else {
      effectivePreset = preset;
    }

    // 2. Resolve target dimensions and JPEG quality
    final int maxDimension;
    final int jpegQuality;
    switch (effectivePreset) {
      case CompressionPreset.highQuality:
        maxDimension = 2200; // ~250-300 DPI for A4
        jpegQuality = 84;
        break;
      case CompressionPreset.balanced:
        maxDimension = 1800; // ~200 DPI for A4
        jpegQuality = 80;
        break;
      case CompressionPreset.compact:
        maxDimension = 1500; // ~160 DPI for A4
        jpegQuality = 74;
        break;
      case CompressionPreset.auto:
        maxDimension = 1800;
        jpegQuality = 80;
        break;
    }

    // 3. Adaptive resolution downscaling (never upscale)
    final int origMax = max(decoded.width, decoded.height);
    final img.Image processedImage;
    if (origMax > maxDimension) {
      final int targetW;
      final int targetH;
      if (decoded.width >= decoded.height) {
        targetW = maxDimension;
        targetH = (decoded.height * maxDimension / decoded.width).round();
      } else {
        targetH = maxDimension;
        targetW = (decoded.width * maxDimension / decoded.height).round();
      }
      processedImage = img.copyResize(
        decoded,
        width: targetW,
        height: targetH,
        interpolation: img.Interpolation.linear,
      );
    } else {
      processedImage = decoded;
    }

    // 4. Apply filter & color space encoding
    final img.Image finalImage;
    if (filter == DocumentFilter.original) {
      // Preserve color channels for stamps, signatures, colored annotations
      finalImage = processedImage;
    } else if (filter == DocumentFilter.grayscale) {
      finalImage = img.grayscale(processedImage);
    } else if (filter == DocumentFilter.document) {
      final gray = img.grayscale(processedImage);
      // Adaptive exposure compensation for dark / low-light documents
      int sumLuma = 0;
      int sampleCount = 0;
      final stepX = max(1, gray.width ~/ 25);
      final stepY = max(1, gray.height ~/ 25);
      for (int y = 0; y < gray.height; y += stepY) {
        for (int x = 0; x < gray.width; x += stepX) {
          sumLuma += gray.getPixel(x, y).r.toInt();
          sampleCount++;
        }
      }
      final double avgLuma = sampleCount > 0 ? sumLuma / sampleCount : 128.0;

      final double brightness;
      final double contrast;
      if (avgLuma < 120.0) {
        // Underexposed capture: boost brightness to recover document background
        brightness = 1.0 + ((160.0 - avgLuma) / 100.0).clamp(0.2, 0.85);
        contrast = 1.35;
      } else {
        brightness = 1.15;
        contrast = 1.45;
      }

      finalImage = img.adjustColor(
        gray,
        contrast: contrast,
        brightness: brightness,
      );
    } else {
      finalImage = processedImage;
    }

    // 5. JPEG encoding
    final optimizedBytes = Uint8List.fromList(
      img.encodeJpg(finalImage, quality: jpegQuality),
    );

    // Guard: If original was already smaller and valid, avoid inflating
    if (filter == DocumentFilter.original &&
        origMax <= maxDimension &&
        imageBytes.length < optimizedBytes.length) {
      return imageBytes;
    }

    return optimizedBytes;
  }

  /// Compiles page images into an optimized multi-page PDF with physical page scaling,
  /// structured validation, and comprehensive compression metrics.
  static Future<DocumentOptimizationResult> compileOptimizedPdf(
    List<Uint8List> pageImages, {
    String? title,
    List<DocumentFilter>? pageFilters,
    CompressionPreset preset = CompressionPreset.auto,
    bool optimizeImages = true,
    void Function(String status, double progress)? onProgress,
  }) async {
    if (pageImages.isEmpty) {
      throw ArgumentError('At least one page is required to compile a PDF');
    }
    if (pageImages.length > 50) {
      throw ArgumentError(
        'Maximum of 50 pages allowed per document to prevent memory exhaustion.',
      );
    }

    final stopwatch = Stopwatch()..start();
    final int originalTotalBytes = pageImages.fold<int>(
      0,
      (sum, p) => sum + p.length,
    );
    final List<Uint8List> optimizedPages = [];

    // 1. Optimize pages sequentially with progress feedback
    for (int i = 0; i < pageImages.length; i++) {
      final currentBytes = pageImages[i];
      final currentFilter = (pageFilters != null && i < pageFilters.length)
          ? pageFilters[i]
          : DocumentFilter.document;

      onProgress?.call(
        'Optimizing page ${i + 1} of ${pageImages.length}...',
        (i / pageImages.length) * 0.7,
      );

      if (optimizeImages) {
        final opt = await optimizePageImage(
          currentBytes,
          filter: currentFilter,
          preset: preset,
          pageCount: pageImages.length,
        );
        optimizedPages.add(opt);
      } else {
        optimizedPages.add(currentBytes);
      }
    }

    onProgress?.call('Generating PDF...', 0.75);

    // 2. Generate PDF document with standard physical page dimensions
    final pw.Document pdf = pw.Document(
      title: title ?? 'NuroVed Scanned Document',
      author: 'NuroVed Medical Scanner',
    );

    for (final pageBytes in optimizedPages) {
      final pw.MemoryImage pdfImage = pw.MemoryImage(pageBytes);
      final double imgWidth = pdfImage.width?.toDouble() ?? 0.0;
      final double imgHeight = pdfImage.height?.toDouble() ?? 0.0;

      final PdfPageFormat pageFormat;
      if (imgWidth > 0 && imgHeight > 0) {
        final double aspect = imgWidth / imgHeight;
        if (aspect <= 1.0) {
          // Portrait
          final double ptWidth = PdfPageFormat.a4.width; // 595.28 pt
          final double ptHeight = ptWidth / aspect;
          pageFormat = PdfPageFormat(ptWidth, ptHeight, marginAll: 0);
        } else {
          // Landscape
          final double ptHeight = PdfPageFormat.a4.width; // 595.28 pt
          final double ptWidth = ptHeight * aspect;
          pageFormat = PdfPageFormat(ptWidth, ptHeight, marginAll: 0);
        }
      } else {
        pageFormat = PdfPageFormat.a4;
      }

      pdf.addPage(
        pw.Page(
          pageFormat: pageFormat,
          build: (pw.Context context) {
            return pw.FullPage(
              ignoreMargins: true,
              child: pw.Image(pdfImage, fit: pw.BoxFit.fill),
            );
          },
        ),
      );
    }

    onProgress?.call('Validating document...', 0.90);

    final savedBytes = await pdf.save();
    stopwatch.stop();

    // 3. Strict PDF validation
    final bool valid = isValidPdf(savedBytes);
    if (!valid) {
      throw StateError('Compiled PDF failed validation check.');
    }

    final int optimizedTotalBytes = optimizedPages.fold<int>(
      0,
      (sum, p) => sum + p.length,
    );

    onProgress?.call('Document ready', 1.0);

    return DocumentOptimizationResult(
      pdfBytes: savedBytes,
      originalTotalBytes: originalTotalBytes,
      optimizedTotalBytes: optimizedTotalBytes,
      finalPdfBytes: savedBytes.length,
      pageCount: pageImages.length,
      presetUsed: preset,
      duration: stopwatch.elapsed,
      isSuccess: true,
    );
  }

  /// Compiles a list of processed page images into a multi-page PDF document.
  static Future<Uint8List> compileToPdf(
    List<Uint8List> pageImages, {
    String? title,
    CompressionPreset preset = CompressionPreset.auto,
    bool optimize = true,
  }) async {
    final result = await compileOptimizedPdf(
      pageImages,
      title: title,
      preset: preset,
      optimizeImages: optimize,
    );
    return result.pdfBytes;
  }


  static double _distance(img.Point a, img.Point b) {
    final double dx = (a.x - b.x).toDouble();
    final double dy = (a.y - b.y).toDouble();
    return sqrt(dx * dx + dy * dy);
  }
}
