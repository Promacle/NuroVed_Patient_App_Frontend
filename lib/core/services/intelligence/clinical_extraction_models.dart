import 'package:flutter/foundation.dart';

/// Distinct deterministic attention indicator states as specified in Phase 2.
enum AttentionIndicatorLevel {
  /// Explicit critical marker or urgent instruction detected.
  urgent,

  /// Supported rule identified an explicitly abnormal marker or finding requiring follow-up.
  reviewRecommended,

  /// No supported alert found. Note: Never implies report is normal or patient is healthy.
  noneDetected,
}

/// Qualitative extraction review status (no fabricated numerical percentages).
enum ExtractionStatus { needsReview, confirmed, notFound }

/// Detailed field-level review and confidence state.
enum FieldReviewState {
  highConfidence,
  needsReview,
  notDetected,
  unreadable,
  conflictingValues,
  confirmedByPatient,
}

extension FieldReviewStateExtension on FieldReviewState {
  String get displayName {
    switch (this) {
      case FieldReviewState.highConfidence:
        return 'Verified';
      case FieldReviewState.needsReview:
        return 'Needs Review';
      case FieldReviewState.notDetected:
        return 'Not Found';
      case FieldReviewState.unreadable:
        return 'Unreadable Handwriting';
      case FieldReviewState.conflictingValues:
        return 'Conflicting Values';
      case FieldReviewState.confirmedByPatient:
        return 'Confirmed by Patient';
    }
  }
}

/// Explanation for why an attention indicator appeared, with provenance.
@immutable
class AttentionIndicatorReason {
  final String message;
  final String? sourceSnippet;
  final bool isExplicitWarning;

  const AttentionIndicatorReason({
    required this.message,
    this.sourceSnippet,
    this.isExplicitWarning = false,
  });

  Map<String, dynamic> toMap() => {
    'message': message,
    'source_snippet': sourceSnippet,
    'is_explicit_warning': isExplicitWarning,
  };

  factory AttentionIndicatorReason.fromMap(Map<String, dynamic> map) {
    return AttentionIndicatorReason(
      message: map['message']?.toString() ?? '',
      sourceSnippet: map['source_snippet']?.toString(),
      isExplicitWarning: map['is_explicit_warning'] == true,
    );
  }
}

/// Consolidated attention indicator result.
@immutable
class AttentionIndicatorResult {
  final AttentionIndicatorLevel level;
  final List<AttentionIndicatorReason> reasons;
  final List<String> printedWarnings;

  const AttentionIndicatorResult({
    required this.level,
    this.reasons = const [],
    this.printedWarnings = const [],
  });

  factory AttentionIndicatorResult.none() {
    return const AttentionIndicatorResult(
      level: AttentionIndicatorLevel.noneDetected,
      reasons: [],
      printedWarnings: [],
    );
  }

  Map<String, dynamic> toMap() => {
    'level': level.name,
    'reasons': reasons.map((r) => r.toMap()).toList(),
    'printed_warnings': printedWarnings,
  };

  factory AttentionIndicatorResult.fromMap(Map<String, dynamic> map) {
    final levelStr = map['level']?.toString() ?? 'noneDetected';
    final level = AttentionIndicatorLevel.values.firstWhere(
      (l) => l.name == levelStr,
      orElse: () => AttentionIndicatorLevel.noneDetected,
    );
    final rawReasons = map['reasons'] as List<dynamic>? ?? [];
    final reasons = rawReasons
        .map(
          (r) => AttentionIndicatorReason.fromMap(
            Map<String, dynamic>.from(r as Map),
          ),
        )
        .toList();
    final printed =
        (map['printed_warnings'] as List<dynamic>?)
            ?.map((p) => p.toString())
            .toList() ??
        [];

    return AttentionIndicatorResult(
      level: level,
      reasons: reasons,
      printedWarnings: printed,
    );
  }
}

/// Structured laboratory test result preserving units, ranges, and precision.
@immutable
class LabTestResult {
  final String testName;
  final String value;
  final double? numericValue;
  final String? unit;
  final String? referenceRange;
  final String? flag; // e.g. "HIGH", "LOW", "ABNORMAL", "POSITIVE", "*"
  final bool isAbnormal;
  final bool isCritical;
  final String? sourceSnippet;

