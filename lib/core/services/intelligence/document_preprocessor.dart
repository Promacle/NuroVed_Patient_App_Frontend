import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Categorization of text source recognition path.
enum RecognitionType {
  /// Extracted directly from digital PDF text stream without OCR.
  vectorPdf,

  /// Extracted via standard printed OCR engine.
  printed,

  /// Extracted via handwriting stroke-enhanced recognition pass.
  handwritten,

  /// Combined multi-pass or mixed printed-handwritten content.
  hybrid,
}

extension RecognitionTypeExtension on RecognitionType {
  String get value {
    switch (this) {
      case RecognitionType.vectorPdf:
        return 'vector_pdf';
      case RecognitionType.printed:
        return 'printed';
      case RecognitionType.handwritten:
        return 'handwritten';
      case RecognitionType.hybrid:
        return 'hybrid';
    }
  }

  static RecognitionType fromString(String? val) {
    switch (val?.toLowerCase()) {
      case 'vector_pdf':
        return RecognitionType.vectorPdf;
      case 'handwritten':
        return RecognitionType.handwritten;
      case 'hybrid':
        return RecognitionType.hybrid;
      case 'printed':
      default:
        return RecognitionType.printed;
    }
  }
}

/// Factual evaluation of document image capture quality.
@immutable
class ImageQualityAssessment {
  final int width;
  final int height;
  final double blurScore;
  final double contrastScore;
  final bool isBlurry;
  final bool isLowContrast;
  final bool isLowResolution;
  final String? recommendation;

  const ImageQualityAssessment({
    required this.width,
    required this.height,
    required this.blurScore,
    required this.contrastScore,
    required this.isBlurry,
    required this.isLowContrast,
    required this.isLowResolution,
    this.recommendation,
  });

  bool get isAcceptable => !isBlurry && !isLowContrast && !isLowResolution;

  factory ImageQualityAssessment.empty() {
    return const ImageQualityAssessment(
      width: 0,
      height: 0,
      blurScore: 0,
      contrastScore: 0,
      isBlurry: false,
      isLowContrast: false,
      isLowResolution: false,
      recommendation: null,
    );
  }

  Map<String, dynamic> toMap() => {
    'width': width,
    'height': height,
    'blur_score': blurScore,
    'contrast_score': contrastScore,
    'is_blurry': isBlurry,
    'is_low_contrast': isLowContrast,
    'is_low_resolution': isLowResolution,
    'recommendation': recommendation,
  };
}

/// On-device deterministic image preprocessing and quality analyzer.
///
/// Implements edge-gradient sharpness estimation (Laplacian variance approximation)
/// and adaptive luminance contrast stretching to enhance faint ink strokes in
/// doctor prescriptions and clinical notes without cloud AI.
class DocumentPreprocessor {
  DocumentPreprocessor._();

  static const double kMinBlurScore = 12.0;
  static const double kMinContrastStdDev = 18.0;
  static const int kMinDimension = 280;

  /// Evaluates capture quality metrics (blur, contrast, resolution) on [imageBytes].
  static Future<ImageQualityAssessment> assessQuality(
    Uint8List imageBytes,
  ) async {
    if (imageBytes.isEmpty) {
      return ImageQualityAssessment.empty();
    }

    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return ImageQualityAssessment.empty();
    }

    final width = decoded.width;
    final height = decoded.height;
    final bool isLowResolution = width < kMinDimension || height < kMinDimension;

    // Sample down large images for sub-millisecond evaluation
    final img.Image evalImage;
    if (width > 800 || height > 800) {
      final double scale = 600 / max(width, height);
      evalImage = img.copyResize(
        decoded,
        width: (width * scale).round(),
        height: (height * scale).round(),
      );
    } else {
      evalImage = decoded;
    }

    final gray = img.grayscale(evalImage);
    final int pixelCount = gray.width * gray.height;

    // 1. Contrast Standard Deviation
    double sumLuma = 0.0;
    for (int y = 0; y < gray.height; y++) {
      for (int x = 0; x < gray.width; x++) {
        final p = gray.getPixel(x, y);
        sumLuma += p.r;
      }
    }
    final double meanLuma = sumLuma / pixelCount;

