import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/widgets.dart' as pw;

import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_visits_repository.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_data_extractor.dart';
import 'package:nuroved_patient/core/services/intelligence/clinical_extraction_models.dart';
import 'package:nuroved_patient/core/services/intelligence/document_classifier.dart';
import 'package:nuroved_patient/core/services/intelligence/document_intelligence_service.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_engine.dart';
import 'package:nuroved_patient/core/services/scanner/document_processing_service.dart';
import 'package:nuroved_patient/core/utils/date_parser.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/visits/controllers/visits_controller.dart';

Uint8List _createSampleJpg({int width = 200, int height = 300}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(245, 245, 245));
  img.fillRect(
    image,
    x1: 20,
    y1: 20,
    x2: width - 20,
    y2: height - 20,
    color: img.ColorRgb8(50, 50, 50),
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeProfileRepo;
  late FakeRecordsRepository fakeRecordsRepo;
  late FakeVisitsRepository fakeVisitsRepo;
  late RecordsController recordsController;
  late VisitsController visitsController;

  setUp(() {
    fakeProfileRepo = FakeProfileRepository();
    ProfileController.resetForTesting(repository: fakeProfileRepo);

    fakeRecordsRepo = FakeRecordsRepository();
    RecordsController.resetForTesting(repository: fakeRecordsRepo);
    recordsController = RecordsController.instance;

    fakeVisitsRepo = FakeVisitsRepository(recordsRepository: fakeRecordsRepo);
    VisitsController.resetForTesting(repository: fakeVisitsRepo, empty: true);
    visitsController = VisitsController.instance;
  });

  group('Phase 8 — 12-Document Automated Verification Suite', () {
    // -------------------------------------------------------------------------
    // Test 1: Scanned single-page prescription with printed date
    // -------------------------------------------------------------------------
    test('Test 1 — Scanned single-page prescription with printed date', () async {
      const ocrText = '''
Apollo Clinic
Dr. Rajesh Sharma MD
Consultation & Prescription
Date: 15/03/2024
Patient Name: John Doe
Rx:
1. Paracetamol 500mg TDS x 3 days
''';

      final mockOcr = MockOcrEngine(defaultResponse: ocrText);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);

      final pageImage = _createSampleJpg();
      final compiledPdf = await DocumentProcessingService.compileToPdf([pageImage]);

      final file = AppPlatformFile(
        name: 'scanned_prescription.pdf',
        size: compiledPdf.length,
        bytes: compiledPdf,
      );

      final analysisResult = await DocumentIntelligenceService.instance.analyzeDocument(file);
      expect(analysisResult.clinicalData, isNotNull);
      final clinical = analysisResult.clinicalData!;

      expect(clinical.effectiveMedicalDate, DateTime(2024, 3, 15));
      expect(clinical.prescriptionDate, DateTime(2024, 3, 15));

      final saveResult = await recordsController.uploadAndSaveRecord(
        title: 'Doctor Prescription',
        recordType: 'Prescription',
        date: '2024-03-15',
        doctorName: clinical.doctorName ?? 'Dr. Rajesh Sharma',
        hospitalName: clinical.providerName ?? 'Apollo Clinic',
        file: file,
        extractedData: clinical,
      );

      expect(saveResult.isSuccess, isTrue);
      final record = saveResult.dataOrNull!;
      expect(record.linkedVisitId, isNotNull);
      expect(record.timelineStatus, 'synced');

      // Verify Visit automatically created
      final visits = visitsController.visits;
      expect(visits.length, 1);
      final visit = visits.first;
      expect(visit.id, record.linkedVisitId);
      expect(visit.safeVisitDate.year, 2024);
      expect(visit.safeVisitDate.month, 3);
      expect(visit.safeVisitDate.day, 15);
      expect(visit.doctorName, contains('Rajesh Sharma'));
      expect(visit.relatedRecordIds, contains(record.id));
      expect(visit.sourceRecordId, record.id);
    });

    // -------------------------------------------------------------------------
    // Test 2: Scanned multi-page document with dates on different pages
    // -------------------------------------------------------------------------
    test('Test 2 — Scanned multi-page document with dates on different pages', () async {
      const page1Text = '--- Page 1 ---\nDr. A. Sharma\nConsultation Date: 10/01/2024\nDiagnosis: Hypertension';
      const page2Text = '--- Page 2 ---\nInvestigations: CBC, Lipid Profile';
      const page3Text = '--- Page 3 ---\nFollow-up after 2 weeks: 24/01/2024\nReview BP';
      const fullText = '$page1Text\n$page2Text\n$page3Text';

      final candidates = DateParser.extractAllDateCandidates(fullText);
      expect(candidates.length, greaterThanOrEqualTo(2));

      final consultCandidate = candidates.firstWhere((c) => c.semanticType == 'consultationDate');
      expect(consultCandidate.pageNumber, 1);
      expect(consultCandidate.date, DateTime(2024, 1, 10));

      final followUpCandidate = candidates.firstWhere((c) => c.semanticType == 'followUpDate');
      expect(followUpCandidate.pageNumber, 3);
      expect(followUpCandidate.date, DateTime(2024, 1, 24));

      final clinical = ClinicalDataExtractor.extractAll(
        text: fullText,
        classification: DocumentClassifier.classify(fullText),
      );

      expect(clinical.encounterDate, DateTime(2024, 1, 10));
      expect(clinical.consultationDate, DateTime(2024, 1, 10));
      expect(clinical.followUpDate, DateTime(2024, 1, 24));
      expect(clinical.effectiveMedicalDate, DateTime(2024, 1, 10));

      // Test automatic visit sync
      final record = MedicalRecord(
        id: 'rec-multipage-1',
        profileName: 'Self',
        title: 'Multi-page Consultation Note',
        recordType: 'Doctor Consultation',
        date: '2024-01-10',
        extractedData: clinical,
      );

      final syncRes = await visitsController.syncVisitFromMedicalRecord(record);
      expect(syncRes.isSuccess, isTrue);
      final visit = syncRes.dataOrNull!;
      expect(visit.safeVisitDate, DateTime(2024, 1, 10));
      expect(visit.safeVisitDate, isNot(DateTime(2024, 1, 24)));
    });

    // -------------------------------------------------------------------------
    // Test 3: Uploaded digital PDF with text streams and multiple dates
    // -------------------------------------------------------------------------
    test('Test 3 — Uploaded digital PDF with text streams and multiple dates', () async {
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          build: (pw.Context context) => pw.Column(
            children: [
              pw.Text('Metropolis Healthcare Lab'),
              pw.Text('Sample Collection Date: 05/06/2024 08:30'),
              pw.Text('Report Generation Date: 06/06/2024 14:00'),
              pw.Text('Printed: 07/06/2024'),
              pw.Text('HbA1c Glycated Hemoglobin: 6.5 %'),
            ],
          ),
        ),
      );
      final pdfBytes = await doc.save();

      final file = AppPlatformFile(
        name: 'metropolis_lab.pdf',
        size: pdfBytes.length,
        bytes: pdfBytes,
      );

      final result = await DocumentIntelligenceService.instance.analyzeDocument(file);
      expect(result.clinicalData, isNotNull);
      final clinical = result.clinicalData!;

      expect(clinical.sampleDate, DateTime(2024, 6, 5));
      expect(clinical.reportDate, DateTime(2024, 6, 6));
      expect(clinical.effectiveMedicalDate, DateTime(2024, 6, 6));

      final record = MedicalRecord(
        id: 'rec-lab-stream',
        profileName: 'Self',
        title: 'Metropolis Lab Report',
        recordType: 'Lab Report',
        date: '2024-06-05',
        extractedData: clinical,
      );

      final syncRes = await visitsController.syncVisitFromMedicalRecord(record);
      expect(syncRes.isSuccess, isTrue);
      final visit = syncRes.dataOrNull!;
      expect(visit.safeVisitDate, DateTime(2024, 6, 5));
      expect(visit.visitType, 'lab');
    });

    // -------------------------------------------------------------------------
    // Test 4: Uploaded digital PDF with embedded Flate-compressed image
    // -------------------------------------------------------------------------
    test('Test 4 — Uploaded digital PDF with embedded Flate-compressed image', () async {
      const ocrContent = '''
Max Healthcare
Dr. Vikram Patel
Consultation Date: 18/02/2024
Clinical OPD Note
Complaints: Joint pain and stiffness
''';

      final mockOcr = MockOcrEngine(defaultResponse: ocrContent);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);

      final imgBytes = _createSampleJpg();
      final pdfBytes = await DocumentProcessingService.compileToPdf([imgBytes]);

      final file = AppPlatformFile(
        name: 'flate_scan.pdf',
        size: pdfBytes.length,
        bytes: pdfBytes,
      );

      final analysisResult = await DocumentIntelligenceService.instance.analyzeDocument(file);
      expect(analysisResult.clinicalData, isNotNull);
      final clinical = analysisResult.clinicalData!;

      expect(clinical.effectiveMedicalDate, DateTime(2024, 2, 18));
      expect(clinical.consultationDate, DateTime(2024, 2, 18));

      final saveResult = await recordsController.uploadAndSaveRecord(
        title: 'Max Healthcare Note',
        recordType: 'Doctor Consultation',
        date: '2024-02-18',
        file: file,
        extractedData: clinical,
      );

      expect(saveResult.isSuccess, isTrue);
      final record = saveResult.dataOrNull!;
      expect(record.linkedVisitId, isNotNull);

      final visit = visitsController.visits.firstWhere((v) => v.id == record.linkedVisitId);
      expect(visit.safeVisitDate, DateTime(2024, 2, 18));
    });

    // -------------------------------------------------------------------------
    // Test 5: Indian date format (DD/MM/YYYY vs MM/DD/YYYY)
    // -------------------------------------------------------------------------
    test('Test 5 — Indian date format (DD/MM/YYYY vs MM/DD/YYYY)', () async {
      // Case A: 25/07/2024 (unambiguous DD > 12)
      final parsedA = DateParser.parseContextual('25/07/2024');
      expect(parsedA.hasValidDate, isTrue);
      expect(parsedA.isAmbiguous, isFalse);
      expect(parsedA.date, DateTime(2024, 7, 25));

      // Case B: 03/07/2024 with surrounding context indicating DD/MM/YYYY
      const contextWithDDMM = '''
Apex Diagnostic Center, Ahmedabad
Invoice Date: 25/07/2024
Report Date: 03/07/2024
''';
      final parsedB = DateParser.parseContextual('03/07/2024', surroundingText: contextWithDDMM);
      expect(parsedB.hasValidDate, isTrue);
      expect(parsedB.isAmbiguous, isFalse);
      expect(parsedB.date, DateTime(2024, 7, 3));

      // Case C: 03/07/2024 with NO context -> flagged as ambiguous
      final parsedC = DateParser.parseContextual('03/07/2024');
      expect(parsedC.isAmbiguous, isTrue);
      expect(parsedC.date, isNull);

      // Verify no visit is created when ambiguous
      final ambRecord = MedicalRecord(
        id: 'rec-amb-date',
        profileName: 'Self',
        title: 'Ambiguous Date Record',
        recordType: 'Medical Record',
        date: '03/07/2024',
        extractedData: const ExtractedDocumentData(
          rawReportDateText: '03/07/2024',
          isDateAmbiguous: true,
        ),
      );

      final syncRes = await visitsController.syncVisitFromMedicalRecord(ambRecord);
      expect(syncRes.dataOrNull, isNull);
      expect(visitsController.visits.where((v) => v.sourceRecordId == ambRecord.id), isEmpty);
    });

    // -------------------------------------------------------------------------
    // Test 6: Document with only report date, no clinical encounter date
    // -------------------------------------------------------------------------
    test('Test 6 — Document with only report date, no clinical encounter date', () async {
      const text = '''
Thyrocare Technologies Ltd.
Laboratory Investigation Report
Report Date: 12/08/2024
Lipid Profile Test
''';
      final clinical = ClinicalDataExtractor.extractAll(
        text: text,
        classification: DocumentClassifier.classify(text),
      );

      expect(clinical.reportDate, DateTime(2024, 8, 12));
      expect(clinical.encounterDate, isNull);
      expect(clinical.consultationDate, isNull);
      expect(clinical.sampleDate, isNull);

      final record = MedicalRecord(
        id: 'rec-report-only',
        profileName: 'Self',
        title: 'Thyrocare Report',
        recordType: 'Lab Report',
        date: '2024-08-12',
        extractedData: clinical,
      );

      final syncRes = await visitsController.syncVisitFromMedicalRecord(record);
      // Must NOT fabricate an in-person doctor consultation visit
      expect(syncRes.dataOrNull, isNull);
      expect(visitsController.visits.where((v) => v.sourceRecordId == record.id), isEmpty);
    });

    // -------------------------------------------------------------------------
    // Test 7: Idempotency on repeated processing
    // -------------------------------------------------------------------------
    test('Test 7 — Idempotency on repeated processing', () async {
      final record = MedicalRecord(
        id: 'rec-idempotency-1',
        profileName: 'Self',
        title: 'Initial Consultation',
        recordType: 'Doctor Consultation',
        date: '2024-04-10',
        extractedData: ExtractedDocumentData(
          encounterDate: DateTime(2024, 4, 10),
          consultationDate: DateTime(2024, 4, 10),
          doctorName: 'Dr. S. K. Joshi',
          documentCategory: 'Doctor Consultation',
        ),
      );

      // 1st sync
      final firstSync = await visitsController.syncVisitFromMedicalRecord(record);
      expect(firstSync.isSuccess, isTrue);
      final initialVisit = firstSync.dataOrNull!;
      expect(visitsController.visits.length, 1);

      // 2nd sync (e.g. title updated or re-analyzed)
      final updatedRecord = record.copyWith(
        title: 'Updated Consultation Title',
        linkedVisitId: initialVisit.id,
      );
      final secondSync = await visitsController.syncVisitFromMedicalRecord(updatedRecord);
      expect(secondSync.isSuccess, isTrue);
      final secondVisit = secondSync.dataOrNull!;

      // Verify no duplicate visit created
      expect(visitsController.visits.length, 1);
      expect(secondVisit.id, initialVisit.id);
      expect(secondVisit.relatedRecordIds, contains(record.id));
    });

    // -------------------------------------------------------------------------
    // Test 8: App restart / state reload simulation
    // -------------------------------------------------------------------------
    test('Test 8 — App restart / state reload simulation', () async {
      final record = MedicalRecord(
        id: 'rec-restart-1',
        userId: ProfileController.instance.profile.id,
        subjectId: ProfileController.instance.activeSubjectId,
        profileName: 'Self',
        title: 'Pre-restart Record',
        recordType: 'Doctor Consultation',
        date: '2024-05-15',
        extractedData: ExtractedDocumentData(
          encounterDate: DateTime(2024, 5, 15),
          doctorName: 'Dr. Verma',
          documentCategory: 'Doctor Consultation',
        ),
      );

      final syncRes = await visitsController.syncVisitFromMedicalRecord(record);
      final visit = syncRes.dataOrNull!;

      final recordWithLink = record.copyWith(
        linkedVisitId: visit.id,
        timelineStatus: 'synced',
      );
      await fakeRecordsRepo.addRecord(recordWithLink);

      // Simulate App Restart by resetting controllers while keeping the fake repositories intact
      RecordsController.resetForTesting(repository: fakeRecordsRepo);
      VisitsController.resetForTesting(repository: fakeVisitsRepo, empty: false);

      await RecordsController.instance.loadRecords();
      await VisitsController.instance.loadVisits();

      final reloadedRecords = RecordsController.instance.records;
      final reloadedVisits = VisitsController.instance.visits;

      final persistedRecord = reloadedRecords.firstWhere((r) => r.id == 'rec-restart-1');
      expect(persistedRecord.linkedVisitId, visit.id);
      expect(persistedRecord.timelineStatus, 'synced');

      final persistedVisit = reloadedVisits.firstWhere((v) => v.id == visit.id);
      expect(persistedVisit.safeVisitDate, DateTime(2024, 5, 15));
      expect(persistedVisit.relatedRecordIds, contains('rec-restart-1'));
    });

    // -------------------------------------------------------------------------
    // Test 9: Soft-delete cascading
    // -------------------------------------------------------------------------
    test('Test 9 — Soft-delete cascading', () async {
      final pageImg = _createSampleJpg();
      final validPdf = await DocumentProcessingService.compileToPdf([pageImg]);
      final file = AppPlatformFile(
        name: 'test_soft_delete.pdf',
        size: validPdf.length,
        bytes: validPdf,
      );

      final clinical = ExtractedDocumentData(
        encounterDate: DateTime(2024, 9, 20),
        doctorName: 'Dr. Desai',
        documentCategory: 'Doctor Consultation',
      );

      final saveResult = await recordsController.uploadAndSaveRecord(
        title: 'Desai Consultation',
        recordType: 'Doctor Consultation',
        date: '2024-09-20',
        file: file,
        extractedData: clinical,
      );

      final saved = saveResult.dataOrNull!;
      expect(visitsController.visits.where((v) => v.sourceRecordId == saved.id), isNotEmpty);

      // Perform soft delete
      final delResult = await recordsController.softDeleteRecord(saved.id);
      expect(delResult.isSuccess, isTrue);

      // Record is removed from active records
      expect(recordsController.records.where((r) => r.id == saved.id), isEmpty);

      // Visit is removed from active visits
      expect(visitsController.visits.where((v) => v.sourceRecordId == saved.id), isEmpty);
    });

    // -------------------------------------------------------------------------
    // Test 10: Invalid calendar dates rejected
    // -------------------------------------------------------------------------
    test('Test 10 — Invalid calendar dates rejected', () {
      final testCases = [
        '31/02/2024', // February 31
        '15/13/2024', // Month 13
        '15/03/1890', // 130+ years ago
        '15/03/2099', // Far future
      ];

      for (final dateStr in testCases) {
        final parsed = DateParser.parseContextual(dateStr);
        final isValidMedical = parsed.hasValidDate && DateParser.isValidMedicalDate(parsed.date!);
        expect(isValidMedical, isFalse, reason: 'Failed for $dateStr');
      }
    });

    // -------------------------------------------------------------------------
    // Test 11: Provenance metadata completeness
    // -------------------------------------------------------------------------
    test('Test 11 — Provenance metadata completeness', () {
      const documentText = '''
--- Page 1 ---
Metro Diagnostic Center
Sample Collected Date: 14/07/2024
Report Date: 16/07/2024
--- Page 2 ---
Dr. K. Joshi Clinic
Consultation Date: 18/07/2024
Prescription Date: 18/07/2024
Follow up date: 25/07/2024
''';

      final candidates = DateParser.extractAllDateCandidates(documentText);
      expect(candidates.isNotEmpty, isTrue);

      for (final c in candidates) {
        expect(c.rawText, isNotEmpty);
        expect(c.pageNumber, greaterThanOrEqualTo(1));
        expect(c.nearbyLabel, isNotNull);
        expect(c.sourceSnippet, isNotNull);
        expect(c.extractionMethod, isNotEmpty);
        expect(c.reviewState, isNotNull);
        expect(c.semanticType, isNotEmpty);
      }

      final clinical = ClinicalDataExtractor.extractAll(
        text: documentText,
        classification: DocumentClassifier.classify(documentText),
      );

      expect(clinical.allCandidateDates.isNotEmpty, isTrue);
      expect(clinical.provenance.containsKey('consultationDate') || clinical.provenance.containsKey('sampleDate'), isTrue);
    });

    // -------------------------------------------------------------------------
    // Test 12: Scanner and upload produce identical extraction for the same document
    // -------------------------------------------------------------------------
    test('Test 12 — Scanner and upload produce identical extraction for the same document', () async {
      const canonicalOcrText = '''
Apollo Hospitals International
Dr. Hemant Shah, MD (Cardiology)
Consultation Date: 22/08/2024
ECG Normal, BP 120/80 mmHg
Prescription: Aspirin 75mg OD
''';

      final mockOcr = MockOcrEngine(defaultResponse: canonicalOcrText);
      DocumentIntelligenceService.resetForTesting(ocrEngine: mockOcr);

      final imageBytes = _createSampleJpg();

      // Path A: Scanner studio (Captured image -> Rectified -> Compiled to PDF -> Extracted)
      final rectifiedBytes = await DocumentProcessingService.rectifyDocument(
        imageBytes,
        quad: DocumentQuad.initial(const Size(200, 300)),
        displaySize: const Size(200, 300),
      );
      final scannedPdf = await DocumentProcessingService.compileToPdf([rectifiedBytes]);
      final fileA = AppPlatformFile(
        name: 'scanned_session.pdf',
        size: scannedPdf.length,
        bytes: scannedPdf,
      );
      final resultA = await DocumentIntelligenceService.instance.analyzeDocument(fileA);

      // Path B: Uploaded direct image (Direct file upload)
      final fileB = AppPlatformFile(
        name: 'uploaded_doc.jpg',
        size: imageBytes.length,
        bytes: imageBytes,
      );
      final resultB = await DocumentIntelligenceService.instance.analyzeDocument(fileB);

      // Verify identical date extraction
      expect(resultA.clinicalData!.effectiveMedicalDate, resultB.clinicalData!.effectiveMedicalDate);
      expect(resultA.clinicalData!.effectiveMedicalDate, DateTime(2024, 8, 22));

      // Verify doctor name matching
      expect(resultA.clinicalData!.doctorName, resultB.clinicalData!.doctorName);
      expect(resultA.clinicalData!.doctorName, contains('Hemant Shah'));

      // Verify provider name matching
      expect(resultA.clinicalData!.providerName, resultB.clinicalData!.providerName);
      expect(resultA.clinicalData!.providerName, contains('Apollo'));

      // Verify equivalent visit creation
      final recordA = MedicalRecord(
        id: 'rec-path-a',
        profileName: 'Self',
        title: 'Scanner Record',
        recordType: resultA.classification.category,
        date: '2024-08-22',
        extractedData: resultA.clinicalData,
      );

      final recordB = MedicalRecord(
        id: 'rec-path-b',
        profileName: 'Self',
        title: 'Upload Record',
        recordType: resultB.classification.category,
        date: '2024-08-22',
        extractedData: resultB.clinicalData,
      );

      final visitResA = await visitsController.syncVisitFromMedicalRecord(recordA);
      final visitResB = await visitsController.syncVisitFromMedicalRecord(recordB);

      expect(visitResA.dataOrNull!.safeVisitDate, visitResB.dataOrNull!.safeVisitDate);
      expect(visitResA.dataOrNull!.doctorName, visitResB.dataOrNull!.doctorName);
    });
  });
}