  const LabTestResult({
    required this.testName,
    required this.value,
    this.numericValue,
    this.unit,
    this.referenceRange,
    this.flag,
    this.isAbnormal = false,
    this.isCritical = false,
    this.sourceSnippet,
  });

  Map<String, dynamic> toMap() => {
    'test_name': testName,
    'value': value,
    'numeric_value': numericValue,
    'unit': unit,
    'reference_range': referenceRange,
    'flag': flag,
    'is_abnormal': isAbnormal,
    'is_critical': isCritical,
    'source_snippet': sourceSnippet,
  };

  factory LabTestResult.fromMap(Map<String, dynamic> map) {
    return LabTestResult(
      testName: map['test_name']?.toString() ?? '',
      value: map['value']?.toString() ?? '',
      numericValue: map['numeric_value'] != null
          ? (map['numeric_value'] as num).toDouble()
          : null,
      unit: map['unit']?.toString(),
      referenceRange: map['reference_range']?.toString(),
      flag: map['flag']?.toString(),
      isAbnormal: map['is_abnormal'] == true,
      isCritical: map['is_critical'] == true,
      sourceSnippet: map['source_snippet']?.toString(),
    );
  }
}

/// Extracted prescription medicine with dosage, frequency, and duration.
@immutable
class MedicationItem {
  final String name;
  final String? dosage;
  final String? frequency;
  final String? duration;
  final String? instructions;
  final String? sourceSnippet;

  const MedicationItem({
    required this.name,
    this.dosage,
    this.frequency,
    this.duration,
    this.instructions,
    this.sourceSnippet,
  });

  Map<String, dynamic> toMap() => {
    'name': name,
    'dosage': dosage,
    'frequency': frequency,
    'duration': duration,
    'instructions': instructions,
    'source_snippet': sourceSnippet,
  };

  factory MedicationItem.fromMap(Map<String, dynamic> map) {
    return MedicationItem(
      name: map['name']?.toString() ?? '',
      dosage: map['dosage']?.toString(),
      frequency: map['frequency']?.toString(),
      duration: map['duration']?.toString(),
      instructions: map['instructions']?.toString(),
      sourceSnippet: map['source_snippet']?.toString(),
    );
  }
}

/// Clinical diagnosis, impression, recommendation, or follow-up instruction.
@immutable
class ClinicalFinding {
  final String
  category; // 'diagnosis', 'impression', 'recommendation', 'follow_up'
  final String text;
  final bool isNegated;
  final String? sourceSnippet;

  const ClinicalFinding({
    required this.category,
    required this.text,
    this.isNegated = false,
    this.sourceSnippet,
  });

  Map<String, dynamic> toMap() => {
    'category': category,
    'text': text,
    'is_negated': isNegated,
    'source_snippet': sourceSnippet,
  };

  factory ClinicalFinding.fromMap(Map<String, dynamic> map) {
    return ClinicalFinding(
      category: map['category']?.toString() ?? 'diagnosis',
      text: map['text']?.toString() ?? '',
      isNegated: map['is_negated'] == true,
      sourceSnippet: map['source_snippet']?.toString(),
    );
  }
}

/// Structured representation of a candidate date extracted from any page of a document.
@immutable
class ExtractedDateCandidate {
  final DateTime? date;
  final String rawText;
  final int pageNumber;
  final String? nearbyLabel;
  final String? sourceSnippet;
  final String extractionMethod; // e.g. 'regex_dd_mm_yyyy', 'ocr_regex', etc.
  final FieldReviewState reviewState;
  final String semanticType; // 'encounterDate', 'consultationDate', 'appointmentDate', 'reportDate', 'prescriptionDate', 'sampleDate', 'investigationDate', 'resultDate', 'admissionDate', 'dischargeDate', 'followUpDate', 'historicalDate', 'unknownDate'
  final bool isAmbiguous;

