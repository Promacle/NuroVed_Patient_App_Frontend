import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_engine.dart';
import 'package:nuroved_patient/core/services/intelligence/ocr_temporary_file_scavenger.dart';

void main() {
  late Directory testBaseDir;

  setUp(() async {
    testBaseDir = await Directory.systemTemp.createTemp('nuroved_ocr_scavenger_test_');
    OcrTemporaryFileScavenger.resetForTesting();
  });

  tearDown(() async {
    OcrTemporaryFileScavenger.resetForTesting();
    if (testBaseDir.existsSync()) {
      try {
        testBaseDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('SEC-05 Phase 3: OCR Temporary File Security & Scavenger Tests', () {
    test('1. OCR files are created in the dedicated app-private directory', () async {
      String? capturedPath;
      final engine = MlKitOcrEngine(
        tempDirProvider: () async => testBaseDir,
        isTestMode: true,
        recognizerProcessOverride: (file) async {
          capturedPath = file.path;
          expect(file.existsSync(), isTrue);
          expect(
            file.parent.path,
            equals('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}'),
          );
          expect(file.parent.existsSync(), isTrue);

          final filename = file.uri.pathSegments.last;
          final pattern = RegExp(
            r'^nuroved_ocr_(\d+)_([0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12})\.jpg$',
          );
          expect(pattern.hasMatch(filename), isTrue);

          return 'Extracted Text';
        },
      );

      final dummyBytes = Uint8List.fromList([10, 20, 30, 40]);
      final result = await engine.recognizeTextFromBytes(dummyBytes);

      expect(result, equals('Extracted Text'));
      expect(capturedPath, isNotNull);
    });

    test('2. Unique filenames are generated for concurrent OCR operations', () async {
      // Direct CSPRNG entropy & uniqueness check
      final filenames = <String>{};
      for (int i = 0; i < 200; i++) {
        final name = OcrTemporaryFileScavenger.generateSecureOcrFilename();
        expect(filenames.contains(name), isFalse, reason: 'Duplicate filename generated');
        filenames.add(name);
      }
      expect(filenames.length, equals(200));

      // Concurrent engine executions
      final capturedPaths = <String>[];
      final engine = MlKitOcrEngine(
        tempDirProvider: () async => testBaseDir,
        isTestMode: true,
        recognizerProcessOverride: (file) async {
          capturedPaths.add(file.path);
          await Future.delayed(const Duration(milliseconds: 10));
          return 'Result';
        },
      );

      final tasks = List.generate(
        10,
        (i) => engine.recognizeTextFromBytes(Uint8List.fromList([i, i + 1])),
      );
      await Future.wait(tasks);

      expect(capturedPaths.length, equals(10));
      expect(capturedPaths.toSet().length, equals(10));
    });

    test('3. Normal OCR completion removes its temporary file', () async {
      String? capturedPath;
      final engine = MlKitOcrEngine(
        tempDirProvider: () async => testBaseDir,
        isTestMode: true,
        recognizerProcessOverride: (file) async {
          capturedPath = file.path;
          expect(File(file.path).existsSync(), isTrue);
          expect(OcrTemporaryFileScavenger.isCurrentSessionFile(file.path), isTrue);
          return 'Complete Text';
        },
      );

      final result = await engine.recognizeTextFromBytes(Uint8List.fromList([1, 2, 3]));
      expect(result, equals('Complete Text'));

      expect(capturedPath, isNotNull);
      final tempFile = File(capturedPath!);
      expect(tempFile.existsSync(), isFalse, reason: 'Temporary file must be deleted upon completion');
      expect(
        OcrTemporaryFileScavenger.isCurrentSessionFile(capturedPath!),
        isFalse,
        reason: 'Temporary file must be unregistered from active session',
      );
    });

    test('4. OCR failure removes partially created temporary files', () async {
      String? capturedPath;
      final engine = MlKitOcrEngine(
        tempDirProvider: () async => testBaseDir,
        isTestMode: true,
        recognizerProcessOverride: (file) async {
          capturedPath = file.path;
          expect(File(file.path).existsSync(), isTrue);
          expect(OcrTemporaryFileScavenger.isCurrentSessionFile(file.path), isTrue);
          throw Exception('Simulated OCR processing explosion');
        },
      );

      final result = await engine.recognizeTextFromBytes(Uint8List.fromList([4, 5, 6]));
      // Safely returns empty string on failure without crashing
      expect(result, equals(''));

      expect(capturedPath, isNotNull);
      final tempFile = File(capturedPath!);
      expect(
        tempFile.existsSync(),
        isFalse,
        reason: 'Temporary file must be deleted even if OCR processing fails',
      );
      expect(
        OcrTemporaryFileScavenger.isCurrentSessionFile(capturedPath!),
        isFalse,
        reason: 'Active session tracking must be cleaned up on failure',
      );
    });

    test('5. Startup scavenger deletes files older than 24 hours', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final staleTime = now.subtract(const Duration(hours: 25));

      final staleFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: staleTime);
      final staleFile = File('${ocrDir.path}/$staleFilename');
      staleFile.writeAsBytesSync([1, 2, 3], flush: true);
      staleFile.setLastModifiedSync(staleTime);

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(1));
      expect(staleFile.existsSync(), isFalse, reason: 'Stale file > 24h must be deleted');
    });

    test('6. Startup scavenger preserves files younger than 24 hours', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final recentTime = now.subtract(const Duration(hours: 4));

      final recentFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: recentTime);
      final recentFile = File('${ocrDir.path}/$recentFilename');
      recentFile.writeAsBytesSync([1, 2, 3], flush: true);
      recentFile.setLastModifiedSync(recentTime);

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(0));
      expect(recentFile.existsSync(), isTrue, reason: 'Recent file < 24h must be preserved');
    });

    test('7. Startup scavenger ignores unrelated files', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final ancientTime = now.subtract(const Duration(hours: 72));

      final unrelatedFiles = [
        File('${ocrDir.path}/prescription.pdf'),
        File('${ocrDir.path}/medical_report.jpg'),
        File('${ocrDir.path}/nuroved_ocr_temp.jpg'),
        File('${ocrDir.path}/notes.txt'),
      ];

      for (final f in unrelatedFiles) {
        f.writeAsStringSync('critical data');
        f.setLastModifiedSync(ancientTime);
      }

      final subDir = Directory('${ocrDir.path}/subfolder');
      subDir.createSync();

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(0));

      for (final f in unrelatedFiles) {
        expect(f.existsSync(), isTrue, reason: 'Unrelated file must not be deleted');
      }
      expect(subDir.existsSync(), isTrue);
    });

    test('8. Startup scavenger handles missing directories and deletion failures safely', () async {
      // Scenario A: Directory does not exist
      final missingScavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => Directory('${testBaseDir.path}/non_existent_subdir'),
      );
      final deletedMissing = await missingScavenger.scavengeStaleFiles();
      expect(deletedMissing, equals(0));

      // Scenario B: Provider throws an exception
      final failingScavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => throw Exception('Disk inaccessible'),
      );
      final deletedFailed = await failingScavenger.scavengeStaleFiles(force: true);
      expect(deletedFailed, equals(0));

      // Scenario C: File deletion failure (permission denied on entity.deleteSync)
      if (Platform.isMacOS || Platform.isLinux) {
        final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
        ocrDir.createSync(recursive: true);

        final now = DateTime(2026, 11, 7, 12, 0);
        final staleTime = now.subtract(const Duration(hours: 30));
        final staleFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: staleTime);
        final staleFile = File('${ocrDir.path}/$staleFilename');
        staleFile.writeAsStringSync('stale data to fail deletion');
        staleFile.setLastModifiedSync(staleTime);

        // Remove write permission from directory so entity.deleteSync() throws Permission Denied
        Process.runSync('chmod', ['555', ocrDir.path]);
        try {
          final scavenger = OcrTemporaryFileScavenger(
            tempDirProvider: () async => testBaseDir,
            nowProvider: () => now,
            maxAge: const Duration(hours: 24),
          );

          // Scavenger catches FileSystemException on entity.deleteSync, logs warning, and returns 0 without crashing
          final deleted = await scavenger.scavengeStaleFiles(force: true);
          expect(deleted, equals(0));
          expect(staleFile.existsSync(), isTrue, reason: 'File should remain when delete fails');
        } finally {
          // Restore write permissions so tearDown can delete testBaseDir
          Process.runSync('chmod', ['755', ocrDir.path]);
        }
      }
    });

    test('9. Startup scavenger cannot delete files outside its dedicated directory', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final ancientTime = now.subtract(const Duration(hours: 48));

      // File located in parent directory with matching OCR filename pattern
      final outsideFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: ancientTime);
      final outsideFile = File('${testBaseDir.path}/$outsideFilename');
      outsideFile.writeAsStringSync('outside secret');
      outsideFile.setLastModifiedSync(ancientTime);

      // Symlink inside ocrDir pointing outside
      final symlink = Link('${ocrDir.path}/$outsideFilename');
      bool symlinkCreated = false;
      try {
        symlink.createSync(outsideFile.path);
        symlinkCreated = symlink.existsSync();
      } catch (_) {
        // Platform restricted symlinks
      }

      if (symlinkCreated) {
        expect(symlink.existsSync(), isTrue, reason: 'Symlink must exist prior to scavenger run');
      } else {
        // ignore: avoid_print
        print('[INFO] Symlink creation restricted in environment; skipping symlink traversal assert');
      }

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(0));
      expect(outsideFile.existsSync(), isTrue, reason: 'External file must never be deleted');
      if (symlinkCreated) {
        expect(symlink.existsSync(), isTrue, reason: 'Symlink entity itself must not be deleted');
      }
    });

    test('10. Startup scavenger does not remove files created during the current session', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final ancientTime = now.subtract(const Duration(hours: 50));

      final activeFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: ancientTime);
      final activeFile = File('${ocrDir.path}/$activeFilename');
      activeFile.writeAsStringSync('actively in use');
      activeFile.setLastModifiedSync(ancientTime);

      // Register file as active session file
      OcrTemporaryFileScavenger.registerActiveSessionFile(activeFile.path);
      expect(OcrTemporaryFileScavenger.isCurrentSessionFile(activeFile.path), isTrue);

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(0));
      expect(activeFile.existsSync(), isTrue, reason: 'Active session file must NOT be deleted even if stale');

      // After unregistering, scavenging should clean it up
      OcrTemporaryFileScavenger.unregisterActiveSessionFile(activeFile.path);
      expect(OcrTemporaryFileScavenger.isCurrentSessionFile(activeFile.path), isFalse);

      final deletedAfterSession = await scavenger.scavengeStaleFiles(force: true);
      expect(deletedAfterSession, equals(1));
      expect(activeFile.existsSync(), isFalse);
    });

    test('11. Startup scavenger strictly rejects malformed OCR filenames', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final ancientTime = now.subtract(const Duration(hours: 72));

      final malformedFiles = [
        // Missing UUID
        File('${ocrDir.path}/nuroved_ocr_1700000000000.jpg'),
        // Invalid non-numeric timestamp
        File('${ocrDir.path}/nuroved_ocr_notanumber_8b1d929c-85a0-4a87-9eb5-829288289889.jpg'),
        // Invalid UUID version (version 1 instead of 4)
        File('${ocrDir.path}/nuroved_ocr_1700000000000_8b1d929c-85a0-1a87-9eb5-829288289889.jpg'),
        // Invalid UUID variant (variant 0 instead of 8, 9, a, or b)
        File('${ocrDir.path}/nuroved_ocr_1700000000000_8b1d929c-85a0-4a87-0eb5-829288289889.jpg'),
        // Incorrect extension (.png)
        File('${ocrDir.path}/nuroved_ocr_1700000000000_8b1d929c-85a0-4a87-9eb5-829288289889.png'),
        // Incorrect extension (.pdf)
        File('${ocrDir.path}/nuroved_ocr_1700000000000_8b1d929c-85a0-4a87-9eb5-829288289889.pdf'),
        // Incorrect extension (.jpeg)
        File('${ocrDir.path}/nuroved_ocr_1700000000000_8b1d929c-85a0-4a87-9eb5-829288289889.jpeg'),
      ];

      for (final f in malformedFiles) {
        f.writeAsStringSync('malformed filename test data');
        f.setLastModifiedSync(ancientTime);
      }

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(0));

      for (final f in malformedFiles) {
        expect(f.existsSync(), isTrue, reason: 'Malformed filename ${f.path} must not be deleted');
      }
    });

    test('12. Startup scavenger deletes files with future filename timestamps if actual modification time is stale', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final futureTime = now.add(const Duration(days: 30));
      final staleModificationTime = now.subtract(const Duration(hours: 30));

      // Filename has future timestamp
      final futureFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: futureTime);
      final futureFile = File('${ocrDir.path}/$futureFilename');
      futureFile.writeAsStringSync('future timestamp payload');
      futureFile.setLastModifiedSync(staleModificationTime);

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      // Scavenger should fall back to stat.modified because filenameTime is not before stat.modified.
      // Since stat.modified is 30 hours old, the stale file must be deleted.
      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(1));
      expect(futureFile.existsSync(), isFalse, reason: 'Stale file with future filename timestamp must be deleted via modification fallback');
    });

    test('13. Path containment strictly rejects sibling directories sharing identical prefix', () async {
      final ocrDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}');
      ocrDir.createSync(recursive: true);

      // Create a sibling directory that shares the exact same prefix plus suffix:
      // e.g. "nuroved_ocr_temp_sibling"
      final siblingDir = Directory('${testBaseDir.path}/${OcrTemporaryFileScavenger.ocrTempDirName}_sibling');
      siblingDir.createSync(recursive: true);

      final now = DateTime(2026, 11, 7, 12, 0);
      final ancientTime = now.subtract(const Duration(hours: 48));

      final staleFilename = OcrTemporaryFileScavenger.generateSecureOcrFilename(timestamp: ancientTime);
      final siblingFile = File('${siblingDir.path}/$staleFilename');
      siblingFile.writeAsStringSync('sibling secret');
      siblingFile.setLastModifiedSync(ancientTime);

      final scavenger = OcrTemporaryFileScavenger(
        tempDirProvider: () async => testBaseDir,
        nowProvider: () => now,
        maxAge: const Duration(hours: 24),
      );

      final deleted = await scavenger.scavengeStaleFiles();
      expect(deleted, equals(0));
      expect(siblingFile.existsSync(), isTrue, reason: 'Sibling directory file must never be deleted');
    });
  });
}
