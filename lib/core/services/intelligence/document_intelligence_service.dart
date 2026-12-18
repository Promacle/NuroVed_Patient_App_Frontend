import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../utils/app_logger.dart';
import '../../utils/platform_file.dart';
import 'clinical_data_extractor.dart';
import 'clinical_extraction_models.dart';
import 'document_analysis_result.dart';
import 'document_classifier.dart';
import 'metadata_extractor.dart';
import 'ocr_engine.dart';
import 'pdf_text_extractor.dart';

import 'document_preprocessor.dart';

/// Orchestrates on-device medical document intelligence analysis.
///
/// Coordinates selectable PDF extraction, on-device OCR, document classification,
/// metadata extraction, and family profile name verification.
class DocumentIntelligenceService {
  static DocumentIntelligenceService _instance =
      DocumentIntelligenceService._internal();

  static DocumentIntelligenceService get instance => _instance;

  factory DocumentIntelligenceService({OcrEngine? ocrEngine}) {
    if (ocrEngine != null) {
      _instance = DocumentIntelligenceService._internal(ocrEngine: ocrEngine);
    }
    return _instance;
  }

  final OcrEngine _ocrEngine;

  DocumentIntelligenceService._internal({OcrEngine? ocrEngine})
    : _ocrEngine = ocrEngine ?? MlKitOcrEngine();

  /// Resets instance for testing with a mock OCR engine.
  static void resetForTesting({OcrEngine? ocrEngine}) {
    _instance = DocumentIntelligenceService._internal(
      ocrEngine: ocrEngine ?? MockOcrEngine(),
    );
  }

