import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_data_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_extraction_models.dart';
import 'package:nuroved_patient/core/services/intelligence/document_analysis_result.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';
import 'package:nuroved_patient/core/services/intelligence/document_intelligence_service.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_engine.dart';
import 'package:nuroved_patient/core/services/intelligence/pdf_text_extractor.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';

void main() {
  group('Medical Record Intelligence Pipeline Bugfix Regressions', () {
    // -------------------------------------------------------------------------
    // FIXTURE 1: Eye Examination / Ophthalmology Report
    // -------------------------------------------------------------------------
    const eyeExamFixture = '''
DRISHTI EYE CARE & RETINA INSTITUTE
Dr. Suresh Patel, MS (Ophthalmology), FICO
Reg No: G-49210
Date of Issue: 12-Oct-2025

PATIENT DETAILS:
Patient Name: Anil Mehta
Age: 52 Y / Male
UHID: DHI-2025-9012
Referred by: Dr. Neha Shah

REFRACTION & SPECTACLE PRESCRIPTION:
--------------------------------------------------------------
EYE       SPH       CYL       AXIS      VA        NEAR ADD
--------------------------------------------------------------
OD        -1.50     -0.75     90        6/6       +2.00
OS        -2.00     -0.50     85        6/6       +2.00
--------------------------------------------------------------
IPD: 63 mm
Intraocular Pressure (IOP): OD 14 mmHg, OS 15 mmHg (Normal)
Slit Lamp Exam: Clear cornea, early nuclear sclerosis in both eyes.
Fundus Examination: Normal disc and macula.

DIAGNOSIS & ADVICE:
1. Compound Myopic Astigmatism with Presbyopia.
2. Lubricating eye drops 1 drop three times daily.
3. Review after 1 year.
''';

    // -------------------------------------------------------------------------
    // FIXTURE 2: Comprehensive Laboratory Report
    // -------------------------------------------------------------------------
    const labReportFixture = '''
APOLLO DIAGNOSTICS & PATHOLOGY LABORATORY
Dr. K. S. Raman, MD (Pathology)
Test Date: 18-Nov-2025
Patient Name: Sunita Rao
Age/Sex: 45 / Female
Patient ID: AP-78491

COMPLETE BIOCHEMISTRY PROFILE:
Test Name              Observed Value    Reference Range    Units     Status
Fasting Blood Sugar     174               70 - 100           mg/dL     High
HbA1c                   8.9               4.0 - 5.6          %         High
Serum Creatinine        0.9               0.6 - 1.2          mg/dL     Normal
Total Cholesterol       260               125 - 200          mg/dL     High
Triglycerides           210               < 150              mg/dL     High

IMPRESSION:
Marked hyperglycemia and poor glycemic control.
No evidence of renal impairment.
''';

    // -------------------------------------------------------------------------
    // FIXTURE 3: Prescription
    // -------------------------------------------------------------------------
    const prescriptionFixture = '''
HEART & HEALTH CLINIC
Dr. Priya Nair, MBBS, MD
Date: 2025-09-15
Patient: Rajesh Sharma, 48 yrs, Male

Rx:
1. Tab. Metformin 500 mg - 1 tab twice daily after meals for 30 days
2. Tab. Atorvastatin 20 mg - 1 tab once daily at bedtime for 30 days
3. Tab. Telmisartan 40 mg - 1 tab once daily before breakfast for 30 days

Follow up after 1 month with fasting lipid profile.
''';

    // -------------------------------------------------------------------------
    // FIXTURE 4: Report without detectable date
    // -------------------------------------------------------------------------
    const dateLessReportFixture = '''
CITY CARE CLINICAL CONSULTATION
Consultant: Dr. Arvind Patel
Patient Name: Ramesh Shah
Age: 60 Years, Male
Chief Complaint: Chronic lower back stiffness.
Physical Examination: Tenderness at L4-L5 region.
Advice: Physiotherapy and lumbar core exercises.
''';

    // -------------------------------------------------------------------------
    // FIXTURE 5: Document with ambiguous date (both day and month <= 12)
    // -------------------------------------------------------------------------
    const ambiguousDateFixture = '''
METRO GENERAL HOSPITAL
Report Date: 03/09/2025
Patient Name: Meera Joshi
Doctor: Dr. Ramesh Varma
Diagnosis: Acute Viral Pharyngitis
Rx: Tab Paracetamol 650 mg as needed.
''';

    // -------------------------------------------------------------------------
    // FIXTURE 6: Low quality scan with fragmented OCR text
    // -------------------------------------------------------------------------
    const lowQualityScanFixture = '''
... HOSPTL ...
Pt: S....
Dte: --/--/----
Tst: Gluc... 140
''';

    // -------------------------------------------------------------------------
    // FIXTURE 7: Unclassifiable prose document
    // -------------------------------------------------------------------------
    const unclassifiableFixture = '''
Once upon a time in a small village surrounded by mountains,
the residents gathered every winter to celebrate the annual harvest.
Stories were told around the fireplace while children played games.
''';

    test('1. Eye examination report is accurately classified and extracted', () {
      final classification = DocumentClassifier.classify(eyeExamFixture);
      expect(classification.category, 'Eye Examination');
      expect(classification.mappedRecordType, 'Medical Records');
      expect(classification.confidence, ConfidenceLevel.high);
      expect(classification.evidenceKeywords, contains('refraction'));
      expect(classification.evidenceKeywords, contains('va'));

      final extracted = ClinicalDataExtractor.extractAll(
        text: eyeExamFixture,
        classification: classification,
      );

      // Identity & Doctor Separation
      expect(extracted.patientName, 'Anil Mehta');
      expect(extracted.patientAge, '52');
      expect(extracted.patientSex, 'Male');
      expect(extracted.patientUhid, 'DHI-2025-9012');
      expect(extracted.doctorName, 'Dr. Suresh Patel');
      expect(extracted.orderingDoctor, 'Dr. Neha Shah');
      expect(extracted.providerName, 'DRISHTI EYE CARE & RETINA INSTITUTE');

      // Date precedence: extracted printed report date must not be upload date
      expect(extracted.reportDate, isNotNull);
      expect(extracted.reportDate!.day, 12);
      expect(extracted.reportDate!.month, 10);
      expect(extracted.reportDate!.year, 2025);
      expect(extracted.isDateAmbiguous, isFalse);

      // Verify findings extracted without false negatives
      expect(extracted.findings, isNotEmpty);
      expect(
        extracted.findings.any(
          (f) => f.text.contains('Compound Myopic Astigmatism'),
        ),
        isTrue,
      );
    });

    test('2. Lab report extracts test values, units, ranges, and flags', () {
      final classification = DocumentClassifier.classify(labReportFixture);
      expect(classification.category, 'Lab');
      expect(classification.mappedRecordType, 'Lab');
      expect(classification.confidence, ConfidenceLevel.high);

      final extracted = ClinicalDataExtractor.extractAll(
        text: labReportFixture,
        classification: classification,
      );

      expect(extracted.patientName, 'Sunita Rao');
      expect(extracted.reportDate, DateTime(2025, 11, 18));
      expect(extracted.labResults, isNotEmpty);

      final fbs = extracted.labResults.firstWhere(
        (l) => l.testName.toLowerCase().contains('fasting blood sugar'),
      );
      expect(fbs.value, '174');
      expect(fbs.unit, 'mg/dL');
      expect(fbs.referenceRange, '70 - 100');
      expect(fbs.isAbnormal, isTrue);

      expect(
        extracted.attentionResult.level,
        AttentionIndicatorLevel.reviewRecommended,
      );
    });

    test('3. Prescription extracts medications and doctor accurately', () {
      final classification = DocumentClassifier.classify(prescriptionFixture);
      expect(classification.category, 'Prescription');

      final extracted = ClinicalDataExtractor.extractAll(
        text: prescriptionFixture,
        classification: classification,
      );

      expect(extracted.patientName, 'Rajesh Sharma');
      expect(extracted.doctorName, 'Dr. Priya Nair');
      expect(extracted.reportDate, DateTime(2025, 9, 15));
      expect(extracted.medications.length, greaterThanOrEqualTo(3));
      expect(
        extracted.medications.any((m) => m.name.contains('Metformin')),
        isTrue,
      );
    });

    test(
      '4. Report without detectable date leaves reportDate null without defaulting to today',
      () {
        final classification = DocumentClassifier.classify(
          dateLessReportFixture,
        );
        final extracted = ClinicalDataExtractor.extractAll(
          text: dateLessReportFixture,
          classification: classification,
        );

        // Report date must be null
        expect(extracted.reportDate, isNull);
        expect(extracted.rawReportDateText, isNull);
        expect(extracted.isDateAmbiguous, isFalse);

        // Creating MedicalRecord with empty date leaves documentDate null
        final record = MedicalRecord(
          id: 'rec-dateless-1',
          profileName: 'Self',
          title: 'Consultation Note',
          recordType: 'Medical Records',
          date: '',
          createdAt: DateTime(2026, 5, 20),
          extractedData: extracted,
        );

        expect(record.documentDate, isNull);
        // Upload timestamp remains separately available
        expect(record.createdAt, DateTime(2026, 5, 20));
        // safeRecordDate falls back safely without corrupting report date
        expect(record.safeRecordDate, DateTime(2026, 5, 20));
      },
    );

    test(
      '5. Document with ambiguous date (03/09/2025) flags ambiguity without guessing',
      () {
        final classification = DocumentClassifier.classify(
          ambiguousDateFixture,
        );
        final extracted = ClinicalDataExtractor.extractAll(
          text: ambiguousDateFixture,
          classification: classification,
        );

        expect(extracted.isDateAmbiguous, isTrue);
        expect(extracted.reportDate, isNull);
        expect(extracted.rawReportDateText, '03/09/2025');

        final record = MedicalRecord(
          id: 'rec-ambig-1',
          profileName: 'Self',
          title: 'Prescription Note',
          recordType: 'Medical Records',
          date: '',
          createdAt: DateTime(2026, 3, 1),
          extractedData: extracted,
        );

        expect(record.isDateAmbiguous, isTrue);
        expect(record.documentDate, isNull);
        expect(record.rawDocumentDateText, '03/09/2025');
      },
    );

    test(
      '6. Profile vs. Patient Name distinction flags conflict for user confirmation',
      () {
        const mismatchDocText = '''
CITY HEART CLINIC
Report Date: 10-Aug-2025
Patient Name: Sunita Verma
Age: 50 Y / Female
Consultant: Dr. Anand Shah
Diagnosis: Mild Gastritis
''';
        final classification = DocumentClassifier.classify(mismatchDocText);
        final extracted = ClinicalDataExtractor.extractAll(
          text: mismatchDocText,
          classification: classification,
          selectedProfileName:
              'Rajesh Sharma', // Active profile is father/husband
        );

        expect(extracted.patientName, 'Sunita Verma');
        expect(extracted.patientNameMismatch, isTrue);

        final record = MedicalRecord(
          id: 'rec-mismatch-1',
          profileName: 'Rajesh Sharma', // Ownership association
          title: 'Consultation',
          recordType: 'Medical Records',
          date: '2025-08-10',
          extractedData: extracted,
        );

        // Ownership remains Rajesh Sharma, clinical subject is Sunita Verma
        expect(record.profileName, 'Rajesh Sharma');
        expect(record.extractedData?.patientName, 'Sunita Verma');
        expect(record.extractedData?.patientNameMismatch, isTrue);
      },
    );

    test(
      '7. Low quality scan handles partial text safely without fabricating data',
      () {
        final classification = DocumentClassifier.classify(
          lowQualityScanFixture,
        );
        final extracted = ClinicalDataExtractor.extractAll(
          text: lowQualityScanFixture,
          classification: classification,
        );

        // Missing fields MUST NOT be fabricated
        expect(extracted.patientName, isNull);
        expect(extracted.reportDate, isNull);
        expect(extracted.doctorName, isNull);
        expect(extracted.providerName, isNull);
      },
    );

    test(
      '8. Unclassifiable prose document classifies as Other with unknown confidence',
      () {
        final classification = DocumentClassifier.classify(
          unclassifiableFixture,
        );
        expect(classification.category, 'Other');
        expect(classification.confidence, ConfidenceLevel.unknown);
      },
    );

    test(
      '9. Scanned PDF raster image extraction and multi-page aggregation',
      () async {
        // Build a synthetic PDF containing 2 embedded JPEG page streams
        final sampleJpegBytes = Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x00,
          0x10,
          0x4A,
          0x46,
          0x49,
          0x46,
          0x00,
          0x01,
          0x01,
          0x01,
          0x00,
          0x48,
          0x00,
          0x48,
          0x00,
          0x00,
          0xFF,
          0xDB,
          0x00,
          0x43,
          0x00,
          0x03,
          0x02,
          0x02,
          0x03,
          0x02,
          0x02,
          0x03,
          0x03,
          0x03,
          0x03,
          0x04,
          0x06,
          0x04,
          0x04,
          0x04,
          0x04,
          0x04,
          0x08,
          0x06,
          0x06,
          0x05,
          0x06,
          0x09,
          0x08,
          0x0A,
          0x0A,
          0x09,
          0x08,
          0x09,
          0x09,
          0x0A,
          0x0C,
          0x0F,
          0x0C,
          0x0A,
          0x0B,
          0x0E,
          0x0B,
          0x09,
          0x09,
          0x0D,
          0x11,
          0x0D,
          0x0E,
          0x0F,
          0x10,
          0x10,
          0x11,
          0x10,
          0x0A,
          0x0C,
          0x12,
          0x13,
          0x12,
          0x10,
          0x13,
          0x0F,
          0x10,
          0x10,
          0x10,
          0xFF,
          0xC0,
          0x00,
          0x0B,
          0x08,
          0x00,
          0x01,
          0x00,
          0x01,
          0x01,
          0x01,
          0x11,
          0x00,
          0xFF,
          0xC4,
          0x00,
          0x14,
          0x00,
          0x01,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x00,
          0x03,
          0xFF,
          0xDA,
          0x00,
          0x08,
          0x01,
          0x01,
          0x00,
          0x00,
          0x3F,
          0x00,
          0x37,
          0xFF,
          0xD9,
        ]);

        final pdfBytes = Uint8List.fromList([
          ...utf8.encode(
            '%PDF-1.4\n1 0 obj\n<< /Type /XObject /Subtype /Image /Filter /DCTDecode >>\nstream\n',
          ),
          ...sampleJpegBytes,
          ...utf8.encode(
            '\nendstream\nendobj\n2 0 obj\n<< /Type /XObject /Subtype /Image /Filter /DCTDecode >>\nstream\n',
          ),
          ...sampleJpegBytes,
          ...utf8.encode('\nendstream\nendobj\n%%EOF'),
        ]);

        // Test extractEmbeddedImages
        final extractedImages = PdfTextExtractor.extractEmbeddedImages(
          pdfBytes,
        );
        expect(extractedImages.length, 2);
        expect(extractedImages[0][0], 0xFF);
        expect(extractedImages[0][1], 0xD8);
        expect(extractedImages[1][0], 0xFF);
        expect(extractedImages[1][1], 0xD8);

        // Verify DocumentIntelligenceService scanned-pdf OCR aggregation
        final mockOcr = _MultiPageTestOcrEngine();
        DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);
        final service = DocumentIntelligenceService();

        final result = await service.analyzeDocument(
          AppPlatformFile(
            name: 'scanned_report.pdf',
            size: pdfBytes.length,
            bytes: pdfBytes,
          ),
        );

        expect(result.rawText, contains('--- Page 1 ---'));
        expect(result.rawText, contains('Scanned Page One Content'));
        expect(result.rawText, contains('--- Page 2 ---'));
        expect(result.rawText, contains('Scanned Page Two Content'));
      },
    );

    test(
      '10. Persistence serialization & restoration preserves all extracted data losslessly',
      () {
        final classification = DocumentClassifier.classify(eyeExamFixture);
        final extracted = ClinicalDataExtractor.extractAll(
          text: eyeExamFixture,
          classification: classification,
        );

        final record = MedicalRecord(
          id: 'rec-roundtrip-99',
          userId: 'usr-123',
          subjectId: 'sub-456',
          profileName: 'Self',
          title: 'Eye Examination - Drishti Clinic',
          recordType: 'Medical Records',
          date: '2025-10-12',
          doctorName: 'Dr. Suresh Patel',
          hospitalName: 'Drishti Eye Care',
          storagePath: 'patient/rec-99/doc.pdf',
          fileName: 'eye_exam.pdf',
          mimeType: 'application/pdf',
          fileSize: 45000,
          extractedData: extracted,
          fileHash: 'fnv-hash-998877',
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        // Serialize to Map
        final map = record.toMap();
        expect(map['title'], 'Eye Examination - Drishti Clinic');
        expect(map['date'], '2025-10-12');
        expect(map['created_at'], isNotNull);
        expect(map['extracted_data'], isNotNull);

        // Restore from Map
        final restored = MedicalRecord.fromMap(map);
        expect(restored.id, record.id);
        expect(restored.title, record.title);
        expect(restored.documentDate, DateTime(2025, 10, 12));
        expect(restored.createdAt, DateTime(2026, 1, 15, 10, 30));
        expect(restored.extractedData?.patientName, 'Anil Mehta');
        expect(restored.extractedData?.doctorName, 'Dr. Suresh Patel');
        expect(restored.extractedData?.documentCategory, 'Eye Examination');
        expect(restored.extractedData?.findings, isNotEmpty);
        expect(restored.fileHash, 'fnv-hash-998877');
      },
    );
  });
}

class _MultiPageTestOcrEngine implements OcrEngine {
  int _callCount = 0;

  @override
  Future<String> recognizeTextFromFile(String filePath) async => '';

  @override
  Future<String> recognizeTextFromBytes(Uint8List bytes) async {
    _callCount++;
    if (_callCount == 1) {
      return 'Scanned Page One Content';
    } else {
      return 'Scanned Page Two Content';
    }
  }
}