  const ExtractedDateCandidate({
    this.date,
    required this.rawText,
    this.pageNumber = 1,
    this.nearbyLabel,
    this.sourceSnippet,
    this.extractionMethod = 'regex',
    this.reviewState = FieldReviewState.needsReview,
    this.semanticType = 'unknownDate',
    this.isAmbiguous = false,
  });

  Map<String, dynamic> toMap() => {
    'date': date?.toIso8601String(),
    'raw_text': rawText,
    'page_number': pageNumber,
    'nearby_label': nearbyLabel,
    'source_snippet': sourceSnippet,
    'extraction_method': extractionMethod,
    'review_state': reviewState.name,
    'semantic_type': semanticType,
    'is_ambiguous': isAmbiguous,
  };

  factory ExtractedDateCandidate.fromMap(Map<String, dynamic> map) {
    final reviewStr = map['review_state']?.toString() ?? 'needsReview';
    final reviewState = FieldReviewState.values.firstWhere(
      (s) => s.name == reviewStr,
      orElse: () => FieldReviewState.needsReview,
    );
    return ExtractedDateCandidate(
      date: map['date'] != null
          ? DateTime.tryParse(map['date'].toString())
          : null,
      rawText: map['raw_text']?.toString() ?? '',
      pageNumber: map['page_number'] is int ? map['page_number'] as int : 1,
      nearbyLabel: map['nearby_label']?.toString(),
      sourceSnippet: map['source_snippet']?.toString(),
      extractionMethod: map['extraction_method']?.toString() ?? 'regex',
      reviewState: reviewState,
      semanticType: map['semantic_type']?.toString() ?? 'unknownDate',
      isAmbiguous: map['is_ambiguous'] == true,
    );
  }
}

/// Provenance tracking for an individual extracted metadata field.
@immutable
class ProvenanceRecord {
  final String fieldName;
  final String? extractedValue;
  final String? userValue;
  final String
  method; // 'regex_pattern', 'table_column', 'header_scan', 'keyword_dict'
  final ExtractionStatus status;
  final FieldReviewState reviewState;
  final String? recognitionType; // 'vector_pdf', 'printed', 'handwritten', 'hybrid'
  final int? pageNumber;
  final double? confidence;
  final String? sourceSnippet;
  final bool isConfirmed;
  final DateTime? confirmedAt;

  const ProvenanceRecord({
    required this.fieldName,
    this.extractedValue,
    this.userValue,
    required this.method,
    this.status = ExtractionStatus.needsReview,
    this.reviewState = FieldReviewState.needsReview,
    this.recognitionType,
    this.pageNumber,
    this.confidence,
    this.sourceSnippet,
    this.isConfirmed = false,
    this.confirmedAt,
  });

  String get effectiveValue => (userValue != null && userValue!.isNotEmpty)
      ? userValue!
      : (extractedValue ?? '');

  ProvenanceRecord copyWith({
    String? userValue,
    bool? isConfirmed,
    ExtractionStatus? status,
    FieldReviewState? reviewState,
    String? recognitionType,
    int? pageNumber,
    double? confidence,
    DateTime? confirmedAt,
  }) {
    return ProvenanceRecord(
      fieldName: fieldName,
      extractedValue: extractedValue,
      userValue: userValue ?? this.userValue,
      method: method,
      status: status ?? this.status,
      reviewState: reviewState ?? this.reviewState,
      recognitionType: recognitionType ?? this.recognitionType,
      pageNumber: pageNumber ?? this.pageNumber,
      confidence: confidence ?? this.confidence,
      sourceSnippet: sourceSnippet,
      isConfirmed: isConfirmed ?? this.isConfirmed,
      confirmedAt: confirmedAt ?? this.confirmedAt,
    );
  }

  Map<String, dynamic> toMap() => {
    'field_name': fieldName,
    'extracted_value': extractedValue,
    'user_value': userValue,
    'method': method,
    'status': status.name,
    'review_state': reviewState.name,
    'recognition_type': recognitionType,
    'page_number': pageNumber,
    'confidence': confidence,
    'source_snippet': sourceSnippet,
    'is_confirmed': isConfirmed,
    'confirmed_at': confirmedAt?.toIso8601String(),
  };