  /// Analyzes the given [file] asynchronously on-device.
  ///
  /// [selectedProfileName] is the name of the currently active family profile.
  /// [onProgress] receives truthful progress updates through explicit clinical stages.
  /// Returns a typed [DocumentAnalysisResult] with editable suggestions.
  Future<DocumentAnalysisResult> analyzeDocument(
    AppPlatformFile file, {
    String? selectedProfileName,
    void Function(String stage, {int? currentPage, int? totalPages})? onProgress,
  }) async {
    try {
      if (file.size <= 0) {
        return DocumentAnalysisResult.failed('Document file is empty');
      }

      onProgress?.call('Preparing document...');

      String extractedText = '';

      // 1. Text-based PDF extraction or Scanned PDF image OCR fallback
      if (file.isPdf) {
        Uint8List? pdfBytes = file.bytes;
        if ((pdfBytes == null || pdfBytes.isEmpty) &&
            file.path != null &&
            !kIsWeb) {
          final fileOnDisk = File(file.path!);
          if (await fileOnDisk.exists()) {
            pdfBytes = await fileOnDisk.readAsBytes();
          }
        }

        if (pdfBytes != null && pdfBytes.isNotEmpty) {
          // Attempt selectable text extraction first
          extractedText = PdfTextExtractor.extractText(pdfBytes);

          // If selectable text is empty or contains only page markers, check for embedded scanned raster pages
          final nonMarkerText = extractedText.replaceAll(RegExp(r'---\s*Page\s*\d+\s*---'), '').trim();
          if (nonMarkerText.isEmpty) {
            final pageImages = PdfTextExtractor.extractEmbeddedImages(pdfBytes);
            if (pageImages.isNotEmpty) {
              final buffer = StringBuffer();
              for (int i = 0; i < pageImages.length; i++) {
                final pageNum = i + 1;
                final totalPages = pageImages.length;

                onProgress?.call(
                  'Reading printed text...',
                  currentPage: pageNum,
                  totalPages: totalPages,
                );

                String pageText = await _ocrEngine.recognizeTextFromBytes(
                  pageImages[i],
                );

                // Handwriting enhancement pass if initial OCR is sparse or mentions Rx/doctor notes
                if (pageText.length < 50 ||
                    pageText.toLowerCase().contains('rx') ||
                    pageText.toLowerCase().contains('tab') ||
                    pageText.toLowerCase().contains('dr.')) {
                  onProgress?.call(
                    'Recognizing handwritten information...',
                    currentPage: pageNum,
                    totalPages: totalPages,
                  );

                  try {
                    final enhancedBytes =
                        await DocumentPreprocessor.enhanceForHandwriting(
                          pageImages[i],
                        );
                    final hwText = await _ocrEngine.recognizeTextFromBytes(
                      enhancedBytes,
                    );
                    if (hwText.trim().length > pageText.trim().length) {
                      pageText = hwText;
                    }
                  } catch (_) {}
                }

                if (pageText.trim().isNotEmpty) {
                  if (pageImages.length > 1) {
                    buffer.writeln('--- Page $pageNum ---');
                  }
                  buffer.writeln(pageText.trim());
                }
              }
              extractedText = buffer.toString().trim();
            }
          }
        }
      }

      // 2. Image OCR extraction
      if (extractedText.isEmpty && file.isImage) {
        onProgress?.call(
          'Reading printed text...',
          currentPage: 1,
          totalPages: 1,
        );

        if (file.bytes != null && file.bytes!.isNotEmpty) {
          extractedText = await _ocrEngine.recognizeTextFromBytes(file.bytes!);

          // Adaptive handwriting stroke enhancement pass
          if (extractedText.length < 60 ||
              extractedText.toLowerCase().contains('rx') ||
              extractedText.toLowerCase().contains('dr')) {
            onProgress?.call(
              'Recognizing handwritten information...',
              currentPage: 1,
              totalPages: 1,
            );

            try {
              final enhancedBytes =
                  await DocumentPreprocessor.enhanceForHandwriting(file.bytes!);
              final hwText = await _ocrEngine.recognizeTextFromBytes(
                enhancedBytes,
              );
              if (hwText.trim().length > extractedText.trim().length) {
                extractedText = hwText;
              }
            } catch (_) {}
          }
        } else if (file.path != null && !kIsWeb) {
          extractedText = await _ocrEngine.recognizeTextFromFile(file.path!);
        }
      }

      // 3. Handle unreadable or empty document content gracefully
      if (extractedText.trim().isEmpty) {
        onProgress?.call('Completed');
        return DocumentAnalysisResult(
          status: AnalysisStatus.completed,
          rawText: '',
          classification: DocumentClassification(
            category: 'Other',
            mappedRecordType: 'Medical Records',
            confidence: ConfidenceLevel.unknown,
          ),
          metadata: ExtractedMetadata(),
          clinicalData: ExtractedDocumentData(
            extractionStatus: 'empty',
            documentCategory: 'Other',
            documentTitle: 'Other',
          ),
        );
      }

      // 4. Document classification
      final classification = DocumentClassifier.classify(
        extractedText,
        fileName: file.name,
      );

      // 5. Full Clinical & Identity Extraction
      onProgress?.call('Extracting medical details...');
      final clinicalData = ClinicalDataExtractor.extractAll(
        text: extractedText,
        classification: classification,
        fileName: file.name,
        fileBytes: file.bytes,
        selectedProfileName: selectedProfileName,
      );

      // 6. Metadata extraction
      onProgress?.call('Validating extracted information...');
      final metadata = MetadataExtractor.extract(
        text: extractedText,
        classification: classification,
        selectedProfileName: selectedProfileName,
      );

      // 7. Patient profile alignment check
      final bool isMismatch = _checkPatientNameMismatch(
        detectedName: clinicalData.patientName ?? metadata.detectedPatientName,
        selectedProfileName: selectedProfileName,
      );

      onProgress?.call('Completed');

      return DocumentAnalysisResult(
        status: AnalysisStatus.completed,
        rawText: extractedText,
        classification: classification,
        metadata: metadata,
        clinicalData: clinicalData,
        patientNameMismatch: isMismatch,
        detectedMismatchName: isMismatch
            ? (clinicalData.patientName ?? metadata.detectedPatientName)
            : null,
      );
    } catch (e, stack) {
      AppLogger.warning(
        '[DocumentIntelligenceService] Analysis error',
        e,
        stack,
      );
      return DocumentAnalysisResult.failed(
        'Document analysis failed. Please verify document details manually.',
      );
    }
  }

  static bool _checkPatientNameMismatch({
    required String? detectedName,
    required String? selectedProfileName,
  }) {
    if (detectedName == null ||
        detectedName.trim().isEmpty ||
        selectedProfileName == null ||
        selectedProfileName.trim().isEmpty) {
      return false;
    }

    final cleanDetected = detectedName.toLowerCase().replaceAll(
      RegExp(r'[^\w\s]'),
      '',
    );
    final cleanSelected = selectedProfileName.toLowerCase().replaceAll(
      RegExp(r'[^\w\s]'),
      '',
    );

    final detectedTokens = cleanDetected.split(RegExp(r'\s+'));
    final selectedTokens = cleanSelected.split(RegExp(r'\s+'));

    // Check if any significant token matches
    for (final s in selectedTokens) {
      if (s.length >= 3 && detectedTokens.contains(s)) {
        return false; // Found matching name token
      }
    }

    return true; // No common name token found
  }
}
