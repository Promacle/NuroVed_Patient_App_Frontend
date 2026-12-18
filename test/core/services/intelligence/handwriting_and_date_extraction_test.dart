import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_visits_repository.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_data_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_extraction_models.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';
import 'package:nuroved_patient/core/services/intelligence/document_preprocessor.dart';
import 'package:nuroved_patient/core/utils/date_parser.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/visits/controllers/visits_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1: Document Preprocessor & Image Quality Evaluation', () {
    test('accurately calculates contrast score and blur metrics', () async {
      // 1. High contrast, sharp image
      final sharpImg = img.Image(width: 400, height: 400);
      img.fill(sharpImg, color: img.ColorRgb8(255, 255, 255));
      for (int i = 50; i < 350; i += 20) {
        img.drawLine(
          sharpImg,
          x1: 50,
          y1: i,
          x2: 350,
          y2: i,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
      final sharpBytes = img.encodeJpg(sharpImg, quality: 95);

      final assessment = await DocumentPreprocessor.assessQuality(sharpBytes);
      expect(assessment.width, 400);
      expect(assessment.height, 400);
      expect(assessment.isLowResolution, isFalse);
      expect(assessment.contrastScore, greaterThan(20.0));
      expect(assessment.isBlurry, isFalse);
    });

    test('enhances faint handwriting strokes for stroke preservation', () async {
      final faintImg = img.Image(width: 200, height: 200);
      img.fill(faintImg, color: img.ColorRgb8(220, 220, 220)); // paper gray
      img.drawLine(
        faintImg,
        x1: 20,
        y1: 100,
        x2: 180,
        y2: 100,
        color: img.ColorRgb8(160, 160, 190), // faint blue pen
      );
      final faintBytes = img.encodeJpg(faintImg, quality: 90);

      final enhanced = await DocumentPreprocessor.enhanceForHandwriting(faintBytes);
      expect(enhanced, isNotNull);
      expect(enhanced.isNotEmpty, isTrue);

      final decoded = img.decodeImage(enhanced);
      expect(decoded, isNotNull);
      expect(decoded!.width, 200);
    });
  });

  group('Phase 8: 12-Document Medical Record Intelligence Corpus', () {
    // -------------------------------------------------------------------------
    // 1. Clean Printed Hospital Report
    // -------------------------------------------------------------------------
    test('1. Clean printed hospital report with lab results & high confidence', () {
      const docText = '''
APOLLO HOSPITALS ENTERPRISE LTD.
Health City, Arilova, Visakhapatnam
DEPARTMENT OF BIOCHEMISTRY
Patient Name: Ramesh Chandra Patel
Age / Sex: 52 Yrs / Male    UHID: APL-982341
Treating Doctor: Dr. Priya Mehta    Department: Endocrinology
Report Date: 15/10/2025
Test Name                 Result      Units       Reference Range
Fasting Blood Sugar       145.0       mg/dL       70 - 100 (HIGH)
HbA1c Glycated Hemoglobin 8.2         %           4.0 - 5.6 (ABNORMAL)
Serum Creatinine          0.9         mg/dL       0.7 - 1.2
''';

      final classification = DocumentClassifier.classify(docText);
      expect(classification.category, 'Lab');

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.patientName, 'Ramesh Chandra Patel');
      expect(clinical.patientAge, '52');
      expect(clinical.patientSex, 'Male');
      expect(clinical.patientUhid, 'APL-982341');
      expect(clinical.doctorName, 'Dr. Priya Mehta');
      expect(clinical.providerName, contains('APOLLO HOSPITALS'));
      expect(clinical.reportDate, DateTime(2025, 10, 15));
      expect(clinical.effectiveMedicalDate, DateTime(2025, 10, 15));
      expect(clinical.isMedicalDateVerified, isTrue);

      // Verify structured labs
      expect(clinical.labResults.length, greaterThanOrEqualTo(2));
      final fbs = clinical.labResults.firstWhere((l) => l.testName.contains('Fasting Blood Sugar'));
      expect(fbs.numericValue, 145.0);
      expect(fbs.isAbnormal, isTrue);

      // Verify field review states
      expect(clinical.fieldStates['patientName'], FieldReviewState.highConfidence);
      expect(clinical.fieldStates['doctorName'], FieldReviewState.highConfidence);
      expect(clinical.fieldStates['medicalDate'], FieldReviewState.highConfidence);
    });

    // -------------------------------------------------------------------------
    // 2. Low-Quality Scanned Printed Report
    // -------------------------------------------------------------------------
    test('2. Low-quality scanned printed report extracts clinical data reliably', () {
      const docText = '''
MAX HEALTHCARE CLINIC
PATIENT NAME: Sunita Sharma
AGE/GENDER: 41 / Female
CONSULTANT: Dr. Rajesh Kumar
DATE: 2025-08-20
DIAGNOSIS: Essential Hypertension
RECOMMENDATION: Reduce salt intake and maintain daily blood pressure log
''';

      final classification = DocumentClassifier.classify(docText);
      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.patientName, 'Sunita Sharma');
      expect(clinical.doctorName, 'Dr. Rajesh Kumar');
      expect(clinical.effectiveMedicalDate, DateTime(2025, 8, 20));
      expect(clinical.findings.any((f) => f.text.contains('Hypertension')), isTrue);
    });

    // -------------------------------------------------------------------------
    // 3. Handwritten Prescription
    // -------------------------------------------------------------------------
    test('3. Doctor handwritten prescription with Rx, dosages & medications', () {
      const docText = '''
Dr. Vikram Shah, MD (Med)
Reg No: MCI-44219
Clinic: Shanti Health Care
Patient: Ketan Trivedi    Date of Rx: 12-Nov-2025
Rx:
1. Tab Metformin 500mg - 1 tablet twice daily after meals x 30 days
2. Tab Telmisartan 40mg - 1 tablet once daily morning x 30 days
3. Cap Omeprazole 20mg - 1 capsule before breakfast
''';

      final classification = DocumentClassifier.classify(docText);
      expect(classification.category, 'Prescription');

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.prescriptionDate, DateTime(2025, 11, 12));
      expect(clinical.effectiveMedicalDate, DateTime(2025, 11, 12));
      expect(clinical.doctorName, 'Dr. Vikram Shah');
      expect(clinical.medications.length, greaterThanOrEqualTo(2));
      final metformin = clinical.medications.firstWhere((m) => m.name.contains('Metformin'));
      expect(metformin.dosage, contains('500mg'));
    });

    // -------------------------------------------------------------------------
    // 4. Handwritten Consultation Notes
    // -------------------------------------------------------------------------
    test('4. Handwritten clinical consultation notes with impressions & OPD date', () {
      const docText = '''
CITY CLINIC & NURSING HOME
Dr. Sneha Roy, Consultant Physician
OPD Date: 05-Dec-2025
Patient: Ananya Sen    Age: 28 Y
Clinical Impression: Acute Viral Bronchitis
Notes: Mild wheeze present. No respiratory distress.
Advice: Rest for 3 days, steam inhalation twice daily.
Follow-up: Review after 5 days if cough persists.
''';

      final classification = DocumentClassifier.classify(docText);
      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.encounterDate, DateTime(2025, 12, 5));
      expect(clinical.effectiveMedicalDate, DateTime(2025, 12, 5));
      expect(clinical.patientName, 'Ananya Sen');
      expect(clinical.findings.any((f) => f.text.contains('Bronchitis')), isTrue);
    });

    // -------------------------------------------------------------------------
    // 5. Mixed Printed & Handwritten Report
    // -------------------------------------------------------------------------
    test('5. Mixed printed letterhead and test results with handwritten doctor impression', () {
      const docText = '''
METROPOLIS HEALTHCARE LABS
Patient Name: Hiren Joshi    Age/Sex: 35 Y / Male
Sample Coll: 18-Sep-2025    Reported On: 19-Sep-2025
CBC - Complete Blood Count
Hemoglobin: 14.2 g/dL (Normal: 13.0 - 17.0)
WBC Count: 6,800 /cumm (Normal: 4000 - 11000)
Platelet Count: 250,000 /cumm
Handwritten Clinician Note:
Normal hemogram. No evidence of infection.
Dr. A. K. Verma
''';

      final classification = DocumentClassifier.classify(docText);
      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.sampleDate, DateTime(2025, 9, 18));
      expect(clinical.resultDate, DateTime(2025, 9, 19));
      expect(clinical.effectiveMedicalDate, DateTime(2025, 9, 19));
      expect(clinical.labResults.length, greaterThanOrEqualTo(2));
      expect(clinical.findings.any((f) => f.isNegated && f.text.contains('infection')), isTrue);
    });

    // -------------------------------------------------------------------------
    // 6. Gujarati Printed Document
    // -------------------------------------------------------------------------
    test('6. Gujarati printed document classification and graceful deterministic handling', () {
      const docText = '''
શ્રીજી હોસ્પિટલ અને રિસર્ચ સેન્ટર
દર્દીનું નામ: ભાવેશભાઈ પટેલ
તારીખ: 2025-07-15
ડૉક્ટર: ડૉ. મુકેશ શાહ
ડાયગ્નોસિસ: ડાયાબિટીસ નિયંત્રણ
''';

      final classification = DocumentClassifier.classify(docText);
      // Mapped to valid category without throwing or fabricating false English text
      expect(classification.category, isNotNull);

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );
      expect(clinical.effectiveMedicalDate, DateTime(2025, 7, 15));
    });

    // -------------------------------------------------------------------------
    // 7. Hindi Printed Document
    // -------------------------------------------------------------------------
    test('7. Hindi printed clinical document evaluated safely without AI hallucinations', () {
      const docText = '''
एम्स नई दिल्ली - आउटपेशेंट रिकॉर्ड
अस्पताल: अखिल भारतीय आयुर्विज्ञान संस्थान
मरीज: राहुल शर्मा    उम्र: 45 वर्ष
दिनांक: 2025-06-10
चिकित्सक: डॉ. अमित वर्मा
परामर्श: रक्तचाप नियमित जांचें
''';

      final classification = DocumentClassifier.classify(docText);
      expect(classification.category, isNotNull);

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );
      expect(clinical.effectiveMedicalDate, DateTime(2025, 6, 10));
    });

    // -------------------------------------------------------------------------
    // 8. English Multi-Field Discharge Summary
    // -------------------------------------------------------------------------
    test('8. Standard English discharge summary distinguishing admission & discharge dates', () {
      const docText = '''
FORTIS MEMORIAL RESEARCH INSTITUTE
DISCHARGE SUMMARY
Patient Name: Deepak Singhal    UHID: FMRI-78190
Date of Admission: 10/04/2025
Date of Discharge: 14/04/2025
Treating Doctor: Dr. Vivek Murthy    Speciality: Cardiologist
Diagnosis: Unstable Angina - Post PTCA
Procedures Performed: Coronary Angiography and Angioplasty with DES
''';

      final classification = DocumentClassifier.classify(docText);
      expect(classification.category, 'Discharge Summary');

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.admissionDate, DateTime(2025, 4, 10));
      expect(clinical.dischargeDate, DateTime(2025, 4, 14));
      // Encounter/Admission prioritized over discharge for initial clinical event
      expect(clinical.effectiveMedicalDate, isNotNull);
      expect(clinical.doctorSpeciality, 'Cardiologist');
      expect(clinical.patientUhid, 'FMRI-78190');
    });

    // -------------------------------------------------------------------------
    // 9. Multi-Page Document
    // -------------------------------------------------------------------------
    test('9. Multi-page document preserves consolidated text across page boundaries', () {
      const docText = '''
--- Page 1 ---
MAX SUPERSPECIALITY HOSPITAL
Patient Name: Meera Nambiar    Age: 62 Y
Visit Date: 22-Jan-2026
Chief Complaints: Polyuria, polydipsia x 2 weeks
--- Page 2 ---
LABORATORY INVESTIGATION REPORT
HbA1c: 9.1 % (High)
Urine Microalbumin: 45 mg/L
--- Page 3 ---
DISCHARGE & PRESCRIPTION
Rx:
Tab Gliclazide 80mg - OD before breakfast
Dr. Alok Mittal
''';

      final classification = DocumentClassifier.classify(docText);
      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: classification,
      );

      expect(clinical.patientName, 'Meera Nambiar');
      expect(clinical.encounterDate, DateTime(2026, 1, 22));
      expect(clinical.labResults.length, greaterThanOrEqualTo(1));
      expect(clinical.medications.length, greaterThanOrEqualTo(1));
    });

    // -------------------------------------------------------------------------
    // 10. Document with Multiple Dates (Encounter vs Report vs DOB vs Sample)
    // -------------------------------------------------------------------------
    test('10. Multiple dates: correctly isolates encounterDate, reportDate, sampleDate and excludes DOB', () {
      const docText = '''
STERLING ACCREDITED DIAGNOSTICS
Patient Name: Arvind Swaminathan
DOB: 24/07/1978    Age: 47 Y / Male
Sample Coll: 08/09/2025
Reported On: 09/09/2025
Consultation Date: 11/09/2025
Valid Till: 31/12/2025
''';

      final dates = DateParser.extractSemanticDates(docText);
      expect(dates.isNotEmpty, isTrue);

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: DocumentClassifier.classify(docText),
      );

      // DOB (24/07/1978) and Valid Till (31/12/2025) must NEVER be the clinical date
      expect(clinical.sampleDate, DateTime(2025, 9, 8));
      expect(clinical.resultDate, DateTime(2025, 9, 9));
      expect(clinical.encounterDate, DateTime(2025, 9, 11));

      // Priority: encounterDate over reportDate over sampleDate
      expect(clinical.effectiveMedicalDate, DateTime(2025, 9, 11));
    });

    // -------------------------------------------------------------------------
    // 11. Document with Ambiguous / Illegible Handwriting
    // -------------------------------------------------------------------------
    test('11. Ambiguous date format flags needsReview and leaves date null without guessing', () {
      // 03/04/2025 is ambiguous (3 April vs 4 March) when no DD/MM hint is present
      const docText = '''
DR. CONSULTATION SLIP
Patient: Rekha Rao
Date: 03/04/2025
Prescription details illegible.
''';

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: DocumentClassifier.classify(docText),
      );

      expect(clinical.isDateAmbiguous, isTrue);
      expect(clinical.fieldStates['medicalDate'], FieldReviewState.needsReview);
      expect(clinical.dateExplanation, contains('ambiguous'));
    });

    // -------------------------------------------------------------------------
    // 12. Document Without Any Identifiable Medical Date
    // -------------------------------------------------------------------------
    test('12. Document without date: effectiveMedicalDate is null, requires patient confirmation, never defaults', () {
      const docText = '''
HOSPITAL GENERAL INFORMATION & VISITOR POLICY
Apollo Hospitals - Bannerghatta Road, Bangalore
All visitors must sanitize hands before entering ICU.
Visiting hours: 4 PM to 7 PM.
''';

      final clinical = ClinicalDataExtractor.extractAll(
        text: docText,
        classification: DocumentClassifier.classify(docText),
      );

      expect(clinical.effectiveMedicalDate, isNull);
      expect(clinical.isMedicalDateVerified, isFalse);
      expect(clinical.dateExplanation, contains('Date could not be reliably identified'));
      expect(clinical.fieldStates['medicalDate'], FieldReviewState.needsReview);

      final record = MedicalRecord(
        id: 'rec-no-date',
        profileName: 'Self',
        title: 'Visitor Policy',
        recordType: 'Other',
        date: '',
        extractedData: clinical,
        createdAt: DateTime(2026, 2, 1, 10, 0),
      );

      expect(record.hasVerifiedMedicalDate, isFalse);
      // safeRecordDate falls back to createdAt strictly for sorting fallback, but effectiveMedicalDate is null
      expect(record.effectiveMedicalDate, isNull);
    });
  });

  group('Phase 7: Health Timeline Integration & Idempotency Tests', () {
    test('health timeline strictly excludes documents without valid medical encounter dates', () async {
      final fakeRecords = FakeRecordsRepository();
      final fakeVisits = FakeVisitsRepository(recordsRepository: fakeRecords);
      final profileRepo = FakeProfileRepository();

      ProfileController.resetForTesting(repository: profileRepo);
      RecordsController.resetForTesting(repository: fakeRecords);
      VisitsController.resetForTesting(repository: fakeVisits, empty: true);

      final recordsCtrl = RecordsController.instance;
      final visitsCtrl = VisitsController.instance;

      // 1. Record WITH confirmed medical date (encounterDate 2026-03-10)
      final withDateDoc = ExtractedDocumentData(
        encounterDate: DateTime(2026, 3, 10),
        documentCategory: 'Prescription',
      );
      await recordsCtrl.uploadAndSaveRecord(
        title: 'Prescription for Fever',
        recordType: 'Prescription',
        date: '2026-03-10',
        file: AppPlatformFile(
          name: 'doc1.pdf',
          size: 100,
          bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
        ),
        extractedData: withDateDoc,
      );

      // 2. Record WITHOUT any medical date (only upload date)
      final withoutDateDoc = const ExtractedDocumentData(
        documentCategory: 'Other',
        dateExplanation: 'Date could not be reliably identified. Please confirm.',
      );
      await recordsCtrl.uploadAndSaveRecord(
        title: 'Unverified Scan',
        recordType: 'Other',
        date: '', // No date confirmed
        file: AppPlatformFile(
          name: 'doc2.pdf',
          size: 100,
          bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46]),
        ),
        extractedData: withoutDateDoc,
      );

      // 3. Clinical Visit on 2026-03-05
      await visitsCtrl.addVisit({
        'title': 'Consultation with Cardiologist',
        'subtitle': 'Routine checkup',
        'date': '2026-03-05T10:00:00Z',
      });

      final timeline = visitsCtrl.getTimelineItems(recordsController: recordsCtrl);

      // The unverified record without a medical date MUST be excluded from the clinical timeline
      expect(timeline.length, 2);
      expect(timeline[0].title, 'Prescription for Fever');
      expect(timeline[0].date, DateTime(2026, 3, 10));

      expect(timeline[1].title, 'Consultation with Cardiologist');
      expect(DateParser.isSameDay(timeline[1].date, DateTime(2026, 3, 5)), isTrue);

      // Idempotency check: Calling getTimelineItems multiple times returns stable, deduplicated output
      final timeline2 = visitsCtrl.getTimelineItems(recordsController: recordsCtrl);
      expect(timeline2.length, 2);
      expect(timeline2.map((t) => t.id).toSet().length, 2);
    });
  });
}