  factory ProvenanceRecord.fromMap(Map<String, dynamic> map) {
    final statusStr = map['status']?.toString() ?? 'needsReview';
    final status = ExtractionStatus.values.firstWhere(
      (s) => s.name == statusStr,
      orElse: () => ExtractionStatus.needsReview,
    );
    final reviewStr = map['review_state']?.toString() ?? 'needsReview';
    final reviewState = FieldReviewState.values.firstWhere(
      (s) => s.name == reviewStr,
      orElse: () => FieldReviewState.needsReview,
    );
    return ProvenanceRecord(
      fieldName: map['field_name']?.toString() ?? '',
      extractedValue: map['extracted_value']?.toString(),
      userValue: map['user_value']?.toString(),
      method: map['method']?.toString() ?? 'unknown',
      status: status,
      reviewState: reviewState,
      recognitionType: map['recognition_type']?.toString(),
      pageNumber: map['page_number'] is int ? map['page_number'] as int : null,
      confidence: map['confidence'] != null
          ? (map['confidence'] as num).toDouble()
          : null,
      sourceSnippet: map['source_snippet']?.toString(),
      isConfirmed: map['is_confirmed'] == true,
      confirmedAt: map['confirmed_at'] != null
          ? DateTime.tryParse(map['confirmed_at'].toString())
          : null,
    );
  }
}

/// Comprehensive structured medical document intelligence container.
@immutable
class ExtractedDocumentData {
  final String? patientName;
  final String? patientAge;
  final String? patientSex;
  final String? patientDob;
  final String? patientUhid;
  final String? providerName;
  final String? providerAddress;
  final String? providerContact;
  final String? doctorName;
  final String? doctorSpeciality;
  final String? doctorRegNo;
  final String? orderingDoctor;
  final String? issuingDepartment;
  final String documentCategory;
  final String? documentTitle;
  final DateTime? reportDate;
  final String? rawReportDateText;
  final bool isDateAmbiguous;
  final DateTime? consultationDate;
  final DateTime? encounterDate;
  final DateTime? appointmentDate;
  final DateTime? prescriptionDate;
  final DateTime? sampleDate;
  final DateTime? investigationDate;
  final DateTime? resultDate;
  final DateTime? admissionDate;
  final DateTime? dischargeDate;
  final DateTime? followUpDate;
  final DateTime? uploadedAt;
  final String? dateExplanation;
  final Map<String, FieldReviewState> fieldStates;
  final int? pageCount;
  final String? summary;
  final String extractionStatus;
  final bool patientNameMismatch;
  final List<LabTestResult> labResults;
  final List<MedicationItem> medications;
  final List<ClinicalFinding> findings;
  final AttentionIndicatorResult attentionResult;
  final Map<String, ProvenanceRecord> provenance;
  final List<ExtractedDateCandidate> allCandidateDates;
  final String? fileHash;

  const ExtractedDocumentData({
    this.patientName,
    this.patientAge,
    this.patientSex,
    this.patientDob,
    this.patientUhid,
    this.providerName,
    this.providerAddress,
    this.providerContact,
    this.doctorName,
    this.doctorSpeciality,
    this.doctorRegNo,
    this.orderingDoctor,
    this.issuingDepartment,
    this.documentCategory = 'Other',
    this.documentTitle,
    this.reportDate,
    this.rawReportDateText,
    this.isDateAmbiguous = false,
    this.consultationDate,
    this.encounterDate,
    this.appointmentDate,
    this.prescriptionDate,
    this.sampleDate,
    this.investigationDate,
    this.resultDate,
    this.admissionDate,
    this.dischargeDate,
    this.followUpDate,
    this.uploadedAt,
    this.dateExplanation,
    this.fieldStates = const {},
    this.pageCount,
    this.summary,
    this.extractionStatus = 'completed',
    this.patientNameMismatch = false,
    this.labResults = const [],
    this.medications = const [],
    this.findings = const [],
    this.attentionResult = const AttentionIndicatorResult(
      level: AttentionIndicatorLevel.noneDetected,
    ),
    this.provenance = const {},
    this.allCandidateDates = const [],
    this.fileHash,
  });

