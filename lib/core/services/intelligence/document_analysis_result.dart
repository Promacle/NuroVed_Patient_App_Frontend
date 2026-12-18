import 'package:flutter/foundation.dart';
import 'clinical_extraction_models.dart';

/// Current lifecycle status of an asynchronous document analysis job.
enum AnalysisStatus { idle, analyzing, completed, failed }

/// Confidence rating based on the presence and consistency of textual evidence.
enum ConfidenceLevel { high, medium, low, unknown }

/// Result of document classification identifying the clinical or administrative category.
@immutable
class DocumentClassification {
  /// Detailed clinical category: e.g. "Lab", "Prescription", "Doctor's Visit",
  /// "Imaging", "Vaccination", "Discharge Summary", "Medical Bill", "Other".
  final String category;

  /// Canonical NuroVed record type: "Medical Records", "Vaccinations", "Bills", or "Lab".
  final String mappedRecordType;

  /// Confidence score of the classification.
  final ConfidenceLevel confidence;

  /// Factual evidence keywords identified in the document content.
  final List<String> evidenceKeywords;

  const DocumentClassification({
    required this.category,
    required this.mappedRecordType,
    required this.confidence,
    this.evidenceKeywords = const [],
  });

  factory DocumentClassification.unknown() {
    return const DocumentClassification(
      category: 'Other',
      mappedRecordType: 'Medical Records',
      confidence: ConfidenceLevel.unknown,
    );
  }
}

/// Extracted factual metadata fields suggested for the medical record.
@immutable
class ExtractedMetadata {
  final String? suggestedTitle;
  final DateTime? documentDate;
  final String? formattedDate;
  final String? providerName;
  final String? doctorName;
  final String? detectedPatientName;
  final String? shortDescription;
  final ConfidenceLevel confidence;

  const ExtractedMetadata({
    this.suggestedTitle,
    this.documentDate,
    this.formattedDate,
    this.providerName,
    this.doctorName,
    this.detectedPatientName,
    this.shortDescription,
    this.confidence = ConfidenceLevel.unknown,
  });

  factory ExtractedMetadata.empty() {
    return const ExtractedMetadata();
  }

  bool get hasAnyField =>
      suggestedTitle != null ||
      documentDate != null ||
      providerName != null ||
      doctorName != null ||
      shortDescription != null;
}

/// Consolidated typed result of on-device document intelligence analysis.
@immutable
class DocumentAnalysisResult {
  final AnalysisStatus status;
  final String? rawText;
  final DocumentClassification classification;
  final ExtractedMetadata metadata;
  final ExtractedDocumentData? clinicalData;
  final bool patientNameMismatch;
  final String? detectedMismatchName;
  final String? errorMessage;

  const DocumentAnalysisResult({
    required this.status,
    this.rawText,
    required this.classification,
    required this.metadata,
    this.clinicalData,
    this.patientNameMismatch = false,
    this.detectedMismatchName,
    this.errorMessage,
  });

  factory DocumentAnalysisResult.idle() {
    return DocumentAnalysisResult(
      status: AnalysisStatus.idle,
      classification: DocumentClassification.unknown(),
      metadata: ExtractedMetadata.empty(),
    );
  }

  factory DocumentAnalysisResult.analyzing() {
    return DocumentAnalysisResult(
      status: AnalysisStatus.analyzing,
      classification: DocumentClassification.unknown(),
      metadata: ExtractedMetadata.empty(),
    );
  }

  factory DocumentAnalysisResult.failed(String message) {
    return DocumentAnalysisResult(
      status: AnalysisStatus.failed,
      classification: DocumentClassification.unknown(),
      metadata: ExtractedMetadata.empty(),
      errorMessage: message,
    );
  }
}
