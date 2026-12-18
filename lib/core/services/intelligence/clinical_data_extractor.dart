import 'dart:convert';
import '../../utils/date_parser.dart';
import 'clinical_extraction_models.dart';
import 'document_analysis_result.dart';

/// Production-grade deterministic clinical data extraction engine.
///
/// Operates entirely on raw text from OCR / PDF extraction without AI/LLMs.
/// Extracts patient identity, provider details, lab results, medications,
/// diagnoses with strict negation detection, provenance, and conservative safety indicators.
class ClinicalDataExtractor {
  ClinicalDataExtractor._();

  static const List<String> _negationPatterns = [
    'no evidence of',
    'ruled out',
    'rule out',
    'negative for',
    'denies',
    'without evidence of',
    'no acute',
    'unremarkable',
    'within normal limits',
    'no signs of',
    'no significant',
    'not detected',
    'non-reactive',
    'normal study',
    'free of',
  ];

  static const List<String> _facilityKeywords = [
    'hospital',
    'clinic',
    'diagnostic centre',
    'diagnostic center',
    'diagnostics',
    'laboratory',
    'pathology',
    'medical centre',
    'medical center',
    'healthcare',
    'dispensary',
    'nursing home',
    'health city',
    'speciality hospital',
    'multispeciality',
    'institute',
    'eye care',
    'scans & labs',
  ];

  /// Comprehensive extraction method returning [ExtractedDocumentData].
  static ExtractedDocumentData extractAll({
    required String text,
    required DocumentClassification classification,
    String? fileName,
    List<int>? fileBytes,
    String? selectedProfileName,
  }) {
    if (text.trim().isEmpty) {
      return ExtractedDocumentData(
        documentCategory: classification.category,
        documentTitle: classification.category,
      );
    }

    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final provenance = <String, ProvenanceRecord>{};

    // 1. Identity & Provider Extraction
    final identity = _extractIdentityAndProvider(text, lines, provenance);

    // 2. Dates Extraction (contextual & non-guessing)
    final dates = _extractDates(
      text,
      lines,
      classification.category,
      provenance,
    );

    // 3. Clinical Data Extraction (Labs, Meds, Findings)
    final labResults = _extractLabResults(lines, provenance);
    final medications = _extractMedications(lines, provenance);
    final findings = _extractClinicalFindings(text, lines, provenance);

    // 4. Safety & Attention Indicator Evaluation
    final attentionResult = _evaluateAttentionIndicators(
      text: text,
      labResults: labResults,
      findings: findings,
      medications: medications,
    );

    // 5. Document Summary
    final summary = _generateFactualSummary(
      category: classification.category,
      provider: identity.providerName,
      doctor: identity.doctorName,
      date: dates.reportDate,
      labCount: labResults.length,
      medCount: medications.length,
      findingsCount: findings.length,
    );

    // 6. Compute File Hash for duplicate detection (pure-Dart deterministic 64-bit FNV-1a)
    String? fileHash;
    if (fileBytes != null && fileBytes.isNotEmpty) {
      fileHash = _computeDeterministicHash(fileBytes);
    } else {
      fileHash = _computeDeterministicHash(utf8.encode(text));
    }

    // 7. Determine clean document title
    final title = _generateCleanTitle(
      provider: identity.providerName,
      category: classification.category,
      lines: lines,
    );

    // 8. Patient profile alignment check
    final isMismatch = _checkPatientNameMismatch(
      detectedName: identity.patientName,
      selectedProfileName: selectedProfileName,
    );

    // 9. Compute field-level review states
    final fieldStates = <String, FieldReviewState>{};
    for (final entry in provenance.entries) {
      fieldStates[entry.key] = entry.value.reviewState;
    }

    if (identity.patientName == null) {
      fieldStates['patientName'] = FieldReviewState.notDetected;
    } else if (isMismatch) {
      fieldStates['patientName'] = FieldReviewState.conflictingValues;
    } else {
      fieldStates['patientName'] =
          provenance['patientName']?.reviewState ??
          FieldReviewState.highConfidence;
    }

    if (identity.doctorName == null) {
      fieldStates['doctorName'] = FieldReviewState.notDetected;
    } else {
      fieldStates['doctorName'] =
          provenance['doctorName']?.reviewState ??
          FieldReviewState.highConfidence;
    }

    if (identity.providerName == null) {
      fieldStates['providerName'] = FieldReviewState.notDetected;
    } else {
      fieldStates['providerName'] =
          provenance['providerName']?.reviewState ??
          FieldReviewState.highConfidence;
    }

    if (dates.encounterDate == null &&
        dates.consultationDate == null &&
        dates.prescriptionDate == null &&
        dates.sampleDate == null &&
        dates.investigationDate == null &&
        dates.reportDate == null) {
      fieldStates['medicalDate'] = FieldReviewState.needsReview;
    } else if (dates.isDateAmbiguous) {
      fieldStates['medicalDate'] = FieldReviewState.needsReview;
    } else {
      fieldStates['medicalDate'] = FieldReviewState.highConfidence;
    }

    return ExtractedDocumentData(
      patientName: identity.patientName,
      patientAge: identity.patientAge,
      patientSex: identity.patientSex,
      patientDob: identity.patientDob,
      patientUhid: identity.patientUhid,
      providerName: identity.providerName,
      providerAddress: identity.providerAddress,
      providerContact: identity.providerContact,
      doctorName: identity.doctorName,
      doctorSpeciality: identity.doctorSpeciality,
      doctorRegNo: identity.doctorRegNo,
      orderingDoctor: identity.orderingDoctor,
      issuingDepartment: identity.issuingDepartment,
      documentCategory: classification.category,
      documentTitle: title,
      reportDate: dates.reportDate,
      rawReportDateText: dates.rawReportDateText,
      isDateAmbiguous: dates.isDateAmbiguous,
      consultationDate: dates.consultationDate,
      encounterDate: dates.encounterDate,
      appointmentDate: dates.appointmentDate,
      prescriptionDate: dates.prescriptionDate,
      sampleDate: dates.sampleDate,
      investigationDate: dates.investigationDate,
      resultDate: dates.resultDate,
      admissionDate: dates.admissionDate,
      dischargeDate: dates.dischargeDate,
      followUpDate: dates.followUpDate,
      dateExplanation: dates.dateExplanation,
      fieldStates: fieldStates,
      summary: summary,
      patientNameMismatch: isMismatch,
      labResults: labResults,
      medications: medications,
      findings: findings,
      attentionResult: attentionResult,
      provenance: provenance,
      allCandidateDates: dates.allCandidateDates,
      fileHash: fileHash,
    );
  }