  bool get hasClinicalData =>
      labResults.isNotEmpty || medications.isNotEmpty || findings.isNotEmpty;

  /// Whether there is a confirmed clinical encounter/event date (consultation, prescription, sample, investigation, admission, appointment).
  bool get hasConfirmedEncounterDate =>
      (encounterDate != null ||
          consultationDate != null ||
          appointmentDate != null ||
          prescriptionDate != null ||
          sampleDate != null ||
          investigationDate != null ||
          admissionDate != null) &&
      !isDateAmbiguous;

  /// Clinical date priority: encounter > consultation > appointment > prescription > sample > investigation > admission > report > result.
  /// Strictly excludes upload date (uploadedAt) so upload timestamps are never misattributed as encounter events.
  DateTime? get effectiveMedicalDate {
    return encounterDate ??
        consultationDate ??
        appointmentDate ??
        prescriptionDate ??
        admissionDate ??
        reportDate ??
        resultDate ??
        sampleDate ??
        investigationDate;
  }

  /// Whether a trustworthy medical date was extracted without ambiguity.
  bool get isMedicalDateVerified =>
      effectiveMedicalDate != null && !isDateAmbiguous;

  ExtractedDocumentData copyWith({
    String? patientName,
    String? patientAge,
    String? patientSex,
    String? patientDob,
    String? patientUhid,
    String? providerName,
    String? providerAddress,
    String? providerContact,
    String? doctorName,
    String? doctorSpeciality,
    String? doctorRegNo,
    String? orderingDoctor,
    String? issuingDepartment,
    String? documentCategory,
    String? documentTitle,
    DateTime? reportDate,
    String? rawReportDateText,
    bool? isDateAmbiguous,
    DateTime? consultationDate,
    DateTime? encounterDate,
    DateTime? appointmentDate,
    DateTime? prescriptionDate,
    DateTime? sampleDate,
    DateTime? investigationDate,
    DateTime? resultDate,
    DateTime? admissionDate,
    DateTime? dischargeDate,
    DateTime? followUpDate,
    DateTime? uploadedAt,
    String? dateExplanation,
    Map<String, FieldReviewState>? fieldStates,
    int? pageCount,
    String? summary,
    String? extractionStatus,
    bool? patientNameMismatch,
    List<LabTestResult>? labResults,
    List<MedicationItem>? medications,
    List<ClinicalFinding>? findings,
    AttentionIndicatorResult? attentionResult,
    Map<String, ProvenanceRecord>? provenance,
    List<ExtractedDateCandidate>? allCandidateDates,
    String? fileHash,
  }) {
    return ExtractedDocumentData(
      patientName: patientName ?? this.patientName,
      patientAge: patientAge ?? this.patientAge,
      patientSex: patientSex ?? this.patientSex,
      patientDob: patientDob ?? this.patientDob,
      patientUhid: patientUhid ?? this.patientUhid,
      providerName: providerName ?? this.providerName,
      providerAddress: providerAddress ?? this.providerAddress,
      providerContact: providerContact ?? this.providerContact,
      doctorName: doctorName ?? this.doctorName,
      doctorSpeciality: doctorSpeciality ?? this.doctorSpeciality,
      doctorRegNo: doctorRegNo ?? this.doctorRegNo,
      orderingDoctor: orderingDoctor ?? this.orderingDoctor,
      issuingDepartment: issuingDepartment ?? this.issuingDepartment,
      documentCategory: documentCategory ?? this.documentCategory,
      documentTitle: documentTitle ?? this.documentTitle,
      reportDate: reportDate ?? this.reportDate,
      rawReportDateText: rawReportDateText ?? this.rawReportDateText,
      isDateAmbiguous: isDateAmbiguous ?? this.isDateAmbiguous,
      consultationDate: consultationDate ?? this.consultationDate,
      encounterDate: encounterDate ?? this.encounterDate,
      appointmentDate: appointmentDate ?? this.appointmentDate,
      prescriptionDate: prescriptionDate ?? this.prescriptionDate,
      sampleDate: sampleDate ?? this.sampleDate,
      investigationDate: investigationDate ?? this.investigationDate,
      resultDate: resultDate ?? this.resultDate,
      admissionDate: admissionDate ?? this.admissionDate,
      dischargeDate: dischargeDate ?? this.dischargeDate,
      followUpDate: followUpDate ?? this.followUpDate,
      uploadedAt: uploadedAt ?? this.uploadedAt,
      dateExplanation: dateExplanation ?? this.dateExplanation,
      fieldStates: fieldStates ?? this.fieldStates,
      pageCount: pageCount ?? this.pageCount,
      summary: summary ?? this.summary,
      extractionStatus: extractionStatus ?? this.extractionStatus,
      patientNameMismatch: patientNameMismatch ?? this.patientNameMismatch,
      labResults: labResults ?? this.labResults,
      medications: medications ?? this.medications,
      findings: findings ?? this.findings,
      attentionResult: attentionResult ?? this.attentionResult,
      provenance: provenance ?? this.provenance,
      allCandidateDates: allCandidateDates ?? this.allCandidateDates,
      fileHash: fileHash ?? this.fileHash,
    );
  }