    double varianceSum = 0.0;
    for (int y = 0; y < gray.height; y++) {
      for (int x = 0; x < gray.width; x++) {
        final p = gray.getPixel(x, y);
        final diff = p.r - meanLuma;
        varianceSum += diff * diff;
      }
    }
    final double contrastScore = sqrt(varianceSum / pixelCount);
    final bool isLowContrast = contrastScore < kMinContrastStdDev;

    // 2. Sharpness / Blur Score via Finite Difference Gradient Variance
    double gradSum = 0.0;
    int edgeCount = 0;
    for (int y = 1; y < gray.height - 1; y += 2) {
      for (int x = 1; x < gray.width - 1; x += 2) {
        final center = gray.getPixel(x, y).r;
        final left = gray.getPixel(x - 1, y).r;
        final right = gray.getPixel(x + 1, y).r;
        final up = gray.getPixel(x, y - 1).r;
        final down = gray.getPixel(x, y + 1).r;

        // Discrete Laplacian approximation: 4*center - left - right - up - down
        final lap = (4 * center - left - right - up - down).abs();
        gradSum += lap;
        edgeCount++;
      }
    }
    final double blurScore = edgeCount > 0 ? (gradSum / edgeCount) : 0.0;
    final bool isBlurry = blurScore < kMinBlurScore;

    String? recommendation;
    if (isLowResolution) {
      recommendation = 'Hold camera closer to document for higher resolution.';
    } else if (isBlurry && isLowContrast) {
      recommendation =
          'Document appears blurry with poor lighting. Hold steady in bright light.';
    } else if (isBlurry) {
      recommendation =
          'Document appears blurry. Hold camera steady or tap to focus.';
    } else if (isLowContrast) {
      recommendation =
          'Low contrast detected. Ensure adequate, even lighting without glare.';
    }

    return ImageQualityAssessment(
      width: width,
      height: height,
      blurScore: blurScore,
      contrastScore: contrastScore,
      isBlurry: isBlurry,
      isLowContrast: isLowContrast,
      isLowResolution: isLowResolution,
      recommendation: recommendation,
    );
  }

  /// Adaptively enhances faint ink strokes in [imageBytes] for handwriting recognition.
  ///
  /// Normalizes background paper variations, emphasizes dark ink strokes, and
  /// performs adaptive contrast stretching to improve OCR yield on handwritten
  /// doctor notes and prescriptions.
  static Future<Uint8List> enhanceForHandwriting(Uint8List imageBytes) async {
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) {
      return imageBytes;
    }

    // 1. Grayscale conversion
    final gray = img.grayscale(decoded);

    // 2. Compute min/max percentiles for robust contrast stretching (ignore extreme 2% noise)
    final histogram = List<int>.filled(256, 0);
    for (final pixel in gray) {
      final luma = pixel.r.toInt().clamp(0, 255);
      histogram[luma]++;
    }

    final totalPixels = gray.width * gray.height;
    final lowCutoff = (totalPixels * 0.02).toInt();
    final highCutoff = (totalPixels * 0.98).toInt();

    int acc = 0;
    int minVal = 0;
    int maxVal = 255;

    for (int i = 0; i < 256; i++) {
      acc += histogram[i];
      if (acc >= lowCutoff && minVal == 0) {
        minVal = i;
      }
      if (acc >= highCutoff) {
        maxVal = i;
        break;
      }
    }

    if (maxVal <= minVal) {
      maxVal = 255;
      minVal = 0;
    }

    // 3. Contrast stretch & stroke emphasis
    final range = maxVal - minVal;
    for (int y = 0; y < gray.height; y++) {
      for (int x = 0; x < gray.width; x++) {
        final p = gray.getPixel(x, y);
        final rawLuma = p.r.toInt();

        // Stretched value
        final stretched = ((rawLuma - minVal) * 255 / range).clamp(0, 255);

        // Apply non-linear curve to preserve dark ink strokes while whitening background
        final double normalized = stretched / 255.0;
        final double gammaAdjusted = pow(normalized, 1.35) * 255.0;
        final int finalVal = gammaAdjusted.round().clamp(0, 255);

        gray.setPixelRgb(x, y, finalVal, finalVal, finalVal);
      }
    }

    return Uint8List.fromList(img.encodeJpg(gray, quality: 90));
  }
}