  // ===========================================================================
  // SECTION 1: IDENTITY & PROVIDER EXTRACTION
  // ===========================================================================
  static ({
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
  })
  _extractIdentityAndProvider(
    String text,
    List<String> lines,
    Map<String, ProvenanceRecord> provenance,
  ) {
    String? patientName;
    String? patientAge;
    String? patientSex;
    String? patientDob;
    String? patientUhid;
    String? providerName;
    String? providerAddress;
    String? providerContact;
    String? doctorName;
    String? doctorSpeciality;
    String? doctorRegNo;
    String? orderingDoctor;
    String? issuingDepartment;

    // A. Patient Name
    final ptNameRegex = RegExp(
      r'(?:patient\s*name|pt\.?\s*name|name\s*of\s*patient|patient\s*:\s*)[\s:]*([A-Za-z\s\.]+?)(?=\s+(?:age|sex|gender|date|dr|mr|mrs|ms|id|uhid|ref|phone|\d)|\n|\r|$)',
      caseSensitive: false,
    );
    const nonNameWords = [
      'demographics',
      'details',
      'info',
      'information',
      'history',
      'record',
      'report',
      'summary',
      'data',
    ];

    for (final m in ptNameRegex.allMatches(text)) {
      final raw = m.group(1)?.trim();
      if (raw != null &&
          raw.length >= 2 &&
          !raw.toLowerCase().contains('hospital') &&
          !raw.toLowerCase().contains('doctor')) {
        final clean = raw.replaceAll(RegExp(r'^[\#\*\-\:\s]+'), '').trim();
        final lower = clean.toLowerCase();
        if (!nonNameWords.any((w) => lower == w || lower.startsWith('$w '))) {
          patientName = clean;
          provenance['patientName'] = ProvenanceRecord(
            fieldName: 'Patient Name',
            extractedValue: patientName,
            method: 'regex_patient_label',
            reviewState: FieldReviewState.highConfidence,
            sourceSnippet: m.group(0),
          );
          break;
        }
      }
    }

    if (patientName == null) {
      for (final line in lines) {
        final lower = line.toLowerCase();
        if (lower.startsWith('patient:') || lower.startsWith('patient name:')) {
          final parts = line.split(':');
          if (parts.length > 1) {
            final cand = parts[1].split(RegExp(r'\s{2,}|,\s*|\t')).first.trim();
            if (cand.length >= 2 &&
                !nonNameWords.contains(cand.toLowerCase())) {
              patientName = cand;
              provenance['patientName'] = ProvenanceRecord(
                fieldName: 'Patient Name',
                extractedValue: patientName,
                method: 'line_patient_label',
                reviewState: FieldReviewState.highConfidence,
                sourceSnippet: line,
              );
              break;
            }
          }
        }
      }
    }

    // B. Age & Sex
    final ageSexRegex = RegExp(
      r'(?:age[\s\/\\]*(?:sex|gender)?|age\s*[\/&]\s*gender)[\s:]+([0-9]{1,3}(?:\s*(?:yrs?|years?|y))?)\s*[\/\\]\s*([MF]|Male|Female|Other)',
      caseSensitive: false,
    );
    final ageSexMatch = ageSexRegex.firstMatch(text);
    if (ageSexMatch != null) {
      final rawAge = ageSexMatch.group(1)?.trim();
      patientAge = rawAge != null
          ? RegExp(r'[0-9]+').firstMatch(rawAge)?.group(0) ?? rawAge
          : null;
      patientSex = _normalizeSex(ageSexMatch.group(2)?.trim());
      provenance['patientAge'] = ProvenanceRecord(
        fieldName: 'Patient Age',
        extractedValue: patientAge,
        method: 'regex_age_sex',
        sourceSnippet: ageSexMatch.group(0),
      );
      provenance['patientSex'] = ProvenanceRecord(
        fieldName: 'Patient Sex',
        extractedValue: patientSex,
        method: 'regex_age_sex',
        sourceSnippet: ageSexMatch.group(0),
      );
    } else {
      // Standalone age
      final standaloneAge = RegExp(
        r'\b(?:age|years?)[\s:]+([0-9]{1,3})\s*(?:yrs?|years?|y)?\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (standaloneAge != null) {
        patientAge = standaloneAge.group(1)?.trim();
      }
      // Standalone sex
      final standaloneSex = RegExp(
        r'\b(?:sex|gender)[\s:]+([MF]|Male|Female|Other)\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (standaloneSex != null) {
        patientSex = _normalizeSex(standaloneSex.group(1)?.trim());
      }
    }

    // C. Patient DOB
    final dobMatch = RegExp(
      r'(?:dob|date\s*of\s*birth)[\s:]+([0-9]{1,2}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{2,4})',
      caseSensitive: false,
    ).firstMatch(text);
    if (dobMatch != null) {
      patientDob = dobMatch.group(1)?.trim();
      provenance['patientDob'] = ProvenanceRecord(
        fieldName: 'Date of Birth',
        extractedValue: patientDob,
        method: 'regex_dob',
        sourceSnippet: dobMatch.group(0),
      );
    }

    // D. Patient ID / UHID
    final explicitUhidMatch = RegExp(
      r'(?:uhid|patient\s*id|mrn|patient\s*reg(?:\.|\s*no|istration)?)[\s:#]+([A-Za-z0-9\-\/]{4,25})',
      caseSensitive: false,
    ).firstMatch(text);

    final uhidMatch =
        explicitUhidMatch ??
        RegExp(
          r'(?:ipd\s*no|opd\s*no|reg(?:\.|\s*no|istration\s*no))[\s:#]+([A-Za-z0-9\-\/]{4,25})',
          caseSensitive: false,
        ).firstMatch(text);

    if (uhidMatch != null) {
      final rawId = uhidMatch.group(1)?.trim();
      if (rawId != null && !rawId.toLowerCase().contains('date')) {
        patientUhid = rawId;
        provenance['patientUhid'] = ProvenanceRecord(
          fieldName: 'UHID / Patient ID',
          extractedValue: patientUhid,
          method: 'regex_uhid',
          sourceSnippet: uhidMatch.group(0),
        );
      }
    }

    // E. Provider Name (Hospital / Clinic / Lab)
    for (final line in lines.take(12)) {
      final lower = line.toLowerCase();
      for (final kw in _facilityKeywords) {
        if (lower.contains(kw) &&
            line.length <= 70 &&
            !lower.contains('patient') &&
            !lower.contains('doctor:')) {
          providerName = line.replaceAll(RegExp(r'^[\#\*\-\s]+'), '').trim();
          provenance['providerName'] = ProvenanceRecord(
            fieldName: 'Provider / Facility',
            extractedValue: providerName,
            method: 'header_facility_keyword',
            reviewState: FieldReviewState.highConfidence,
            sourceSnippet: line,
          );
          break;
        }
      }
      if (providerName != null) break;
    }

    // F. Provider Contact / Address
    final contactMatch = RegExp(
      r'(?:phone|tel|contact|mob(?:ile)?)[\s.:]+(\+?[0-9\s\-\(\)]{8,16})',
      caseSensitive: false,
    ).firstMatch(text);
    if (contactMatch != null) {
      providerContact = contactMatch.group(1)?.trim();
    }
    final addressMatch = RegExp(
      r'(?:address|location)[\s:]+([^\n\r]{10,80})',
      caseSensitive: false,
    ).firstMatch(text);
    if (addressMatch != null) {
      providerAddress = addressMatch.group(1)?.trim();
    }

    // G. Doctor Name, Speciality, Registration Number
    // Explicit label
    final docLabelMatch = RegExp(
      r'(?:treating\s*doctor|consultant|physician|doctor|prescribed\s*by)[\s:]+(?:Dr\.?\s*)?([A-Z][a-zA-Z\.\s]+?)(?=\s+(?:reg|mbbs|md|ms|dept(?:artment)?|special(?:i|t)y|phone|uhid)|\s{2,}|\n|\r|,|;|\(|:|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (docLabelMatch != null) {
      final raw = docLabelMatch.group(1)?.trim();
      if (raw != null &&
          raw.length >= 3 &&
          !raw.toLowerCase().contains('hospital')) {
        doctorName = raw.startsWith('Dr.') ? raw : 'Dr. $raw';
        provenance['doctorName'] = ProvenanceRecord(
          fieldName: 'Treating Doctor',
          extractedValue: doctorName,
          method: 'regex_doctor_label',
          reviewState: FieldReviewState.highConfidence,
          sourceSnippet: docLabelMatch.group(0),
        );
      }
    } else {
      // Scan for Dr. <First> <Last>
      final drRegex = RegExp(
        r'\b(Dr\.?\s+[A-Z][a-zA-Z\.]*(?:\s+[A-Z][a-zA-Z\.]+)+)\b',
      );
      for (final line in lines) {
        final m = drRegex.firstMatch(line);
        if (m != null) {
          doctorName = m.group(1)!.trim();
          provenance['doctorName'] = ProvenanceRecord(
            fieldName: 'Treating Doctor',
            extractedValue: doctorName,
            method: 'regex_doctor_prefix',
            reviewState: FieldReviewState.highConfidence,
            sourceSnippet: line,
          );
          break;
        }
      }
    }

    // Doctor Speciality
    final specRegex = RegExp(
      r'\b(Cardiologist|Neurologist|Pediatrician|General Physician|Dermatologist|Orthopedic Surgeon|Pathologist|Radiologist|Gynecologist|ENT Specialist|Oncologist|Nephrologist)\b',
      caseSensitive: false,
    );
    final specMatch = specRegex.firstMatch(text);
    if (specMatch != null) {
      doctorSpeciality = specMatch.group(1);
    }

    // Doctor Reg No
    final regMatch = RegExp(
      r'(?:reg(?:istration|\.|\s*no)?|mci\s*reg)[\s:#]+([A-Za-z0-9\-\/]{4,20})',
      caseSensitive: false,
    ).firstMatch(text);
    if (regMatch != null && regMatch.group(1) != patientUhid) {
      doctorRegNo = regMatch.group(1)?.trim();
    }

    // H. Referring / Ordering Doctor
    final refMatch = RegExp(
      r'(?:ref(?:erred)?\s*(?:by|to)|ordering\s*doctor)[\s:]+(?:Dr\.?\s*)?([A-Z][a-zA-Z\.\s]+?)(?=\n|\r|,|;|\(|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (refMatch != null) {
      final raw = refMatch.group(1)?.trim();
      if (raw != null && raw.length >= 3) {
        orderingDoctor = raw.startsWith('Dr.') ? raw : 'Dr. $raw';
      }
    }

    // I. Issuing Department
    final deptMatch = RegExp(
      r'(?:department\s*of|dept[\s.:]+)([A-Za-z\s]+?)(?=\n|\r|,|;|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (deptMatch != null) {
      final raw = deptMatch.group(1)?.trim();
      if (raw != null && raw.length >= 3 && raw.length <= 40) {
        issuingDepartment = raw;
      }
    }

    return (
      patientName: patientName,
      patientAge: patientAge,
      patientSex: patientSex,
      patientDob: patientDob,
      patientUhid: patientUhid,
      providerName: providerName,
      providerAddress: providerAddress,
      providerContact: providerContact,
      doctorName: doctorName,
      doctorSpeciality: doctorSpeciality,
      doctorRegNo: doctorRegNo,
      orderingDoctor: orderingDoctor,
      issuingDepartment: issuingDepartment,
    );
  }