  Map<String, dynamic> toMap() => {
    'patient_name': patientName,
    'patient_age': patientAge,
    'patient_sex': patientSex,
    'patient_dob': patientDob,
    'patient_uhid': patientUhid,
    'provider_name': providerName,
    'provider_address': providerAddress,
    'provider_contact': providerContact,
    'doctor_name': doctorName,
    'doctor_speciality': doctorSpeciality,
    'doctor_reg_no': doctorRegNo,
    'ordering_doctor': orderingDoctor,
    'issuing_department': issuingDepartment,
    'document_category': documentCategory,
    'document_title': documentTitle,
    'report_date': reportDate?.toIso8601String(),
    'raw_report_date_text': rawReportDateText,
    'is_date_ambiguous': isDateAmbiguous,
    'consultation_date': consultationDate?.toIso8601String(),
    'encounter_date': encounterDate?.toIso8601String(),
    'appointment_date': appointmentDate?.toIso8601String(),
    'prescription_date': prescriptionDate?.toIso8601String(),
    'sample_date': sampleDate?.toIso8601String(),
    'investigation_date': investigationDate?.toIso8601String(),
    'result_date': resultDate?.toIso8601String(),
    'admission_date': admissionDate?.toIso8601String(),
    'discharge_date': dischargeDate?.toIso8601String(),
    'follow_up_date': followUpDate?.toIso8601String(),
    'uploaded_at': uploadedAt?.toIso8601String(),
    'date_explanation': dateExplanation,
    'field_states': fieldStates.map((k, v) => MapEntry(k, v.name)),
    'page_count': pageCount,
    'summary': summary,
    'extraction_status': extractionStatus,
    'patient_name_mismatch': patientNameMismatch,
    'lab_results': labResults.map((l) => l.toMap()).toList(),
    'medications': medications.map((m) => m.toMap()).toList(),
    'findings': findings.map((f) => f.toMap()).toList(),
    'attention_result': attentionResult.toMap(),
    'provenance': provenance.map((k, v) => MapEntry(k, v.toMap())),
    'all_candidate_dates': allCandidateDates.map((c) => c.toMap()).toList(),
    'file_hash': fileHash,
  };

