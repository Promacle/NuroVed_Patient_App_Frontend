import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/core/utils/result.dart';
import 'package:nuroved_patient/core/utils/validators.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';

class _TrackingRecordsRepository extends FakeRecordsRepository {
  int getFileBytesCallCount = 0;
  int getSignedUrlCallCount = 0;

  @override
  Future<Result<Uint8List>> getFileBytes(String storagePath) {
    getFileBytesCallCount++;
    return super.getFileBytes(storagePath);
  }

  @override
  Future<Result<String>> getSignedUrl(
    String recordId, {
    Duration expiresIn = const Duration(minutes: 15),
  }) {
    getSignedUrlCallCount++;
    return super.getSignedUrl(recordId, expiresIn: expiresIn);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final samplePdfBytes = Uint8List.fromList([
    0x25, 0x50, 0x44, 0x46, 0x2D, // %PDF-
    0x31, 0x2E, 0x34, 0x0A,
  ]);

  group('SEC08-F04: Storage Bucket Name Validation', () {
    test('accepts valid Supabase storage bucket names', () {
      expect(AppValidators.isValidStorageBucketName('medical-records'), isTrue);
      expect(AppValidators.isValidStorageBucketName('avatars'), isTrue);
      expect(AppValidators.isValidStorageBucketName('patient-docs-2026'), isTrue);
      expect(AppValidators.isValidStorageBucketName('clinical_vault'), isTrue);
      expect(AppValidators.validateStorageBucketName('medical-records'), isNull);
    });

    test('rejects empty, null, or whitespace bucket names', () {
      expect(AppValidators.isValidStorageBucketName(null), isFalse);
      expect(AppValidators.isValidStorageBucketName(''), isFalse);
      expect(AppValidators.isValidStorageBucketName('   '), isFalse);
      expect(AppValidators.isValidStorageBucketName(' medical-records '), isFalse);
      expect(AppValidators.validateStorageBucketName(null), contains('required'));
    });

    test('rejects out-of-bounds length bucket names', () {
      expect(AppValidators.isValidStorageBucketName('ab'), isFalse); // < 3 chars
      final longBucket = 'a' * 64;
      expect(AppValidators.isValidStorageBucketName(longBucket), isFalse); // > 63 chars
    });

    test('rejects bucket names with path traversal or separators', () {
      expect(AppValidators.isValidStorageBucketName('../medical-records'), isFalse);
      expect(AppValidators.isValidStorageBucketName('medical/records'), isFalse);
      expect(AppValidators.isValidStorageBucketName(r'medical\records'), isFalse);
      expect(AppValidators.isValidStorageBucketName('medical..records'), isFalse);
      expect(AppValidators.isValidStorageBucketName('-medical-records'), isFalse);
      expect(AppValidators.isValidStorageBucketName('medical-records-'), isFalse);
    });
  });

  group('SEC08-F04: Storage Object Path Validation', () {
    test('accepts legitimate nested object paths and multi-dot filenames', () {
      expect(
        AppValidators.isValidStoragePath(
          'owner-123/subject-456/rec-789/blood_test.pdf',
        ),
        isTrue,
      );
      expect(
        AppValidators.isValidStoragePath(
          'owner-123/subject-456/rec-789/patient.lab.results.v2.pdf',
        ),
        isTrue,
      );
      expect(
        AppValidators.isValidStoragePath('non_existent_path.jpg'),
        isTrue,
      );
      expect(
        AppValidators.isValidStoragePath('a/b/c/d/e/report.pdf'),
        isTrue,
      );
      expect(
        AppValidators.validateStoragePath(
          'owner-123/subject-456/rec-789/blood_test.pdf',
        ),
        isNull,
      );
    });

    test('rejects null, empty, and whitespace-only paths', () {
      expect(AppValidators.isValidStoragePath(null), isFalse);
      expect(AppValidators.isValidStoragePath(''), isFalse);
      expect(AppValidators.isValidStoragePath('   '), isFalse);
      expect(AppValidators.validateStoragePath(null), contains('required'));
    });

    test('rejects leading, trailing, and segment whitespace', () {
      expect(AppValidators.isValidStoragePath(' path/to/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('path/to/doc.pdf '), isFalse);
      expect(AppValidators.isValidStoragePath('path/ to /doc.pdf'), isFalse);
      expect(
        AppValidators.validateStoragePath(' path/to/doc.pdf'),
        contains('whitespace'),
      );
    });

    test('rejects leading slash, trailing slash, and consecutive slashes', () {
      expect(AppValidators.isValidStoragePath('/owner/subject/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/subject/doc.pdf/'), isFalse);
      expect(AppValidators.isValidStoragePath('owner//subject/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('///'), isFalse);
      expect(
        AppValidators.validateStoragePath('/doc.pdf'),
        contains('cannot start with a slash'),
      );
      expect(
        AppValidators.validateStoragePath('doc.pdf/'),
        contains('cannot end with a slash'),
      );
      expect(
        AppValidators.validateStoragePath('a//b.pdf'),
        contains('consecutive slashes'),
      );
    });

    test('rejects literal dot segments and dot-only segments', () {
      expect(AppValidators.isValidStoragePath('../doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/../doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/..'), isFalse);
      expect(AppValidators.isValidStoragePath('./doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/./doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/.../doc.pdf'), isFalse);
      expect(
        AppValidators.validateStoragePath('owner/../doc.pdf'),
        contains('path traversal'),
      );
    });

    test('rejects percent-encoded traversal and encoded separators', () {
      expect(AppValidators.isValidStoragePath('%2e%2e/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('%2E%2E/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/%2e%2e/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/.%2e/doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/%2e./doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner%2fdoc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner%2Fdoc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner%5cdoc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner%5Cdoc.pdf'), isFalse);
      expect(
        AppValidators.validateStoragePath('%2e%2e/doc.pdf'),
        contains('encoded'),
      );
    });

    test('rejects backslashes and URL control characters', () {
      expect(AppValidators.isValidStoragePath(r'owner\subject\doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/subject/doc.pdf?token=123'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/subject/doc.pdf#fragment'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/subject/doc.pdf&expires=60'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/subject/doc%20file.pdf'), isFalse);
      expect(
        AppValidators.validateStoragePath(r'owner\doc.pdf'),
        contains('path traversal'),
      );
      expect(
        AppValidators.validateStoragePath('owner/doc.pdf?x=1'),
        contains('URL control characters'),
      );
    });

    test('rejects ASCII control characters and null bytes', () {
      expect(AppValidators.isValidStoragePath('owner/\x00doc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/\x0adoc.pdf'), isFalse);
      expect(AppValidators.isValidStoragePath('owner/\x1Fdoc.pdf'), isFalse);
      expect(
        AppValidators.validateStoragePath('owner/\x00doc.pdf'),
        contains('control characters'),
      );
    });
  });

  group('SEC08-F04: AppPlatformFile.sanitizedName Hardening', () {
    test('neutralizes path separators and traversal', () {
      const file1 = AppPlatformFile(name: '../../sub/evil.pdf', size: 100);
      expect(file1.sanitizedName, equals('evil.pdf'));

      const file2 = AppPlatformFile(name: r'path\to\report.pdf', size: 100);
      expect(file2.sanitizedName, equals('report.pdf'));
    });

    test('neutralizes URL control characters and percent encoding', () {
      const file = AppPlatformFile(
        name: 'report?token=abc#section&auth=1%20test.pdf',
        size: 100,
      );
      expect(file.sanitizedName, isNot(contains('?')));
      expect(file.sanitizedName, isNot(contains('#')));
      expect(file.sanitizedName, isNot(contains('&')));
      expect(file.sanitizedName, isNot(contains('%')));
      expect(file.sanitizedName, equals('report_token=abc_section_auth=1_20test.pdf'));
    });

    test('replaces consecutive dots and collapses empty names to document', () {
      const emptyFile = AppPlatformFile(name: '', size: 0);
      expect(emptyFile.sanitizedName, equals('document'));

      const dotsFile1 = AppPlatformFile(name: '..', size: 0);
      expect(dotsFile1.sanitizedName, equals('document'));

      const dotsFile2 = AppPlatformFile(name: '....', size: 0);
      expect(dotsFile2.sanitizedName, equals('document'));

      const multiDot = AppPlatformFile(name: 'lab.panel.v2.pdf', size: 100);
      expect(multiDot.sanitizedName, equals('lab.panel.v2.pdf'));
    });
  });

  group('SEC08-F04: FakeRecordsRepository Storage Path Security', () {
    late FakeRecordsRepository repo;

    setUp(() {
      repo = FakeRecordsRepository();
    });

    test('uploadFile fails-closed on path traversal or URL control characters in IDs', () async {
      final file = AppPlatformFile(
        name: 'clean.pdf',
        size: samplePdfBytes.length,
        bytes: samplePdfBytes,
      );

      // Traversal in ownerId
      final r1 = await repo.uploadFile(
        ownerId: '../escape_owner',
        subjectId: 'subject-1',
        recordId: 'rec-1',
        file: file,
      );
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<ValidationFailure>());
      expect(r1.failureOrNull?.message, contains('path traversal detected'));

      // Encoded traversal in subjectId
      final r2 = await repo.uploadFile(
        ownerId: 'owner-1',
        subjectId: 'sub%2e%2e',
        recordId: 'rec-1',
        file: file,
      );
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<ValidationFailure>());

      // URL delimiter in recordId
      final r3 = await repo.uploadFile(
        ownerId: 'owner-1',
        subjectId: 'subject-1',
        recordId: 'rec-1?inject=val',
        file: file,
      );
      expect(r3.isFailure, isTrue);
      expect(r3.failureOrNull, isA<ValidationFailure>());
    });

    test('uploadFile uploads legitimate file and stores valid storagePath', () async {
      final file = AppPlatformFile(
        name: 'blood_test.pdf',
        size: samplePdfBytes.length,
        bytes: samplePdfBytes,
      );

      final result = await repo.uploadFile(
        ownerId: 'user-uuid-1',
        subjectId: 'subject-uuid-2',
        recordId: 'record-uuid-3',
        file: file,
      );

      expect(result.isSuccess, isTrue);
      final path = result.dataOrNull!;
      expect(path, equals('user-uuid-1/subject-uuid-2/record-uuid-3/blood_test.pdf'));
      expect(AppValidators.isValidStoragePath(path), isTrue);
    });

    test('deleteStorageFile fails-closed on invalid storage paths', () async {
      final r1 = await repo.deleteStorageFile('../escape/path');
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<ValidationFailure>());

      final r2 = await repo.deleteStorageFile('/leading/slash.pdf');
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<ValidationFailure>());
    });

    test('getFileBytes fails-closed on invalid storage paths', () async {
      final r1 = await repo.getFileBytes('../traversal/file.pdf');
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<ValidationFailure>());

      final r2 = await repo.getFileBytes('path//duplicate.pdf');
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<ValidationFailure>());

      final r3 = await repo.getFileBytes('path/file.pdf?token=bad');
      expect(r3.isFailure, isTrue);
      expect(r3.failureOrNull, isA<ValidationFailure>());
    });

    test('getSignedUrl fails-closed on traversal-laden recordId', () async {
      final r1 = await repo.getSignedUrl('../../escape');
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<ValidationFailure>());

      final r2 = await repo.getSignedUrl('rec-1%2e%2e');
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<ValidationFailure>());

      final r3 = await repo.getSignedUrl('rec-1?inject=true');
      expect(r3.isFailure, isTrue);
      expect(r3.failureOrNull, isA<ValidationFailure>());
    });

    test('getSignedUrl generates correctly encoded signed URL for valid records', () async {
      final file = AppPlatformFile(
        name: 'my_lab_report.pdf',
        size: samplePdfBytes.length,
        bytes: samplePdfBytes,
      );
      final uploadRes = await repo.uploadFile(
        ownerId: 'owner-1',
        subjectId: 'subject-1',
        recordId: 'rec-100',
        file: file,
      );
      expect(uploadRes.isSuccess, isTrue);

      final record = MedicalRecord(
        id: 'rec-100',
        userId: 'owner-1',
        subjectId: 'subject-1',
        profileName: 'Self',
        title: 'Lab Report',
        recordType: 'Lab',
        date: '2026-01-10',
        storagePath: uploadRes.dataOrNull,
      );
      await repo.addRecord(record);

      final signedUrlRes = await repo.getSignedUrl('rec-100');
      expect(signedUrlRes.isSuccess, isTrue);
      final signedUrl = signedUrlRes.dataOrNull!;

      expect(signedUrl, startsWith('https://fake.supabase.co/storage/v1/object/sign/medical-records/'));
      expect(signedUrl, contains('owner-1/subject-1/rec-100/my_lab_report.pdf'));
      expect(signedUrl, contains('token=fake_signed_'));
      expect(signedUrl, contains('expires=900'));
    });
  });

  group('SEC08-F04: RecordsController Defense-in-Depth', () {
    late _TrackingRecordsRepository trackingRepo;
    late RecordsController controller;

    setUp(() {
      ProfileController.resetForTesting(repository: FakeProfileRepository());
      trackingRepo = _TrackingRecordsRepository();
      RecordsController.resetForTesting(repository: trackingRepo);
      controller = RecordsController.instance;
    });

    test('getSignedUrl rejects invalid identifier without contacting repository', () async {
      // Empty
      final r1 = await controller.getSignedUrl('');
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getSignedUrlCallCount, equals(0));

      // Path traversal
      final r2 = await controller.getSignedUrl('../../rec-1');
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<ValidationFailure>());
      expect(r2.failureOrNull?.message, contains('path traversal detected'));
      expect(trackingRepo.getSignedUrlCallCount, equals(0));

      // Encoded traversal
      final r3 = await controller.getSignedUrl('rec%2e%2e');
      expect(r3.isFailure, isTrue);
      expect(r3.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getSignedUrlCallCount, equals(0));

      // URL delimiters
      final r4 = await controller.getSignedUrl('rec-1?param=1');
      expect(r4.isFailure, isTrue);
      expect(r4.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getSignedUrlCallCount, equals(0));
    });

    test('getFileBytes rejects invalid storagePath without contacting repository', () async {
      // Leading slash
      final r1 = await controller.getFileBytes('/storage/file.pdf');
      expect(r1.isFailure, isTrue);
      expect(r1.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getFileBytesCallCount, equals(0));

      // Path traversal
      final r2 = await controller.getFileBytes('../etc/passwd');
      expect(r2.isFailure, isTrue);
      expect(r2.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getFileBytesCallCount, equals(0));

      // Consecutive slashes
      final r3 = await controller.getFileBytes('owner//sub/doc.pdf');
      expect(r3.isFailure, isTrue);
      expect(r3.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getFileBytesCallCount, equals(0));

      // Backslash
      final r4 = await controller.getFileBytes(r'owner\sub\doc.pdf');
      expect(r4.isFailure, isTrue);
      expect(r4.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getFileBytesCallCount, equals(0));

      // URL delimiters
      final r5 = await controller.getFileBytes('owner/sub/doc.pdf?dl=1');
      expect(r5.isFailure, isTrue);
      expect(r5.failureOrNull, isA<ValidationFailure>());
      expect(trackingRepo.getFileBytesCallCount, equals(0));
    });
  });
}