  static String _normalizeSex(String? raw) {
    if (raw == null) return 'Other';
    final l = raw.toLowerCase().trim();
    if (l == 'm' || l == 'male') return 'Male';
    if (l == 'f' || l == 'female') return 'Female';
    return 'Other';
  }

  // ===========================================================================
  // SECTION 2: DATES EXTRACTION
  // ===========================================================================
  static ({
    DateTime? reportDate,
    String? rawReportDateText,
    bool isDateAmbiguous,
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
    List<ExtractedDateCandidate> allCandidateDates,
    String? dateExplanation,
  })
  _extractDates(
    String text,
    List<String> lines,
    String category,
    Map<String, ProvenanceRecord> provenance,
  ) {
    DateTime? reportDate;
    String? rawReportDateText;
    bool isDateAmbiguous = false;
    DateTime? consultationDate;
    DateTime? encounterDate;
    DateTime? appointmentDate;
    DateTime? prescriptionDate;
    DateTime? sampleDate;
    DateTime? investigationDate;
    DateTime? resultDate;
    DateTime? admissionDate;
    DateTime? dischargeDate;
    DateTime? followUpDate;
    String? dateExplanation;

    // 1. Extract ALL date candidates across all pages
    final allCandidates = DateParser.extractAllDateCandidates(text);

    for (final c in allCandidates) {
      if (c.isAmbiguous) {
        isDateAmbiguous = true;
      }

      if (c.date == null) continue;

      switch (c.semanticType) {
        case 'consultationDate':
          consultationDate ??= c.date;
          encounterDate ??= c.date;
          provenance['consultationDate'] ??= ProvenanceRecord(
            fieldName: 'Consultation Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'encounterDate':
          encounterDate ??= c.date;
          consultationDate ??= c.date;
          provenance['encounterDate'] ??= ProvenanceRecord(
            fieldName: 'Encounter / Visit Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'appointmentDate':
          appointmentDate ??= c.date;
          provenance['appointmentDate'] ??= ProvenanceRecord(
            fieldName: 'Appointment Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'prescriptionDate':
          prescriptionDate ??= c.date;
          provenance['prescriptionDate'] ??= ProvenanceRecord(
            fieldName: 'Prescription Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'sampleDate':
          sampleDate ??= c.date;
          provenance['sampleDate'] ??= ProvenanceRecord(
            fieldName: 'Sample Collection Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'investigationDate':
          investigationDate ??= c.date;
          provenance['investigationDate'] ??= ProvenanceRecord(
            fieldName: 'Investigation / Test Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'resultDate':
          resultDate ??= c.date;
          reportDate ??= c.date;
          provenance['resultDate'] ??= ProvenanceRecord(
            fieldName: 'Result Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'admissionDate':
          admissionDate ??= c.date;
          provenance['admissionDate'] ??= ProvenanceRecord(
            fieldName: 'Admission Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'dischargeDate':
          dischargeDate ??= c.date;
          provenance['dischargeDate'] ??= ProvenanceRecord(
            fieldName: 'Discharge Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'followUpDate':
          followUpDate ??= c.date;
          provenance['followUpDate'] ??= ProvenanceRecord(
            fieldName: 'Follow-up Date',
            extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
            method: c.extractionMethod,
            reviewState: c.reviewState,
            status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
            pageNumber: c.pageNumber,
            sourceSnippet: c.sourceSnippet,
          );
          break;

        case 'reportDate':
          if (reportDate == null) {
            reportDate = c.date;
            rawReportDateText = c.rawText;
            provenance['reportDate'] ??= ProvenanceRecord(
              fieldName: 'Report Date',
              extractedValue: '${c.date!.day}/${c.date!.month}/${c.date!.year}',
              method: c.extractionMethod,
              reviewState: c.reviewState,
              status: c.isAmbiguous ? ExtractionStatus.needsReview : ExtractionStatus.confirmed,
              pageNumber: c.pageNumber,
              sourceSnippet: c.sourceSnippet,
            );
          }
          break;

        case 'historicalDate':
          // Explicitly ignored for event date selection
          break;

        case 'unknownDate':
          // Handled below if no specific date was matched
          break;
      }
    }

    // 2. Category-aware fallback & enrichment
    final lowerCategory = category.toLowerCase();
    final isRx = lowerCategory.contains('prescription');
    final isConsult = lowerCategory.contains('consultation') || lowerCategory.contains('doctor');
    final isHospital = lowerCategory.contains('discharge') || lowerCategory.contains('hospital');

    // For consultation documents where only "Date: DD/MM/YYYY" or unknown date exists on Page 1
    if (isConsult && encounterDate == null && consultationDate == null) {
      if (reportDate != null) {
        consultationDate = reportDate;
        encounterDate = reportDate;
      } else {
        final firstValid = allCandidates.firstWhere(
          (c) => c.date != null && c.semanticType != 'historicalDate' && c.semanticType != 'followUpDate',
          orElse: () => const ExtractedDateCandidate(rawText: ''),
        );
        if (firstValid.date != null) {
          consultationDate = firstValid.date;
          encounterDate = firstValid.date;
          reportDate ??= firstValid.date;
        }
      }
    }

    // For prescription documents
    if (isRx && prescriptionDate == null) {
      if (encounterDate != null) {
        prescriptionDate = encounterDate;
      } else if (reportDate != null) {
        prescriptionDate = reportDate;
      } else {
        final firstValid = allCandidates.firstWhere(
          (c) => c.date != null && c.semanticType != 'historicalDate' && c.semanticType != 'followUpDate',
          orElse: () => const ExtractedDateCandidate(rawText: ''),
        );
        if (firstValid.date != null) {
          prescriptionDate = firstValid.date;
          encounterDate ??= firstValid.date;
          reportDate ??= firstValid.date;
        }
      }
    }

    // For hospital summaries
    if (isHospital && admissionDate == null && encounterDate != null) {
      admissionDate = encounterDate;
    }

    // If reportDate is still null, default to earliest clinical event date
    reportDate ??= resultDate ?? sampleDate ?? investigationDate ?? encounterDate ?? prescriptionDate ?? admissionDate;

    // Direct fallback for labeled report date regex if still null
    if (reportDate == null) {
      final datePattern = RegExp(
        r'(?:report\s*date|test\s*date|date\s*of\s*issue|issue\s*date|dated|date)[\s:]+([0-9]{4}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{1,2}|[0-9]{1,2}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{2,4}|[0-9]{1,2}[\s\-\/\.][A-Za-z]+[\s\-\/\.][0-9]{4}|[A-Za-z]+[\s\-\/\.][0-9]{1,2}(?:st|nd|rd|th)?,?[\s\-\/\.][0-9]{4})',
        caseSensitive: false,
      );
      final m = datePattern.firstMatch(text);
      if (m != null) {
        final rawSnippet = m.group(1)?.trim() ?? '';
        final parsedResult = DateParser.parseContextual(
          rawSnippet,
          surroundingText: text,
        );
        rawReportDateText = parsedResult.rawText;
        if (parsedResult.isAmbiguous) {
          isDateAmbiguous = true;
        }

        if (parsedResult.hasValidDate && _isValidDate(parsedResult.date!)) {
          reportDate = parsedResult.date;
          provenance['reportDate'] = ProvenanceRecord(
            fieldName: 'Report Date',
            extractedValue:
                '${parsedResult.date!.day}/${parsedResult.date!.month}/${parsedResult.date!.year}',
            method: 'regex_contextual_date',
            reviewState: FieldReviewState.highConfidence,
            status: ExtractionStatus.confirmed,
            sourceSnippet: m.group(0),
          );
        } else if (parsedResult.isAmbiguous) {
          provenance['reportDate'] = ProvenanceRecord(
            fieldName: 'Report Date',
            extractedValue: rawSnippet,
            method: 'regex_ambiguous_date',
            status: ExtractionStatus.needsReview,
            reviewState: FieldReviewState.needsReview,
            sourceSnippet: m.group(0),
          );
        }
      }
    }

    // 3. Strict evaluation: If NO medical dates found or ambiguous
    final bool hasAnyMedicalDate =
        encounterDate != null ||
        consultationDate != null ||
        appointmentDate != null ||
        prescriptionDate != null ||
        sampleDate != null ||
        investigationDate != null ||
        reportDate != null ||
        resultDate != null ||
        admissionDate != null ||
        dischargeDate != null;

    if (isDateAmbiguous) {
      dateExplanation = 'Date format is ambiguous. Please confirm.';
      provenance['medicalDate'] = const ProvenanceRecord(
        fieldName: 'Medical Date',
        extractedValue: null,
        method: 'ambiguous_date_format',
        status: ExtractionStatus.needsReview,
        reviewState: FieldReviewState.needsReview,
        sourceSnippet: null,
      );
    } else if (!hasAnyMedicalDate) {
      dateExplanation = 'Date could not be reliably identified. Please confirm.';
      provenance['medicalDate'] = const ProvenanceRecord(
        fieldName: 'Medical Date',
        extractedValue: null,
        method: 'no_labeled_date_found',
        status: ExtractionStatus.needsReview,
        reviewState: FieldReviewState.needsReview,
        sourceSnippet: null,
      );
    }

    return (
      reportDate: reportDate,
      rawReportDateText: rawReportDateText,
      isDateAmbiguous: isDateAmbiguous,
      consultationDate: consultationDate,
      encounterDate: encounterDate,
      appointmentDate: appointmentDate,
      prescriptionDate: prescriptionDate,
      sampleDate: sampleDate,
      investigationDate: investigationDate,
      resultDate: resultDate,
      admissionDate: admissionDate,
      dischargeDate: dischargeDate,
      followUpDate: followUpDate,
      allCandidateDates: allCandidates,
      dateExplanation: dateExplanation,
    );
  }

  static bool _isValidDate(DateTime date) {
    return DateParser.isValidMedicalDate(date);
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

    if (selectedProfileName.trim().toLowerCase() == 'self') {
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

    for (final s in selectedTokens) {
      if (s.length >= 3 && detectedTokens.contains(s)) {
        return false;
      }
    }

    return true;
  }

  // ===========================================================================
  // SECTION 3: LAB RESULTS EXTRACTION
  // ===========================================================================
  static List<LabTestResult> _extractLabResults(
    List<String> lines,
    Map<String, ProvenanceRecord> provenance,
  ) {
    final results = <LabTestResult>[];

    const unitsPattern =
        r'(?:mg\/dL|g\/dL|mmol\/L|µmol\/L|umol\/L|mEq\/L|mIU\/L|IU\/L|U\/L|pg\/mL|ng\/mL|cells\/cumm|\/cumm|\/uL|\/mcL|\/HPF|mm\/hr|%|fl|pg|mg\/L)';
    const rangePattern =
        r'(?:[0-9]+(?:\.[0-9]+)?\s*[\-\–]\s*[0-9]+(?:\.[0-9]+)?|<|>|<=|>=|\d+)';
    const flagPattern =
        r'(?:HIGH|LOW|CRITICAL|ABNORMAL|NORMAL|H|L|\*|High|Low|Critical|Abnormal|Normal)';

    // Pattern 1: <TestName> <Value> <Range> <Unit> [<Flag>]
    // e.g. "Fasting Blood Sugar     168               70 - 100           mg/dL     High"
    final tableRowRangeFirstRegex = RegExp(
      r'^([A-Za-z0-9\s\-\(\)\/\.]+?)\s+([0-9,]+(?:\.[0-9]+)?)\s+(' +
          rangePattern +
          r')\s+(' +
          unitsPattern +
          r')(?:\s*\(?(' +
          flagPattern +
          r')\)?)?$',
      caseSensitive: false,
    );

    // Pattern 2: <TestName> <Value> <Unit> [<Range>] [<Flag>]
    // e.g. "Fasting Blood Sugar 168 mg/dL 70 - 100 High"
    final tableRowUnitFirstRegex = RegExp(
      r'^([A-Za-z0-9\s\-\(\)\/\.]+?)\s+([0-9,]+(?:\.[0-9]+)?)\s+(' +
          unitsPattern +
          r')(?:\s+(' +
          rangePattern +
          r'))?(?:\s*\(?(' +
          flagPattern +
          r')\)?)?$',
      caseSensitive: false,
    );

    // Pattern 3: Key-Value style lab test:
    // e.g. "Hemoglobin: 14.2 g/dL (Normal: 13.0 - 17.0)"
    // e.g. "HbA1c: 9.1 % (High)"
    // e.g. "Platelet Count: 250,000 /cumm"
    // e.g. "Urine Microalbumin: 45 mg/L"
    final keyValueLabRegex = RegExp(
      r'^([A-Za-z0-9\s\-\(\)\/\.]+?)[:=]\s*([0-9,]+(?:\.[0-9]+)?)\s*(' +
          unitsPattern +
          r')(?:\s*(?:\((?:(?:Normal|Ref(?:erence)?|Range):?\s*)?([0-9\.\s\-\–]+)\)|([0-9\.\s\-\–]+)))?(?:\s*\(?(' +
          flagPattern +
          r')\)?)?$',
      caseSensitive: false,
    );

    // Qualitative test line (e.g. "HIV 1&2 : Non-Reactive", "Urine Albumin : Trace")
    final qualRowRegex = RegExp(
      r'^([A-Za-z0-9\s\-\(\)\/\.]+?)\s*[:=]\s*(POSITIVE|NEGATIVE|NON-REACTIVE|REACTIVE|NORMAL|ABNORMAL|TRACE|NIL|PRESENT|ABSENT)$',
      caseSensitive: false,
    );

    for (final line in lines) {
      if (line.toLowerCase().contains('patient') ||
          line.toLowerCase().contains('date:') ||
          line.toLowerCase().contains('doctor') ||
          line.toLowerCase().contains('hospital') ||
          line.startsWith('---') ||
          line.toLowerCase().contains('investigation')) {
        continue;
      }

      String? testName;
      String? rawVal;
      String? unit;
      String? range;
      String? explicitFlag;

      final rangeFirstMatch = tableRowRangeFirstRegex.firstMatch(line);
      if (rangeFirstMatch != null) {
        testName = rangeFirstMatch.group(1)?.trim();
        rawVal = rangeFirstMatch.group(2)?.trim();
        range = rangeFirstMatch.group(3)?.trim();
        unit = rangeFirstMatch.group(4)?.trim();
        explicitFlag = rangeFirstMatch.group(5)?.trim();
      } else {
        final unitFirstMatch = tableRowUnitFirstRegex.firstMatch(line);
        if (unitFirstMatch != null) {
          testName = unitFirstMatch.group(1)?.trim();
          rawVal = unitFirstMatch.group(2)?.trim();
          unit = unitFirstMatch.group(3)?.trim();
          range = unitFirstMatch.group(4)?.trim();
          explicitFlag = unitFirstMatch.group(5)?.trim();
        } else {
          final kvMatch = keyValueLabRegex.firstMatch(line);
          if (kvMatch != null) {
            testName = kvMatch.group(1)?.trim();
            rawVal = kvMatch.group(2)?.trim();
            unit = kvMatch.group(3)?.trim();
            range = kvMatch.group(4)?.trim() ?? kvMatch.group(5)?.trim();
            explicitFlag = kvMatch.group(6)?.trim();
          }
        }
      }

      if (testName != null && rawVal != null) {
        testName = testName.replaceAll(RegExp(r'[:\s]+$'), '').trim();
        if (testName.length >= 2 &&
            !testName.toLowerCase().startsWith('page')) {
          final numVal = double.tryParse(rawVal.replaceAll(',', ''));
          bool isAbnormal = false;
          bool isCritical = false;
          String? flag = explicitFlag;

          // Check explicit flag
          if (flag != null) {
            final fUpper = flag.toUpperCase();
            if (fUpper == 'HIGH' ||
                fUpper == 'H' ||
                fUpper == 'LOW' ||
                fUpper == 'L' ||
                fUpper == 'ABNORMAL' ||
                fUpper == '*') {
              isAbnormal = true;
            }
            if (fUpper == 'CRITICAL' || fUpper == 'PANIC') {
              isAbnormal = true;
              isCritical = true;
            }
          }

          // Check against printed reference range
          if (range != null && numVal != null) {
            final rangeParts = range
                .split(RegExp(r'[\-\–]'))
                .map((s) => s.trim())
                .toList();
            if (rangeParts.length == 2) {
              final low = double.tryParse(rangeParts[0]);
              final high = double.tryParse(rangeParts[1]);
              if (low != null && high != null) {
                if (numVal < low) {
                  isAbnormal = true;
                  flag ??= 'LOW';
                } else if (numVal > high) {
                  isAbnormal = true;
                  flag ??= 'HIGH';
                }
              }
            }
          }

          // Check critical safety thresholds
          if (_isCriticalLabValue(testName, numVal)) {
            isCritical = true;
            isAbnormal = true;
            flag ??= 'CRITICAL';
          }

          results.add(
            LabTestResult(
              testName: testName,
              value: rawVal,
              numericValue: numVal,
              unit: unit,
              referenceRange: range,
              flag: flag?.toUpperCase(),
              isAbnormal: isAbnormal,
              isCritical: isCritical,
              sourceSnippet: line,
            ),
          );
          continue;
        }
      }

      // Check qualitative row
      final qualMatch = qualRowRegex.firstMatch(line);
      if (qualMatch != null) {
        final testName = qualMatch.group(1)!.trim();
        final val = qualMatch.group(2)!.trim();
        final isAbnormal =
            (val.toUpperCase() == 'POSITIVE' ||
            val.toUpperCase() == 'REACTIVE' ||
            val.toUpperCase() == 'ABNORMAL');

        results.add(
          LabTestResult(
            testName: testName,
            value: val,
            isAbnormal: isAbnormal,
            flag: isAbnormal ? 'ABNORMAL' : null,
            sourceSnippet: line,
          ),
        );
      }
    }

    return results;
  }

  static bool _isCriticalLabValue(String testName, double? val) {
    if (val == null) return false;
    final lower = testName.toLowerCase();
    if (lower.contains('hemoglobin') || lower.contains('hb')) {
      if (val < 7.0 || val > 20.0) return true;
    }
    if (lower.contains('potassium') || lower.contains('k+')) {
      if (val < 2.8 || val > 6.2) return true;
    }
    if (lower.contains('glucose') || lower.contains('sugar')) {
      if (val < 50 || val > 450) return true;
    }
    if (lower.contains('platelet')) {
      if (val < 25000) return true;
    }
    return false;
  }

  // ===========================================================================
  // SECTION 4: MEDICATION EXTRACTION
  // ===========================================================================
  static List<MedicationItem> _extractMedications(
    List<String> lines,
    Map<String, ProvenanceRecord> provenance,
  ) {
    final medications = <MedicationItem>[];
    const formPrefixes =
        r'(?:tab(?:let)?\.?|cap(?:sule)?\.?|syr(?:up)?\.?|inj(?:ection)?\.?|oint(?:ment)?\.?|susp(?:ension)?\.?|drops?|cream)\s+';

    for (final line in lines) {
      final clean = line
          .replaceAll(RegExp(r'^\s*[0-9]+[\.\)]|\s*[\*\-•]'), '')
          .trim();
      final prefixMatch = RegExp(
        r'^' + formPrefixes,
        caseSensitive: false,
      ).firstMatch(clean);
      if (prefixMatch != null) {
        final drugPart = clean.substring(prefixMatch.end).trim();
        if (drugPart.isEmpty) continue;

        // 1. Extract dosage: e.g. 500 mg, 20 mg, 1 g, 10 mcg
        final dosageMatch = RegExp(
          r'\b([0-9]+(?:\.[0-9]+)?\s*(?:mg|mcg|ml|gm|g|iu|%))\b',
          caseSensitive: false,
        ).firstMatch(drugPart);
        final dosage = dosageMatch?.group(1)?.trim();

        // Drug name is before dosage (if found), or before first delimiter / keyword
        String drugName;
        if (dosageMatch != null) {
          drugName = drugPart.substring(0, dosageMatch.start).trim();
        } else {
          final delimIdx = drugPart.indexOf(RegExp(r'[\-\:,]'));
          drugName = (delimIdx > 0 ? drugPart.substring(0, delimIdx) : drugPart)
              .trim();
        }
        if (drugName.isEmpty) drugName = drugPart;

        // 2. Frequency: e.g. 1-0-1, twice daily, once daily, 1 tablet twice daily
        final freqMatch = RegExp(
          r'\b(1-0-1|1-1-1|1-0-0|0-0-1|0-1-0|OD|BD|TDS|QID|SOS|once\s+daily|twice\s+daily|thrice\s+daily|(?:[0-9]+\s*(?:tab(?:let)?|cap(?:sule)?|puff|drop)s?\s*(?:once|twice|thrice)?\s*daily)|daily\s+morning|daily\s+night)\b',
          caseSensitive: false,
        ).firstMatch(drugPart);
        final frequency = freqMatch?.group(1)?.trim();

        // 3. Instructions: e.g. after meals, before breakfast, at bedtime
        final instrMatch = RegExp(
          r'\b(before\s+(?:meals?|food|breakfast)|after\s+(?:meals?|food|dinner)|at\s+bedtime|with\s+(?:meals?|food)|empty\s+stomach)\b',
          caseSensitive: false,
        ).firstMatch(drugPart);
        final instructions = instrMatch?.group(1)?.trim();

        // 4. Duration: e.g. for 30 days, x 7 days
        final durMatch = RegExp(
          r'(?:for|x)?\s*([0-9]+\s*(?:days?|weeks?|months?))\b',
          caseSensitive: false,
        ).firstMatch(drugPart);
        final duration = durMatch?.group(1)?.trim();

        medications.add(
          MedicationItem(
            name: drugName,
            dosage: dosage,
            frequency: frequency,
            duration: duration,
            instructions: instructions,
            sourceSnippet: line,
          ),
        );
      }
    }

    return medications;
  }

  // ===========================================================================
  // SECTION 5: CLINICAL FINDINGS & STRICT NEGATION DETECTION
  // ===========================================================================
  static List<ClinicalFinding> _extractClinicalFindings(
    String text,
    List<String> lines,
    Map<String, ProvenanceRecord> provenance,
  ) {
    final findings = <ClinicalFinding>[];
    bool inFindingsSection = false;
    String currentCategory = 'diagnosis';

    final sectionHeaderRegex = RegExp(
      r'^(?:clinical\s*impression|impression|diagnosis|provisional\s*diagnosis|assessment|clinical\s*findings|advice|recommendations?|(?:handwritten\s*)?(?:clinician|clinical|doctor|physician)\s*note)',
      caseSensitive: false,
    );

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;

      final headerMatch = sectionHeaderRegex.firstMatch(line);
      if (headerMatch != null) {
        inFindingsSection = true;
        final lower = line.toLowerCase();
        if (lower.contains('impression') || lower.contains('note')) {
          currentCategory = 'impression';
        } else if (lower.contains('advice') ||
            lower.contains('recommendation')) {
          currentCategory = 'recommendation';
        } else {
          currentCategory = 'diagnosis';
        }

        // Check inline finding on same line
        final colonIdx = line.indexOf(':');
        if (colonIdx != -1 && colonIdx < line.length - 1) {
          final inlineContent = line.substring(colonIdx + 1).trim();
          if (inlineContent.length >= 3) {
            final isNegated = _isNegatedFinding(inlineContent);
            findings.add(
              ClinicalFinding(
                category: currentCategory,
                text: inlineContent,
                isNegated: isNegated,
                sourceSnippet: line,
              ),
            );
          }
        }
        continue;
      }

      if (inFindingsSection) {
        final upper = line.toUpperCase();
        if (upper == 'ADVICE:' ||
            upper == 'RX:' ||
            upper.startsWith('INVESTIGATION') ||
            upper == 'PLAN:' ||
            upper.startsWith('DR.') ||
            upper.startsWith('DR ')) {
          if (upper == 'ADVICE:' || upper == 'PLAN:') {
            currentCategory = 'recommendation';
            continue;
          } else {
            inFindingsSection = false;
            continue;
          }
        }

        final itemMatch = RegExp(
          r'^(?:[0-9]+[\.\)]|[\*\-•])\s*(.+)$',
        ).firstMatch(line);
        final itemText = itemMatch != null ? itemMatch.group(1)!.trim() : line;

        if (itemText.length >= 5 &&
            !itemText.toLowerCase().contains('signature') &&
            !itemText.toLowerCase().contains('review with')) {
          final isNegated = _isNegatedFinding(itemText);
          findings.add(
            ClinicalFinding(
              category: currentCategory,
              text: itemText,
              isNegated: isNegated,
              sourceSnippet: line,
            ),
          );
        }
      }
    }

    return findings;
  }

  static bool _isNegatedFinding(String text) {
    final lower = text.toLowerCase();
    for (final neg in _negationPatterns) {
      if (lower.contains(neg)) {
        return true;
      }
    }
    return false;
  }

  // ===========================================================================
  // SECTION 6: CONSERVATIVE DETERMINISTIC SAFETY RULES (Phase 2)
  // ===========================================================================
  static AttentionIndicatorResult _evaluateAttentionIndicators({
    required String text,
    required List<LabTestResult> labResults,
    required List<ClinicalFinding> findings,
    required List<MedicationItem> medications,
  }) {
    final reasons = <AttentionIndicatorReason>[];
    final printedWarnings = <String>[];
    AttentionIndicatorLevel level = AttentionIndicatorLevel.noneDetected;

    final lowerText = text.toLowerCase();

    // 1. Check Explicit Printed Critical Markers / Warnings
    const criticalPrintedKeywords = [
      'critical value',
      'panic value',
      'stat review required',
      'emergency department',
      'immediate attention',
      'urgent referral',
      'critical report',
    ];

    for (final kw in criticalPrintedKeywords) {
      if (lowerText.contains(kw)) {
        // Defend against negation (e.g. "no critical value found")
        if (!lowerText.contains('no $kw') &&
            !lowerText.contains('without $kw')) {
          level = AttentionIndicatorLevel.urgent;
          reasons.add(
            AttentionIndicatorReason(
              message: 'Explicit critical indicator printed in document: "$kw"',
              sourceSnippet: kw,
              isExplicitWarning: true,
            ),
          );
          printedWarnings.add(kw);
        }
      }
    }

    // 2. Check Critical Lab Values
    for (final lab in labResults) {
      if (lab.isCritical) {
        level = AttentionIndicatorLevel.urgent;
        reasons.add(
          AttentionIndicatorReason(
            message:
                'Critical laboratory threshold detected: ${lab.testName} = ${lab.value} ${lab.unit ?? ""} (Flag: ${lab.flag ?? "CRITICAL"})',
            sourceSnippet: lab.sourceSnippet,
            isExplicitWarning: false,
          ),
        );
      }
    }

    // If already urgent, return immediately
    if (level == AttentionIndicatorLevel.urgent) {
      return AttentionIndicatorResult(
        level: AttentionIndicatorLevel.urgent,
        reasons: reasons,
        printedWarnings: printedWarnings,
      );
    }

    // 3. Check Review Recommended (Abnormal Labs, Non-negated Impressions, Follow-up Advice)
    for (final lab in labResults) {
      if (lab.isAbnormal && !lab.isCritical) {
        level = AttentionIndicatorLevel.reviewRecommended;
        reasons.add(
          AttentionIndicatorReason(
            message:
                'Abnormal result: ${lab.testName} = ${lab.value} ${lab.unit ?? ""} (Ref: ${lab.referenceRange ?? "Flagged ${lab.flag}"})',
            sourceSnippet: lab.sourceSnippet,
            isExplicitWarning: false,
          ),
        );
      }
    }

    for (final finding in findings) {
      if (!finding.isNegated) {
        if (finding.category == 'follow_up') {
          level = AttentionIndicatorLevel.reviewRecommended;
          reasons.add(
            AttentionIndicatorReason(
              message: 'Follow-up instruction detected: "${finding.text}"',
              sourceSnippet: finding.sourceSnippet,
              isExplicitWarning: false,
            ),
          );
        } else if (finding.category == 'impression' ||
            finding.category == 'diagnosis') {
          // If impression contains positive finding terms
          if (finding.text.toLowerCase().contains('fracture') ||
              finding.text.toLowerCase().contains('infection') ||
              finding.text.toLowerCase().contains('cardiomegaly') ||
              finding.text.toLowerCase().contains('effusion') ||
              finding.text.toLowerCase().contains('abnormal')) {
            level = AttentionIndicatorLevel.reviewRecommended;
            reasons.add(
              AttentionIndicatorReason(
                message: 'Clinical finding noted: "${finding.text}"',
                sourceSnippet: finding.sourceSnippet,
                isExplicitWarning: false,
              ),
            );
          }
        }
      }
    }

    return AttentionIndicatorResult(
      level: level,
      reasons: reasons,
      printedWarnings: printedWarnings,
    );
  }

  // ===========================================================================
  // SECTION 7: SUMMARY & TITLE GENERATION
  // ===========================================================================
  static String _generateFactualSummary({
    required String category,
    required String? provider,
    required String? doctor,
    required DateTime? date,
    required int labCount,
    required int medCount,
    required int findingsCount,
  }) {
    final buffer = StringBuffer();
    buffer.write('$category document');
    if (provider != null) buffer.write(' from $provider');
    if (doctor != null) buffer.write(' ($doctor)');
    if (date != null) {
      buffer.write(' dated ${date.day}/${date.month}/${date.year}');
    }
    buffer.write('.');

    final details = <String>[];
    if (labCount > 0) {
      details.add('$labCount diagnostic test result${labCount > 1 ? "s" : ""}');
    }
    if (medCount > 0) {
      details.add('$medCount prescribed medication${medCount > 1 ? "s" : ""}');
    }
    if (findingsCount > 0) {
      details.add(
        '$findingsCount clinical note${findingsCount > 1 ? "s" : ""}',
      );
    }

    if (details.isNotEmpty) {
      buffer.write(' Contains ${details.join(", ")}.');
    }

    return buffer.toString();
  }

  static String _generateCleanTitle({
    required String? provider,
    required String category,
    required List<String> lines,
  }) {
    for (final line in lines.take(8)) {
      final lower = line.toLowerCase();
      if (lower.contains('report') ||
          lower.contains('prescription') ||
          lower.contains('summary') ||
          lower.contains('bill')) {
        final clean = line.replaceAll(RegExp(r'[^\w\s\-\(\)]'), '').trim();
        if (clean.length >= 4 && clean.length <= 50) {
          if (provider != null &&
              !clean.toLowerCase().contains(provider.toLowerCase())) {
            return '$provider - $clean';
          }
          return clean;
        }
      }
    }

    if (provider != null) {
      return '$provider - $category';
    }
    return category;
  }

  static String computeDeterministicFileHash(List<int> bytes) =>
      _computeDeterministicHash(bytes);

  static String _computeDeterministicHash(List<int> bytes) {
    BigInt hash = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask64 = BigInt.parse('ffffffffffffffff', radix: 16);

    for (final b in bytes) {
      hash = (hash ^ BigInt.from(b)) & mask64;
      hash = (hash * prime) & mask64;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }
}
