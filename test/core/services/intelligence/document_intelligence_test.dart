import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:nuroved_patient/core/services/intelligence/document_analysis_result.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';
import 'package:nuroved_patient/core/services/intelligence/document_intelligence_service.dart';
import 'package:nuroved_patient/core/services/intelligence/metadata_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_engine.dart';
import 'package:nuroved_patient/core/services/intelligence/pdf_text_extractor.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';

void main() {
  group('PdfTextExtractor', () {
    test('returns empty string for empty or non-PDF bytes', () {
      expect(PdfTextExtractor.extractText(Uint8List(0)), isEmpty);
      expect(
        PdfTextExtractor.extractText(
          Uint8List.fromList(utf8.encode('Hello World Not a PDF')),
        ),
        isEmpty,
      );
    });

    test('extracts selectable text from synthetic PDF document', () async {
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          build: (pw.Context context) => pw.Column(
            children: [
              pw.Text('Apollo Clinic'),
              pw.Text('Dr. Rajesh Sharma MD'),
              pw.Text('Patient Name: Ramesh Patel'),
              pw.Text('Date: 15/08/2023'),
              pw.Text('Complete Blood Count Hemoglobin 14.2 g/dL'),
            ],
          ),
        ),
      );

      final pdfBytes = await doc.save();
      final extracted = PdfTextExtractor.extractText(pdfBytes);
      expect(extracted, isNotEmpty);
      expect(extracted.contains('Apollo Clinic'), isTrue);
      expect(extracted.contains('Dr. Rajesh Sharma'), isTrue);
      expect(extracted.contains('Ramesh Patel'), isTrue);
      expect(extracted.contains('Complete Blood Count'), isTrue);
    });

    test('handles uncompressed raw stream safely', () {
      final rawPdf = '''
%PDF-1.4
1 0 obj
<< /Length 50 >>
stream
BT
/F1 12 Tf
(Test Uncompressed Stream) Tj
ET
endstream
endobj
%%EOF
''';
      final bytes = Uint8List.fromList(latin1.encode(rawPdf));
      final extracted = PdfTextExtractor.extractText(bytes);
      expect(extracted, contains('Test Uncompressed Stream'));
    });
  });

  group('DocumentClassifier', () {
    test('classifies laboratory reports with high confidence', () {
      const text = '''
      Metropolis Healthcare Pathology Laboratory Report
      Test: Complete Blood Count (CBC)
      Hemoglobin: 13.5 g/dL (Reference Range: 13.0 - 17.0)
      RBC Count: 4.8 million/mcL
      Specimen: Whole Blood
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, 'Lab');
      expect(res.mappedRecordType, 'Lab');
      expect(res.confidence, ConfidenceLevel.high);
      expect(res.evidenceKeywords, contains('pathology'));
    });

    test('classifies prescriptions with high confidence', () {
      const text = '''
      Rx Prescription
      Dr. Anand Mehta MBBS MD
      Paracetamol 650mg - 1 Tab twice daily after food for 5 days
      Amoxicillin 500mg - 1 Cap thrice daily
      Refill: 0
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, 'Prescription');
      expect(res.mappedRecordType, 'Medical Records');
      expect(res.confidence, ConfidenceLevel.high);
    });

    test('classifies vaccination certificates accurately', () {
      const text = '''
      Certificate of COVID-19 Vaccination
      Beneficiary Details: Dose 1 Covishield Dose 2 Completed
      Immunization Card Vaccine Name
      Batch Number: AB1234
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, 'Vaccinations');
      expect(res.mappedRecordType, 'Vaccinations');
      expect(res.confidence, ConfidenceLevel.high);
    });

    test('classifies medical bills and receipts accurately', () {
      const text = '''
      City Care Hospital
      Tax Invoice / Cash Receipt
      Invoice No: INV-98765
      Total Amount: Rs 800
      Amount Payable: Rs 800
      Payment Received with thanks.
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, 'Bills');
      expect(res.mappedRecordType, 'Bills');
      expect(res.confidence, ConfidenceLevel.high);
    });

    test('classifies discharge summaries accurately', () {
      const text = '''
      Apollo Hospitals
      Discharge Summary
      Date of Admission: 10/01/2024
      Date of Discharge: 14/01/2024
      Inpatient Course in Hospital: Patient recovered well.
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, 'Discharge Summary');
      expect(res.mappedRecordType, 'Medical Records');
      expect(res.confidence, ConfidenceLevel.high);
    });

    test('classifies radiology and imaging reports as Lab record type', () {
      const text = '''
      Department of Radiology
      Chest X-Ray PA View Report
      Radiological Findings: Both lung fields are clear. Costophrenic angles normal.
      Impression: Normal study.
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, 'Imaging');
      expect(res.mappedRecordType, 'Medical Records');
      expect(res.confidence, ConfidenceLevel.high);
    });

    test('classifies doctor visits accurately', () {
      const text = '''
      Outpatient Department OPD Consultation Note
      Chief Complaint: Persistent cough since 3 days
      Follow-up Visit after 7 days
      ''';
      final res = DocumentClassifier.classify(text);
      expect(res.category, "Doctor's Visit");
      expect(res.mappedRecordType, 'Medical Records');
    });

    test(
      'falls back to Other category with unknown confidence for unrelated text',
      () {
        const text = 'Quick brown fox jumps over the lazy dog. Random notes.';
        final res = DocumentClassifier.classify(text);
        expect(res.category, 'Other');
        expect(res.confidence, ConfidenceLevel.unknown);
      },
    );
  });

  group('MetadataExtractor', () {
    test('extracts date in dd/mm/yyyy and yyyy-mm-dd formats', () {
      const text1 = 'Date of Service: 14/08/2023 Collected at 09:00';
      final class1 = DocumentClassifier.classify(text1);
      final meta1 = MetadataExtractor.extract(
        text: text1,
        classification: class1,
      );
      expect(meta1.documentDate, isNotNull);
      expect(meta1.documentDate!.year, 2023);
      expect(meta1.documentDate!.month, 8);
      expect(meta1.documentDate!.day, 14);

      const text2 = 'Report Date: 2024-05-20 18:30:00';
      final class2 = DocumentClassifier.classify(text2);
      final meta2 = MetadataExtractor.extract(
        text: text2,
        classification: class2,
      );
      expect(meta2.documentDate, isNotNull);
      expect(meta2.documentDate!.year, 2024);
      expect(meta2.documentDate!.month, 5);
      expect(meta2.documentDate!.day, 20);
    });

    test('extracts doctor name accurately without hallucination', () {
      const textWithDoc = 'Consultant: Dr. Arvind Patel MD Physician';
      final class1 = DocumentClassifier.classify(textWithDoc);
      final meta1 = MetadataExtractor.extract(
        text: textWithDoc,
        classification: class1,
      );
      expect(meta1.doctorName, isNotNull);
      expect(meta1.doctorName, contains('Dr. Arvind Patel'));

      const textWithoutDoc = 'General receipt with no clinician mentioned.';
      final class2 = DocumentClassifier.classify(textWithoutDoc);
      final meta2 = MetadataExtractor.extract(
        text: textWithoutDoc,
        classification: class2,
      );
      expect(meta2.doctorName, isNull);
    });

    test('extracts facility name accurately', () {
      const text = 'Lilavati Hospital & Research Centre\nBlood Test Report';
      final class1 = DocumentClassifier.classify(text);
      final meta = MetadataExtractor.extract(
        text: text,
        classification: class1,
      );
      expect(meta.providerName, isNotNull);
      expect(meta.providerName, contains('Lilavati Hospital'));
    });

    test('extracts patient name accurately', () {
      const text = 'Patient Name: Sunita Sharma\nAge: 45 / Female';
      final class1 = DocumentClassifier.classify(text);
      final meta = MetadataExtractor.extract(
        text: text,
        classification: class1,
      );
      expect(meta.detectedPatientName, isNotNull);
      expect(meta.detectedPatientName, 'Sunita Sharma');
    });

    test('generates factual neutral descriptions without medical claims', () {
      const text = '''
      Apollo Hospital
      Prescription
      Dr. K. Verma
      Date: 10/10/2023
      Paracetamol 500mg
      ''';
      final class1 = DocumentClassifier.classify(text);
      final meta = MetadataExtractor.extract(
        text: text,
        classification: class1,
      );
      expect(meta.shortDescription, isNotNull);
      expect(meta.shortDescription, contains('Apollo Hospital'));
      expect(meta.shortDescription, contains('Dr. K. Verma'));
      expect(
        meta.shortDescription!.toLowerCase(),
        isNot(contains('diagnosed with')),
      );
    });

    test('generates meaningful title based on category and provider', () {
      const text = '''
      Sterling Hospital
      Pathology Laboratory Report
      Date: 25/09/2023
      ''';
      final classification = DocumentClassifier.classify(text);
      final meta = MetadataExtractor.extract(
        text: text,
        classification: classification,
      );
      expect(meta.suggestedTitle, isNotNull);
      expect(meta.suggestedTitle, contains('Sterling Hospital'));
    });
  });

  group('DocumentIntelligenceService', () {
    test('processes image bytes using MockOcrEngine', () async {
      const sampleText = '''
      Fortis Hospital
      Dr. Sanjay Rao
      Patient Name: Priya Shah
      Date: 01/02/2024
      Vaccination Certificate
      Covaxin Dose 1 Completed
      ''';

      final mockOcr = MockOcrEngine(defaultResponse: sampleText);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);
      final service = DocumentIntelligenceService.instance;

      final file = AppPlatformFile(
        name: 'scan_document.jpg',
        size: 1024,
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]),
      );

      final result = await service.analyzeDocument(
        file,
        selectedProfileName: 'Priya Shah',
      );

      expect(result.status, AnalysisStatus.completed);
      expect(result.classification.category, 'Vaccinations');
      expect(result.metadata.doctorName, contains('Dr. Sanjay Rao'));
      expect(result.metadata.providerName, contains('Fortis Hospital'));
      expect(result.metadata.detectedPatientName, 'Priya Shah');
      expect(result.patientNameMismatch, isFalse);
    });

    test('detects patient name mismatch against active profile', () async {
      const sampleText = '''
      Apex Diagnostic Center
      Patient Name: Aarav Sharma
      Date: 12/03/2024
      Pathology Laboratory Complete Blood Count
      ''';

      final mockOcr = MockOcrEngine(defaultResponse: sampleText);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);
      final service = DocumentIntelligenceService.instance;

      final file = AppPlatformFile(
        name: 'cbc_report.png',
        size: 1024,
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );

      final result = await service.analyzeDocument(
        file,
        selectedProfileName: 'Kavita Patel',
      );

      expect(result.status, AnalysisStatus.completed);
      expect(result.metadata.detectedPatientName, 'Aarav Sharma');
      expect(result.patientNameMismatch, isTrue);
      expect(result.detectedMismatchName, 'Aarav Sharma');
    });

    test('does not flag mismatch when patient names match closely', () async {
      const sampleText = '''
      Dr. K. Nair
      Patient Name: Rajesh Kumar Patel
      Date: 05/04/2024
      Prescription
      ''';

      final mockOcr = MockOcrEngine(defaultResponse: sampleText);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);
      final service = DocumentIntelligenceService.instance;

      final file = AppPlatformFile(
        name: 'prescription.jpg',
        size: 1024,
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]),
      );

      final result = await service.analyzeDocument(
        file,
        selectedProfileName: 'Rajesh Patel',
      );

      expect(result.patientNameMismatch, isFalse);
    });

    test('handles empty text gracefully without throwing', () async {
      final mockOcr = MockOcrEngine(defaultResponse: '');
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);
      final service = DocumentIntelligenceService.instance;

      final file = AppPlatformFile(
        name: 'blank.jpg',
        size: 1024,
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46]),
      );

      final result = await service.analyzeDocument(file);

      expect(result.status, AnalysisStatus.completed);
      expect(result.metadata.hasAnyField, isFalse);
      expect(result.classification.confidence, ConfidenceLevel.unknown);
    });

    test('validates minimum byte size safely', () async {
      final service = DocumentIntelligenceService.instance;
      final file = AppPlatformFile(
        name: 'corrupt.pdf',
        size: 0,
        bytes: Uint8List(0),
      );
      final result = await service.analyzeDocument(file);
      expect(result.status, AnalysisStatus.failed);
      expect(result.errorMessage, contains('empty'));
    });
  });
}
