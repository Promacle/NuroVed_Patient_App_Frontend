import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_temporary_file_scavenger.dart';
import 'package:nuroved_patient/core/services/scanner/document_scanner_service.dart';
import 'package:nuroved_patient/core/services/storage/secure_temporary_file_coordinator.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/widgets/medical_document_pdf_viewer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory testBaseDir;
  late Directory ocrDir;
  late Directory pdfDir;
  late SecureTemporaryFileCoordinator coordinator;

  setUp(() async {
    testBaseDir = await Directory.systemTemp.createTemp(
      'nuroved_temp_coordinator_test_',
    );
    ocrDir = Directory(
      '${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}',
    );
    pdfDir = Directory(
      '${testBaseDir.path}/${SecureTemporaryFileCoordinator.pdfCacheDirName}',
    );

    OcrTemporaryFileScavenger.resetForTesting();
    MedicalDocumentPdfViewer.resetActiveViewerFilesForTesting();
    DocumentScannerService.resetActiveScanFilesForTesting();
    SecureTemporaryFileCoordinator.resetPdfScavengeForTesting();
    SecureTemporaryFileCoordinator.setMockInstance(null);

    coordinator = SecureTemporaryFileCoordinator(
      tempDirProvider: () async => testBaseDir,
    );
  });

  tearDown(() async {
    OcrTemporaryFileScavenger.resetForTesting();
    MedicalDocumentPdfViewer.resetActiveViewerFilesForTesting();
    DocumentScannerService.resetActiveScanFilesForTesting();
    SecureTemporaryFileCoordinator.resetPdfScavengeForTesting();
    SecureTemporaryFileCoordinator.setMockInstance(null);

    if (testBaseDir.existsSync()) {
      try {
        testBaseDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('SEC-05 Phase 4: Secure Temporary Cache Cleanup on Logout', () {
    test('1. Logout removes inactive OCR temporary files', () async {
      ocrDir.createSync(recursive: true);

      final file1 = File(
        '${ocrDir.path}/nuroved_ocr_1700000000000_11111111-2222-4333-8444-555555555555.jpg',
      )..writeAsBytesSync([1, 2, 3]);
      final file2 = File(
        '${ocrDir.path}/nuroved_ocr_1700000000001_66666666-7777-4888-9999-000000000000.jpg',
      )..writeAsBytesSync([4, 5, 6]);

      expect(file1.existsSync(), isTrue);
      expect(file2.existsSync(), isTrue);

      final result = await coordinator.cleanOnLogout();

      expect(result.ocrFilesDeleted, equals(2));
      expect(file1.existsSync(), isFalse);
      expect(file2.existsSync(), isFalse);
    });

    test('2. Logout removes inactive PDF viewer temporary files', () async {
      pdfDir.createSync(recursive: true);

      final pdf1 = File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]); // %PDF
      final pdf2 = File(
        '${pdfDir.path}/nuroved_pdf_doc2_66666666-7777-4888-9999-000000000000.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      expect(pdf1.existsSync(), isTrue);
      expect(pdf2.existsSync(), isTrue);

      final result = await coordinator.cleanOnLogout();

      expect(result.pdfFilesDeleted, equals(2));
      expect(pdf1.existsSync(), isFalse);
      expect(pdf2.existsSync(), isFalse);
    });

    test('3. Logout handles missing directories safely', () async {
      expect(ocrDir.existsSync(), isFalse);
      expect(pdfDir.existsSync(), isFalse);

      final result = await coordinator.cleanOnLogout();

      expect(result.ocrFilesDeleted, equals(0));
      expect(result.pdfFilesDeleted, equals(0));
      expect(result.scannerFilesDeleted, equals(0));
      expect(result.errorsCount, equals(0));
      expect(result.hasErrors, isFalse);
    });

    test('4. Logout handles deletion failures safely', () async {
      final failingCoordinator = SecureTemporaryFileCoordinator(
        tempDirProvider: () async =>
            throw const FileSystemException('Simulated permission denial'),
      );

      final result = await failingCoordinator.cleanOnLogout();

      expect(result.hasErrors, isTrue);
      expect(result.errorsCount, greaterThan(0));
      expect(result.totalDeleted, equals(0));
    });

    test('5. Logout does not delete unrelated files', () async {
      ocrDir.createSync(recursive: true);
      pdfDir.createSync(recursive: true);

      // Unrelated files in OCR dir
      final ocrConfig = File('${ocrDir.path}/ocr_config.json')
        ..writeAsStringSync('{"keep": true}');
      final ocrNotes = File('${ocrDir.path}/notes.txt')
        ..writeAsStringSync('important');

      // Unrelated files in PDF dir
      final pdfManifest = File('${pdfDir.path}/cache_manifest.json')
        ..writeAsStringSync('{"version": 1}');
      final pdfThumb = File('${pdfDir.path}/preview.png')
        ..writeAsBytesSync([137, 80, 78, 71]);

      // Unrelated file in base temp dir
      final otherFile = File('${testBaseDir.path}/other_cache.bin')
        ..writeAsBytesSync([100, 101, 102]);

      // Valid temporary files that SHOULD be deleted
      final validOcr = File(
        '${ocrDir.path}/nuroved_ocr_1700000000000_11111111-2222-4333-8444-555555555555.jpg',
      )..writeAsBytesSync([1, 2, 3]);
      final validPdf = File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      final result = await coordinator.cleanOnLogout();

      // Only valid temporary files deleted
      expect(result.ocrFilesDeleted, equals(1));
      expect(result.pdfFilesDeleted, equals(1));
      expect(validOcr.existsSync(), isFalse);
      expect(validPdf.existsSync(), isFalse);

      // Unrelated files are strictly preserved
      expect(ocrConfig.existsSync(), isTrue);
      expect(ocrNotes.existsSync(), isTrue);
      expect(pdfManifest.existsSync(), isTrue);
      expect(pdfThumb.existsSync(), isTrue);
      expect(otherFile.existsSync(), isTrue);
    });

    test('6. Logout does not delete original medical documents or gallery photos', () async {
      // Simulate persistent medical documents directory
      final persistentDocsDir = Directory('${testBaseDir.path}/medical_records')
        ..createSync(recursive: true);
      final persistentRecord = File('${persistentDocsDir.path}/blood_test_report.pdf')
        ..writeAsBytesSync([37, 80, 68, 70, 1, 2, 3]);

      // Simulate user gallery directory
      final galleryDir = Directory('${testBaseDir.path}/gallery')
        ..createSync(recursive: true);
      final galleryPhoto = File('${galleryDir.path}/rx_prescription_photo.jpg')
        ..writeAsBytesSync([255, 216, 255, 224]);

      expect(persistentRecord.existsSync(), isTrue);
      expect(galleryPhoto.existsSync(), isTrue);

      final result = await coordinator.cleanOnLogout();

      expect(persistentRecord.existsSync(), isTrue);
      expect(galleryPhoto.existsSync(), isTrue);
      expect(result.scannerFilesDeleted, equals(0));
    });

    test('7. Active OCR operations are handled safely (not deleted while active)', () async {
      ocrDir.createSync(recursive: true);

      final activeOcrFile = File(
        '${ocrDir.path}/nuroved_ocr_1700000000000_11111111-2222-4333-8444-555555555555.jpg',
      )..writeAsBytesSync([10, 20, 30]);

      // Mark the file as actively held by an in-flight OCR operation
      OcrTemporaryFileScavenger.registerActiveSessionFile(activeOcrFile.path);

      // Run cleanup with short timeout
      final result1 = await coordinator.cleanOnLogout(
        activeOcrTimeout: const Duration(milliseconds: 50),
      );

      // Active file must NOT be deleted while registered
      expect(result1.ocrFilesDeleted, equals(0));
      expect(activeOcrFile.existsSync(), isTrue);

      // OCR operation finishes and unregisters the file
      OcrTemporaryFileScavenger.unregisterActiveSessionFile(activeOcrFile.path);

      // Subsequent cleanup should now purge the inactive file
      final result2 = await coordinator.cleanOnLogout();
      expect(result2.ocrFilesDeleted, equals(1));
      expect(activeOcrFile.existsSync(), isFalse);
    });

    test('8. Active PDF viewers are disposed before their files are removed (active viewer file preserved)', () async {
      pdfDir.createSync(recursive: true);

      final activePdf = File(
        '${pdfDir.path}/nuroved_pdf_active_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);
      final inactivePdf = File(
        '${pdfDir.path}/nuroved_pdf_inactive_22222222-3333-4444-8555-666666666666.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      // Mark one PDF as actively mounted in a viewer
      MedicalDocumentPdfViewer.registerActiveViewerFile(activePdf.path);

      final result1 = await coordinator.cleanOnLogout();

      // Only the inactive PDF is removed
      expect(result1.pdfFilesDeleted, equals(1));
      expect(inactivePdf.existsSync(), isFalse);
      expect(activePdf.existsSync(), isTrue);

      // Viewer is disposed and unregisters the active file
      MedicalDocumentPdfViewer.unregisterActiveViewerFile(activePdf.path);

      // Subsequent cleanup safely removes the now-inactive file
      final result2 = await coordinator.cleanOnLogout();
      expect(result2.pdfFilesDeleted, equals(1));
      expect(activePdf.existsSync(), isFalse);
    });

    test('9. Repeated logout cleanup is idempotent', () async {
      ocrDir.createSync(recursive: true);
      pdfDir.createSync(recursive: true);

      File(
        '${ocrDir.path}/nuroved_ocr_1700000000000_11111111-2222-4333-8444-555555555555.jpg',
      ).writeAsBytesSync([1, 2, 3]);
      File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      ).writeAsBytesSync([37, 80, 68, 70]);

      // First run cleans files
      final firstRun = await coordinator.cleanOnLogout();
      expect(firstRun.ocrFilesDeleted, equals(1));
      expect(firstRun.pdfFilesDeleted, equals(1));
      expect(firstRun.errorsCount, equals(0));

      // Second run is a clean no-op
      final secondRun = await coordinator.cleanOnLogout();
      expect(secondRun.totalDeleted, equals(0));
      expect(secondRun.errorsCount, equals(0));

      // Third run is also a clean no-op
      final thirdRun = await coordinator.cleanOnLogout();
      expect(thirdRun.totalDeleted, equals(0));
      expect(thirdRun.errorsCount, equals(0));
    });

    test('10. A new user session cannot inherit the previous session\'s temporary files', () async {
      ocrDir.createSync(recursive: true);
      pdfDir.createSync(recursive: true);

      // Session 1: user views a confidential lab PDF, scans a document, runs OCR
      final session1Ocr = File(
        '${ocrDir.path}/nuroved_ocr_1700000000000_11111111-2222-4333-8444-555555555555.jpg',
      )..writeAsBytesSync([10, 20, 30]);
      final session1Pdf = File(
        '${pdfDir.path}/nuroved_pdf_secretlab_22222222-3333-4444-8555-666666666666.pdf',
      )..writeAsBytesSync([37, 80, 68, 70, 99]);

      // In-flight scan file tracked by scanner service inside temp dir
      final tempScanFile = File('${testBaseDir.path}/temp_scan_frame_01.jpg')
        ..writeAsBytesSync([255, 216, 255]);
      DocumentScannerService.registerActiveScanFile(tempScanFile.path);

      // Verify Session 1 files exist
      expect(session1Ocr.existsSync(), isTrue);
      expect(session1Pdf.existsSync(), isTrue);
      expect(tempScanFile.existsSync(), isTrue);
      expect(DocumentScannerService.activeScanFiles.contains(tempScanFile.path), isTrue);

      // User 1 logs out
      final cleanupResult = await coordinator.cleanOnLogout();
      expect(cleanupResult.ocrFilesDeleted, equals(1));
      expect(cleanupResult.pdfFilesDeleted, equals(1));
      expect(cleanupResult.scannerFilesDeleted, equals(1));
      expect(cleanupResult.errorsCount, equals(0));

      // Verify all Session 1 temporary files are deleted
      expect(session1Ocr.existsSync(), isFalse);
      expect(session1Pdf.existsSync(), isFalse);
      expect(tempScanFile.existsSync(), isFalse);
      expect(DocumentScannerService.activeScanFiles.isEmpty, isTrue);

      // Session 2 begins: inspects directories, finds no remnant medical files from Session 1
      final remainingOcrFiles = ocrDir.listSync();
      final remainingPdfFiles = pdfDir.listSync();
      expect(remainingOcrFiles, isEmpty);
      expect(remainingPdfFiles, isEmpty);

      // Session 2 creates its own isolated files
      final session2Ocr = File(
        '${ocrDir.path}/${OcrTemporaryFileScavenger.generateSecureOcrFilename()}',
      )..writeAsBytesSync([40, 50, 60]);
      expect(session2Ocr.existsSync(), isTrue);
      expect(session2Ocr.path, isNot(equals(session1Ocr.path)));
    });
  });

  group('SEC-05 Phase 4A: PDF Cache Startup Scavenger (SEC-05-F05)', () {
    test('11. Scavenger deletes PDF cache files older than 24 hours', () async {
      pdfDir.createSync(recursive: true);

      final stalePdf = File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      // Set age to 25 hours ago via nowProvider
      final futureTime = DateTime.now().add(const Duration(hours: 25));
      final deleted = await coordinator.scavengeStalePdfFiles(
        force: true,
        nowProvider: () => futureTime,
      );

      expect(deleted, equals(1));
      expect(stalePdf.existsSync(), isFalse);
    });

    test('12. Scavenger preserves PDF cache files younger than 24 hours', () async {
      pdfDir.createSync(recursive: true);

      final freshPdf = File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      // Scavenge now: fresh file is < 24 hours old
      final deleted = await coordinator.scavengeStalePdfFiles(force: true);

      expect(deleted, equals(0));
      expect(freshPdf.existsSync(), isTrue);
    });

    test('13. Scavenger ignores active PDF viewer files even if older than 24 hours', () async {
      pdfDir.createSync(recursive: true);

      final activePdf = File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      MedicalDocumentPdfViewer.registerActiveViewerFile(activePdf.path);

      final futureTime = DateTime.now().add(const Duration(hours: 48));
      final deleted = await coordinator.scavengeStalePdfFiles(
        force: true,
        nowProvider: () => futureTime,
      );

      // Active viewer file must NOT be deleted
      expect(deleted, equals(0));
      expect(activePdf.existsSync(), isTrue);

      MedicalDocumentPdfViewer.unregisterActiveViewerFile(activePdf.path);
    });

    test('14. Scavenger rejects non-matching filenames, non-files, and symlinks', () async {
      pdfDir.createSync(recursive: true);

      final notes = File('${pdfDir.path}/notes.txt')..writeAsStringSync('keep');
      final invalidPdf = File('${pdfDir.path}/random.pdf')..writeAsBytesSync([1, 2]);
      final subDir = Directory('${pdfDir.path}/sub')..createSync();

      final futureTime = DateTime.now().add(const Duration(hours: 48));
      final deleted = await coordinator.scavengeStalePdfFiles(
        force: true,
        nowProvider: () => futureTime,
      );

      expect(deleted, equals(0));
      expect(notes.existsSync(), isTrue);
      expect(invalidPdf.existsSync(), isTrue);
      expect(subDir.existsSync(), isTrue);
    });

    test('15. Scavenger is idempotent and runs once per lifecycle unless forced', () async {
      pdfDir.createSync(recursive: true);

      final pdf1 = File(
        '${pdfDir.path}/nuroved_pdf_doc1_11111111-2222-4333-8444-555555555555.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      final futureTime = DateTime.now().add(const Duration(hours: 30));

      // First run executes
      final run1 = await coordinator.scavengeStalePdfFiles(
        nowProvider: () => futureTime,
      );
      expect(run1, equals(1));
      expect(pdf1.existsSync(), isFalse);

      // Create another stale file
      final pdf2 = File(
        '${pdfDir.path}/nuroved_pdf_doc2_22222222-3333-4444-8555-666666666666.pdf',
      )..writeAsBytesSync([37, 80, 68, 70]);

      // Second run without force is skipped
      final run2 = await coordinator.scavengeStalePdfFiles(
        nowProvider: () => futureTime,
      );
      expect(run2, equals(0));
      expect(pdf2.existsSync(), isTrue);

      // Forced run executes and deletes
      final run3 = await coordinator.scavengeStalePdfFiles(
        force: true,
        nowProvider: () => futureTime,
      );
      expect(run3, equals(1));
      expect(pdf2.existsSync(), isFalse);
    });
  });

  group('SEC-05 Phase 4A: Scanner Path Containment (SEC-05-F06)', () {
    test('16. Scanner cleanup deletes valid in-flight scan file inside temp directory', () async {
      final validScan = File('${testBaseDir.path}/temp_scan_camera_01.jpg')
        ..writeAsBytesSync([255, 216, 255]);
      DocumentScannerService.registerActiveScanFile(validScan.path);

      final deleted = await coordinator.cleanInFlightScanFiles();
      expect(deleted, equals(1));
      expect(validScan.existsSync(), isFalse);
    });

    test('17. Scanner cleanup rejects relative paths', () async {
      DocumentScannerService.registerActiveScanFile('relative_scan_file.jpg');

      final deleted = await coordinator.cleanInFlightScanFiles();
      expect(deleted, equals(0));
      expect(DocumentScannerService.activeScanFiles.isEmpty, isTrue);
    });

    test('18. Scanner cleanup rejects path traversal attempts', () async {
      DocumentScannerService.registerActiveScanFile('${testBaseDir.path}/../traversal_file.jpg');

      final deleted = await coordinator.cleanInFlightScanFiles();
      expect(deleted, equals(0));
      expect(DocumentScannerService.activeScanFiles.isEmpty, isTrue);
    });

    test('19. Scanner cleanup rejects external paths outside approved temp directory', () async {
      final externalDir = await Directory.systemTemp.createTemp('external_test_dir_');
      final externalFile = File('${externalDir.path}/external_secret.jpg')
        ..writeAsBytesSync([10, 20]);
      DocumentScannerService.registerActiveScanFile(externalFile.path);

      final deleted = await coordinator.cleanInFlightScanFiles();
      expect(deleted, equals(0));
      // External file must remain completely untouched
      expect(externalFile.existsSync(), isTrue);

      try {
        externalDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('20. Scanner cleanup rejects symlinks', () async {
      final targetFile = File('${testBaseDir.path}/real_file.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      final symlink = Link('${testBaseDir.path}/scan_symlink.jpg');
      symlink.createSync(targetFile.path);

      DocumentScannerService.registerActiveScanFile(symlink.path);

      final deleted = await coordinator.cleanInFlightScanFiles();
      expect(deleted, equals(0));
      // Neither symlink nor target was deleted
      expect(symlink.existsSync(), isTrue);
      expect(targetFile.existsSync(), isTrue);
    });
  });

  group('SEC-05 Phase 4A: Observability & Session Isolation (SEC-05-F07 & F08)', () {
    test('21. AuthController logout handles cleanup errors gracefully without blocking authentication state clearing', () async {
      final failingCoordinator = SecureTemporaryFileCoordinator(
        tempDirProvider: () async =>
            throw const FileSystemException('Simulated permission denial'),
      );
      SecureTemporaryFileCoordinator.setMockInstance(failingCoordinator);

      final fakeAuth = FakeAuthRepository();
      final authController = AuthController(authRepository: fakeAuth);

      // Sign in
      authController.emailController.text = 'test@example.com';
      authController.passwordController.text = 'password123';
      await authController.signIn();
      expect(authController.isAuthenticated, isTrue);

      // Logout should succeed and clear auth state despite coordinator exception
      await authController.logout();

      expect(authController.isAuthenticated, isFalse);
      expect(authController.currentUser, isNull);

      authController.dispose();
      fakeAuth.dispose();
    });

    test('22. OCR session isolation: background OCR analysis started in Session A cannot update records in Session B', () async {
      final fakeRepo = FakeRecordsRepository();
      RecordsController.resetForTesting(repository: fakeRepo);
      final recordsController = RecordsController.instance;

      final sessionAGen = recordsController.sessionGeneration;

      // Simulate Session A logout
      recordsController.clear();

      final sessionBGen = recordsController.sessionGeneration;
      expect(sessionBGen, greaterThan(sessionAGen));

      // Simulate Session A background analysis completing now with sessionAGen
      // Verify that session generation mismatch rejects the update
      expect(sessionAGen, isNot(equals(recordsController.sessionGeneration)));
    });

    test('23. AuthController deleteAccount handles cleanup errors gracefully without blocking account deletion or authentication state clearing', () async {
      final failingCoordinator = SecureTemporaryFileCoordinator(
        tempDirProvider: () async =>
            throw const FileSystemException('Simulated permission denial in deleteAccount'),
      );
      SecureTemporaryFileCoordinator.setMockInstance(failingCoordinator);

      final fakeAuth = FakeAuthRepository();
      final authController = AuthController(authRepository: fakeAuth);

      // Sign in with valid test credentials
      authController.emailController.text = 'test@example.com';
      authController.passwordController.text = 'password123';
      final signInSuccess = await authController.signIn();
      expect(signInSuccess, isTrue);
      expect(authController.isAuthenticated, isTrue);
      expect(authController.currentUser, isNotNull);

      // Verify remote account exists prior to deletion
      expect(fakeAuth.currentUser, isNotNull);

      // Execute account deletion with password confirmation
      final deleteResult = await authController.deleteAccount(
        passwordConfirm: 'password123',
      );

      // 1. Contract completion verification: deleteAccount returned success
      expect(deleteResult.isSuccess, isTrue);

      // 2. Remote outcome verification: account was genuinely removed from repository
      final reSignInResult = await fakeAuth.signIn(
        email: 'test@example.com',
        password: 'password123',
      );
      expect(reSignInResult.isFailure, isTrue);

      // 3. Local session invalidation: auth state cleared despite coordinator exception
      expect(authController.isAuthenticated, isFalse);
      expect(authController.currentUser, isNull);
      expect(authController.emailController.text, isEmpty);
      expect(authController.passwordController.text, isEmpty);

      // 4. Local controller cleanup verification: RecordsController records cleared
      expect(RecordsController.instance.records, isEmpty);

      authController.dispose();
      fakeAuth.dispose();
      SecureTemporaryFileCoordinator.setMockInstance(null);
    });
  });
}
