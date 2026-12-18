import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_data_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_extraction_models.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';

void main() {
  group('ClinicalDataExtractor - Deterministic Extraction Engine', () {
    const sampleLabReport = '''
MetroCare Diagnostics & Laboratory
Pathology & Clinical Reference Center
123 Health Boulevard, Metro City
Consultant: Dr. Arvind Mehta, MD (Pathology)

PATIENT DEMOGRAPHICS
Patient Name: Rajesh Sharma      Age/Sex: 48 Y / Male     Date: 14/05/2026
Referred By: Dr. Priya Nair, MD  Reg No: MC-994821

CLINICAL INVESTIGATIONS - BIOCHEMISTRY & HAEMATOLOGY
Investigation           Observed Value    Reference Range    Units     Status
-----------------------------------------------------------------------------
Fasting Blood Sugar     168               70 - 100           mg/dL     High
HbA1c                   8.4               4.0 - 5.6          %         High
Total Cholesterol       245               < 200              mg/dL     High
Serum Creatinine        1.1               0.7 - 1.3          mg/dL     Normal
Hemoglobin              13.8              13.0 - 17.0        g/dL      Normal
TSH                     3.2               0.4 - 4.5          uIU/mL    Normal
Platelet Count          85000             150000 - 450000    /mcL      Low

CLINICAL IMPRESSION & FINDINGS:
1. Significant Fasting Hyperglycemia and elevated Glycated Hemoglobin indicative of uncontrolled Type 2 Diabetes Mellitus.
2. Essential Hypertension noted in clinical history.
3. Patient denies chest pain and no shortness of breath reported.
4. No evidence of myocardial infarction or acute coronary syndrome.
5. Rule out diabetic nephropathy.

ADVICE:
Strict diabetic diet and lifestyle modification.
Review with Diabetologist Dr. Priya Nair in 2 weeks.
''';

    const samplePrescription = '''
CITY HEART & METABOLIC CLINIC
Dr. Priya Nair, MBBS, MD (Internal Medicine)
Reg No: MCI-2014-88421
Date: 15/05/2026
Patient: Rajesh Sharma, 48 yrs, Male

Rx:
1. Tab. Metformin 500 mg - 1 tablet twice daily after meals for 30 days
2. Tab. Glimepiride 1 mg - 1 tablet once daily before breakfast for 30 days
3. Tab. Atorvastatin 20 mg - 1 tablet at bedtime for 30 days
4. Tab. Telmisartan 40 mg - 1 tab daily morning for 30 days

Advised:
Avoid high carbohydrate food.
Regular morning walks for 30 minutes.
Follow up with HbA1c test after 3 months.
''';

    test('extracts patient and provider identity deterministically', () {
      final classification = DocumentClassifier.classify(sampleLabReport);
      final data = ClinicalDataExtractor.extractAll(
        text: sampleLabReport,
        classification: classification,
      );

      expect(data.patientName, equals('Rajesh Sharma'));
      expect(data.providerName, contains('MetroCare Diagnostics & Laboratory'));
      expect(data.reportDate, isNotNull);
      expect(data.reportDate!.day, equals(14));
      expect(data.reportDate!.month, equals(5));
      expect(data.reportDate!.year, equals(2026));
    });

    test('extracts quantitative lab test results with ranges and flags', () {
      final classification = DocumentClassifier.classify(sampleLabReport);
      final data = ClinicalDataExtractor.extractAll(
        text: sampleLabReport,
        classification: classification,
      );

      expect(data.labResults, isNotEmpty);

      final fbs = data.labResults.firstWhere(
        (r) => r.testName.toLowerCase().contains('fasting blood sugar'),
      );
      expect(fbs.value, equals('168'));
      expect(fbs.unit, equals('mg/dL'));
      expect(fbs.referenceRange, equals('70 - 100'));
      expect(fbs.isAbnormal, isTrue);
      expect(fbs.flag, equals('HIGH'));

      final hba1c = data.labResults.firstWhere(
        (r) => r.testName.toLowerCase().contains('hba1c'),
      );
      expect(hba1c.value, equals('8.4'));
      expect(hba1c.unit, equals('%'));
      expect(hba1c.isAbnormal, isTrue);

      final creatinine = data.labResults.firstWhere(
        (r) => r.testName.toLowerCase().contains('creatinine'),
      );
      expect(creatinine.value, equals('1.1'));
      expect(creatinine.isAbnormal, isFalse);

      final platelets = data.labResults.firstWhere(
        (r) => r.testName.toLowerCase().contains('platelet'),
      );
      expect(platelets.value, equals('85000'));
      expect(platelets.flag, equals('LOW'));
      expect(platelets.isAbnormal, isTrue);
    });

    test(
      'extracts medication list with dosage, frequency, and instructions',
      () {
        final classification = DocumentClassifier.classify(samplePrescription);
        final data = ClinicalDataExtractor.extractAll(
          text: samplePrescription,
          classification: classification,
        );

        expect(data.medications, isNotEmpty);
        expect(data.medications.length, greaterThanOrEqualTo(3));

        final metformin = data.medications.firstWhere(
          (m) => m.name.toLowerCase().contains('metformin'),
        );
        expect(metformin.dosage, equals('500 mg'));
        expect(metformin.frequency, isNotNull);
        expect(metformin.frequency!.toLowerCase(), contains('twice daily'));

        final atorvastatin = data.medications.firstWhere(
          (m) => m.name.toLowerCase().contains('atorvastatin'),
        );
        expect(atorvastatin.dosage, equals('20 mg'));
        expect(atorvastatin.instructions?.toLowerCase(), contains('bedtime'));
      },
    );

    test('strictly suppresses negated and hypothetical findings', () {
      final classification = DocumentClassifier.classify(sampleLabReport);
      final data = ClinicalDataExtractor.extractAll(
        text: sampleLabReport,
        classification: classification,
      );

      // Confirmed findings should have isNegated = false
      final confirmed = data.findings
          .where((f) => !f.isNegated)
          .map((f) => f.text.toLowerCase())
          .toList();

      expect(confirmed.any((f) => f.contains('diabetes')), isTrue);
      expect(confirmed.any((f) => f.contains('hypertension')), isTrue);

      // Negated / ruled out findings must NOT be present as confirmed findings
      expect(confirmed.any((f) => f.contains('chest pain')), isFalse);
      expect(confirmed.any((f) => f.contains('shortness of breath')), isFalse);
      expect(
        confirmed.any((f) => f.contains('myocardial infarction')),
        isFalse,
      );
      expect(
        confirmed.any((f) => f.contains('acute coronary syndrome')),
        isFalse,
      );
      expect(confirmed.any((f) => f.contains('nephropathy')), isFalse);
    });

    test('evaluates conservative attention indicators and safety alerts', () {
      final classification = DocumentClassifier.classify(sampleLabReport);
      final data = ClinicalDataExtractor.extractAll(
        text: sampleLabReport,
        classification: classification,
      );

      expect(data.attentionResult, isNotNull);
      // High blood sugar or low platelets trigger attention
      expect(
        data.attentionResult.level,
        isNot(equals(AttentionIndicatorLevel.noneDetected)),
      );
      expect(data.attentionResult.reasons, isNotEmpty);
    });

    test('computes deterministic provenance and extraction quality', () {
      final classification = DocumentClassifier.classify(sampleLabReport);
      final data = ClinicalDataExtractor.extractAll(
        text: sampleLabReport,
        classification: classification,
      );

      expect(data.provenance, isNotNull);
      expect(data.provenance.isNotEmpty, isTrue);
      expect(data.provenance.containsKey('patientName'), isTrue);
      expect(
        data.provenance['patientName']?.extractedValue,
        equals('Rajesh Sharma'),
      );
      expect(data.provenance['patientName']?.method, isNotEmpty);
    });

    test('generates factual, non-hallucinated summary', () {
      final classification = DocumentClassifier.classify(sampleLabReport);
      final data = ClinicalDataExtractor.extractAll(
        text: sampleLabReport,
        classification: classification,
      );

      expect(data.summary, isNotNull);
      expect(data.summary, isNotEmpty);
      expect(data.summary, contains('MetroCare Diagnostics & Laboratory'));
    });

    test(
      'deterministic 64-bit FNV-1a hash matches across identical bytes and differs across changes',
      () {
        final bytes1 = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
        final bytes2 = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]);
        final bytes3 = Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 9]);

        final hash1 = ClinicalDataExtractor.computeDeterministicFileHash(
          bytes1,
        );
        final hash2 = ClinicalDataExtractor.computeDeterministicFileHash(
          bytes2,
        );
        final hash3 = ClinicalDataExtractor.computeDeterministicFileHash(
          bytes3,
        );

        expect(hash1, equals(hash2));
        expect(hash1, isNot(equals(hash3)));
        expect(hash1.length, equals(16)); // 16-hex characters (64-bit)
      },
    );
  });

  group('DocumentClassifier - 9 Category Coverage', () {
    test('classifies all required 9 medical document categories', () {
      expect(
        DocumentClassifier.classify(
          'Prescription Rx Tab Metformin 500mg once daily',
        ).category,
        equals('Prescription'),
      );
      expect(
        DocumentClassifier.classify(
          'Diagnostic Pathology Lab Report Blood Glucose HbA1c reference range',
        ).category,
        equals('Lab'),
      );
      expect(
        DocumentClassifier.classify(
          'Radiology Report X-Ray Chest PA View computed tomography impression:',
        ).category,
        equals('Imaging'),
      );
      expect(
        DocumentClassifier.classify(
          'Hospital Discharge Summary Inpatient Admission Course condition at discharge',
        ).category,
        equals('Discharge Summary'),
      );
      expect(
        DocumentClassifier.classify(
          'OPD Consultation Note Outpatient Department Chief Complaint vital signs',
        ).category,
        equals("Doctor's Visit"),
      );
      expect(
        DocumentClassifier.classify(
          'Medical Certificate Certificate of Fitness Leave from Duty unfit for duty',
        ).category,
        equals('Medical Certificate'),
      );
      expect(
        DocumentClassifier.classify(
          'Hospital Tax Invoice Bill Payment Received Total Amount cashier',
        ).category,
        equals('Bills'),
      );
      expect(
        DocumentClassifier.classify(
          'Vaccine Administration Record Immunization Dose 1 Covaxin booster dose',
        ).category,
        equals('Vaccinations'),
      );
      expect(
        DocumentClassifier.classify(
          'Ophthalmology Eye Examination Visual Acuity Refraction Snellen Chart spherical',
        ).category,
        equals('Eye Examination'),
      );
    });
  });
}