  factory ExtractedDocumentData.fromMap(Map<String, dynamic> map) {
    final rawLabs = map['lab_results'] as List<dynamic>? ?? [];
    final rawMeds = map['medications'] as List<dynamic>? ?? [];
    final rawFindings = map['findings'] as List<dynamic>? ?? [];
    final rawProv = map['provenance'] as Map<String, dynamic>? ?? {};
    final rawFieldStates = map['field_states'] as Map<String, dynamic>? ?? {};
    final rawDates = map['all_candidate_dates'] as List<dynamic>? ?? [];

    final fieldStates = rawFieldStates.map(
      (k, v) => MapEntry(
        k,
        FieldReviewState.values.firstWhere(
          (s) => s.name == v?.toString(),
          orElse: () => FieldReviewState.needsReview,
        ),
      ),
    );

    return ExtractedDocumentData(
      patientName: map['patient_name']?.toString(),
      patientAge: map['patient_age']?.toString(),
      patientSex: map['patient_sex']?.toString(),
      patientDob: map['patient_dob']?.toString(),
      patientUhid: map['patient_uhid']?.toString(),
      providerName: map['provider_name']?.toString(),
      providerAddress: map['provider_address']?.toString(),
      providerContact: map['provider_contact']?.toString(),
      doctorName: map['doctor_name']?.toString(),
      doctorSpeciality: map['doctor_speciality']?.toString(),
      doctorRegNo: map['doctor_reg_no']?.toString(),
      orderingDoctor: map['ordering_doctor']?.toString(),
      issuingDepartment: map['issuing_department']?.toString(),
      documentCategory: map['document_category']?.toString() ?? 'Other',
      documentTitle: map['document_title']?.toString(),
      reportDate: map['report_date'] != null
          ? DateTime.tryParse(map['report_date'].toString())
          : null,
      rawReportDateText: map['raw_report_date_text']?.toString(),
      isDateAmbiguous: map['is_date_ambiguous'] == true,
      consultationDate: map['consultation_date'] != null
          ? DateTime.tryParse(map['consultation_date'].toString())
          : null,
      encounterDate: map['encounter_date'] != null
          ? DateTime.tryParse(map['encounter_date'].toString())
          : null,
      appointmentDate: map['appointment_date'] != null
          ? DateTime.tryParse(map['appointment_date'].toString())
          : null,
      prescriptionDate: map['prescription_date'] != null
          ? DateTime.tryParse(map['prescription_date'].toString())
          : null,
      sampleDate: map['sample_date'] != null
          ? DateTime.tryParse(map['sample_date'].toString())
          : null,
      investigationDate: map['investigation_date'] != null
          ? DateTime.tryParse(map['investigation_date'].toString())
          : null,
      resultDate: map['result_date'] != null
          ? DateTime.tryParse(map['result_date'].toString())
          : null,
      admissionDate: map['admission_date'] != null
          ? DateTime.tryParse(map['admission_date'].toString())
          : null,
      dischargeDate: map['discharge_date'] != null
          ? DateTime.tryParse(map['discharge_date'].toString())
          : null,
      followUpDate: map['follow_up_date'] != null
          ? DateTime.tryParse(map['follow_up_date'].toString())
          : null,
      uploadedAt: map['uploaded_at'] != null
          ? DateTime.tryParse(map['uploaded_at'].toString())
          : null,
      dateExplanation: map['date_explanation']?.toString(),
      fieldStates: fieldStates,
      pageCount: map['page_count'] is int ? map['page_count'] as int : null,
      summary: map['summary']?.toString(),
      extractionStatus: map['extraction_status']?.toString() ?? 'completed',
      patientNameMismatch: map['patient_name_mismatch'] == true,
      labResults: rawLabs
          .map(
            (l) => LabTestResult.fromMap(Map<String, dynamic>.from(l as Map)),
          )
          .toList(),
      medications: rawMeds
          .map(
            (m) => MedicationItem.fromMap(Map<String, dynamic>.from(m as Map)),
          )
          .toList(),
      findings: rawFindings
          .map(
            (f) => ClinicalFinding.fromMap(Map<String, dynamic>.from(f as Map)),
          )
          .toList(),
      attentionResult: map['attention_result'] != null
          ? AttentionIndicatorResult.fromMap(
              Map<String, dynamic>.from(map['attention_result'] as Map),
            )
          : AttentionIndicatorResult.none(),
      provenance: rawProv.map(
        (k, v) => MapEntry(
          k,
          ProvenanceRecord.fromMap(Map<String, dynamic>.from(v as Map)),
        ),
      ),
      allCandidateDates: rawDates
          .map(
            (d) => ExtractedDateCandidate.fromMap(
              Map<String, dynamic>.from(d as Map),
            ),
          )
          .toList(),
      fileHash: map['file_hash']?.toString(),
    );
  }
}
