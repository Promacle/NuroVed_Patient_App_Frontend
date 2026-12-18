import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/medical_record.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/utils/result.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:nuroved_patient/features/records/screens/secure_document_viewer_screen.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

/// Custom fake repository that allows controlling the exact signed URL returned.
class _CustomSignedUrlRecordsRepository extends FakeRecordsRepository {
  final String? signedUrlToReturn;

  _CustomSignedUrlRecordsRepository({
    this.signedUrlToReturn,
  });

  @override
  Future<Result<Uint8List>> getFileBytes(String storagePath) async {
    // Fail getFileBytes by default to trigger the signed URL fallback path
    return Result.failure(ServerFailure(message: 'Failed to retrieve document from storage.'));
  }

  @override
  Future<Result<String>> getSignedUrl(
    String recordId, {
    Duration expiresIn = const Duration(minutes: 15),
  }) async {
    if (signedUrlToReturn != null) {
      return Result.success(signedUrlToReturn!);
    }
    return super.getSignedUrl(recordId, expiresIn: expiresIn);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const trustedSupabaseUrl = 'https://testproject.supabase.co';

  setUp(() {
    AppConfig.setTestOverrides(
      supabaseUrl: trustedSupabaseUrl,
      supabaseAnonKey: 'sb_test_anon_key_for_signed_url_validation_9999',
      appEnv: 'production',
      isReleaseMode: false,
      enableDevMocks: false,
    );
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC08-F03: SecureDocumentViewerScreen.validateSignedUrl Unit Tests', () {
    test('1. Valid configured Supabase HTTPS storage URL passes validation', () {
      const validUrl =
          'https://testproject.supabase.co/storage/v1/object/sign/medical-records/scan.pdf?token=valid_jwt_token_123&expires=3600';

      final result = SecureDocumentViewerScreen.validateSignedUrl(validUrl);

      expect(result.isValid, isTrue);
      expect(result.isFake, isFalse);
      expect(result.uri, isNotNull);
      expect(result.uri!.scheme, 'https');
      expect(result.uri!.host, 'testproject.supabase.co');
      expect(result.uri!.path, '/storage/v1/object/sign/medical-records/scan.pdf');
      expect(result.uri!.queryParameters['token'], 'valid_jwt_token_123');
      expect(result.uri!.queryParameters['expires'], '3600');
    });

    test('2. Query parameters and tokens are preserved exactly without alteration', () {
      const complexQueryUrl =
          'https://testproject.supabase.co/storage/v1/object/sign/records/patient/doc.pdf?token=ey.jwt.sig-123_456&expires=900&download=true&disposition=inline';

      final result = SecureDocumentViewerScreen.validateSignedUrl(complexQueryUrl);

      expect(result.isValid, isTrue);
      expect(result.uri!.queryParameters, {
        'token': 'ey.jwt.sig-123_456',
        'expires': '900',
        'download': 'true',
        'disposition': 'inline',
      });
    });

    test('3. Insecure HTTP scheme is rejected fail-closed', () {
      const httpUrl =
          'http://testproject.supabase.co/storage/v1/object/sign/medical-records/scan.pdf?token=abc';

      final result = SecureDocumentViewerScreen.validateSignedUrl(httpUrl);

      expect(result.isValid, isFalse);
      expect(result.failureReason, contains('Insecure scheme "http"'));
      expect(result.uri, isNull);
    });

    test('4. Arbitrary external domain is rejected fail-closed', () {
      const externalUrls = [
        'https://attacker.com/storage/v1/object/sign/medical-records/scan.pdf?token=123',
        'https://malicious-storage.net/storage/v1/object/sign/doc.pdf',
        'https://google.com/storage/v1/object/sign/doc.pdf',
      ];

      for (final url in externalUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse, reason: 'Failed to reject $url');
        expect(result.failureReason, contains('Untrusted host'));
      }
    });

    test('5. Lookalike domains (subdomain, prefix, and userinfo spoofing) are rejected', () {
      const lookalikeUrls = [
        // Suffix / subdomain spoof
        'https://testproject.supabase.co.evil.com/storage/v1/object/sign/doc.pdf?token=123',
        // Prefix lookalike
        'https://evil-testproject.supabase.co/storage/v1/object/sign/doc.pdf?token=123',
        // Userinfo authority spoof
        'https://testproject.supabase.co@attacker.com/storage/v1/object/sign/doc.pdf?token=123',
        // Generic supabase.co subdomain that is NOT the configured project
        'https://otherproject.supabase.co/storage/v1/object/sign/doc.pdf?token=123',
      ];

      for (final url in lookalikeUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse, reason: 'Lookalike $url must be rejected');
        expect(result.uri, isNull);
      }
    });

    test('6. Missing host or empty authority is rejected', () {
      const missingHostUrls = [
        'https:///storage/v1/object/sign/doc.pdf?token=123',
        'https://:443/storage/v1/object/sign/doc.pdf',
      ];

      for (final url in missingHostUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse);
        expect(result.failureReason, contains('missing host'));
      }
    });

    test('7. Malformed or invalid URI strings are rejected safely without exception', () {
      const invalidStrings = [
        '',
        '   ',
        'not a uri at all',
        'http://',
        'https://',
        '://invalid.com/path',
      ];

      for (final invalid in invalidStrings) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(invalid);
        expect(result.isValid, isFalse);
      }
    });

    test('8. URLs containing embedded user credentials are rejected', () {
      const credentialUrls = [
        'https://admin:secret123@testproject.supabase.co/storage/v1/object/sign/doc.pdf?token=123',
        'https://user@testproject.supabase.co/storage/v1/object/sign/doc.pdf?token=123',
      ];

      for (final url in credentialUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse);
        expect(result.failureReason, contains('embedded user credentials'));
      }
    });

    test('9. Unexpected ports are rejected fail-closed', () {
      const unexpectedPortUrls = [
        'https://testproject.supabase.co:8080/storage/v1/object/sign/doc.pdf?token=123',
        'https://testproject.supabase.co:8443/storage/v1/object/sign/doc.pdf?token=123',
        'https://testproject.supabase.co:80/storage/v1/object/sign/doc.pdf?token=123',
        'https://testproject.supabase.co:22/storage/v1/object/sign/doc.pdf?token=123',
      ];

      for (final url in unexpectedPortUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse);
        expect(result.failureReason, contains('Unexpected port'));
      }
    });

    test('10. URLs with fragments are rejected fail-closed', () {
      const fragmentUrl =
          'https://testproject.supabase.co/storage/v1/object/sign/doc.pdf?token=123#malicious_fragment';

      final result = SecureDocumentViewerScreen.validateSignedUrl(fragmentUrl);

      expect(result.isValid, isFalse);
      expect(result.failureReason, contains('disallowed fragment'));
    });

    test('11. Non-storage object paths are rejected', () {
      const nonStorageUrls = [
        'https://testproject.supabase.co/auth/v1/admin/users?token=123',
        'https://testproject.supabase.co/rest/v1/profiles?token=123',
        'https://testproject.supabase.co/v1/api/data',
      ];

      for (final url in nonStorageUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse);
        expect(result.failureReason, contains('storage objects'));
      }
    });

    test('12. Custom enterprise/hospital domain configured in AppConfig is supported', () {
      const customHospitalUrl = 'https://records.citygeneralhospital.org';
      AppConfig.setTestOverrides(
        supabaseUrl: customHospitalUrl,
        supabaseAnonKey: 'custom_key',
        appEnv: 'production',
      );

      const hospitalSignedUrl =
          'https://records.citygeneralhospital.org/storage/v1/object/sign/records/lab.pdf?token=hospital_jwt_789';

      final result = SecureDocumentViewerScreen.validateSignedUrl(hospitalSignedUrl);

      expect(result.isValid, isTrue);
      expect(result.isFake, isFalse);
      expect(result.uri!.host, 'records.citygeneralhospital.org');
    });

    test('13. Explicit fake / mock URL behavior in production vs dev/test mode', () {
      const fakeUrl =
          'https://fake.supabase.co/storage/v1/object/sign/medical-records/test.pdf?token=fake_signed_123';

      // In production mode, fake URLs are rejected
      AppConfig.setTestOverrides(
        supabaseUrl: trustedSupabaseUrl,
        appEnv: 'production',
        isReleaseMode: true,
        enableDevMocks: false,
      );
      final prodResult = SecureDocumentViewerScreen.validateSignedUrl(
        fakeUrl,
        isTestMode: false,
      );
      expect(prodResult.isValid, isFalse);
      expect(prodResult.failureReason, contains('Mock or fake URLs are not allowed in production'));

      // In test mode (isTestMode: true), fake URL is recognized as fake
      final testResult = SecureDocumentViewerScreen.validateSignedUrl(
        fakeUrl,
        isTestMode: true,
      );
      expect(testResult.isValid, isTrue);
      expect(testResult.isFake, isTrue);
    });

    test('14. Literal ".." path traversal segments are rejected fail-closed', () {
      const traversalUrls = [
        'https://testproject.supabase.co/storage/v1/object/../../rest/v1/profiles?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/../sign/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/medical-records/../secret.pdf',
        'https://testproject.supabase.co/storage/v1/object/..',
        'https://testproject.supabase.co/storage/v1/object/sign/..',
      ];

      for (final url in traversalUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse, reason: 'Traversal URL $url must be rejected');
        expect(result.failureReason, isNotNull);
      }
    });

    test('15. Literal "." single-dot path segments are rejected fail-closed', () {
      const singleDotUrls = [
        'https://testproject.supabase.co/storage/v1/object/./sign/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/./report.pdf',
        'https://testproject.supabase.co/storage/v1/object/.',
        'https://testproject.supabase.co/storage/v1/object/sign/.',
      ];

      for (final url in singleDotUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse, reason: 'Single-dot segment $url must be rejected');
        expect(result.failureReason, contains('dot segments'));
      }
    });

    test('16. Percent-encoded dot-segment variations (%2e%2e, %2E%2E, mixed-case, .%2e, %2e.) are rejected', () {
      const encodedDotUrls = [
        'https://testproject.supabase.co/storage/v1/object/%2e%2e/rest/v1/profiles?token=123',
        'https://testproject.supabase.co/storage/v1/object/%2E%2E/rest/v1/profiles?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/%2e%2e/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/%2e/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/%2E/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/.%2e/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/.%2E/doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/%2e./doc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign/%2E./doc.pdf?token=123',
      ];

      for (final url in encodedDotUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse, reason: 'Encoded dot segment $url must be rejected');
        expect(result.failureReason, contains('percent-encoded dot segments'));
      }
    });

    test('17. Encoded separators (%2f, %2F) and backslash manipulation (%5c, %5C, literal backslash) are rejected', () {
      const separatorUrls = [
        'https://testproject.supabase.co/storage/v1/object/sign%2fdoc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign%2Fdoc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign%5cdoc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign%5Cdoc.pdf?token=123',
        'https://testproject.supabase.co/storage/v1/object/sign\\doc.pdf?token=123',
      ];

      for (final url in separatorUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isFalse, reason: 'Separator/backslash manipulation $url must be rejected');
        expect(result.failureReason, isNotNull);
      }
    });

    test('18. Legitimate nested storage object paths and complex filenames with dots pass validation', () {
      const validNestedUrls = [
        'https://testproject.supabase.co/storage/v1/object/sign/medical-records/patient1/subfolder/report.pdf?token=abc',
        'https://testproject.supabase.co/storage/v1/object/authenticated/records/2026/05/scan.png?token=xyz',
        'https://testproject.supabase.co/storage/v1/object/public/records/lab.results.v2.pdf',
        'https://testproject.supabase.co/storage/v1/object/sign/records/archive..pdf?token=123',
      ];

      for (final url in validNestedUrls) {
        final result = SecureDocumentViewerScreen.validateSignedUrl(url);
        expect(result.isValid, isTrue, reason: 'Valid nested URL $url should pass validation');
        expect(result.uri, isNotNull);
      }
    });

    test('19. Signed URL query tokens containing periods and encoded characters are preserved without corruption', () {
      const complexTokenUrl =
          'https://testproject.supabase.co/storage/v1/object/sign/records/report.pdf?token=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.doNotTouchDots%2Fslash&expires=1800';

      final result = SecureDocumentViewerScreen.validateSignedUrl(complexTokenUrl);

      expect(result.isValid, isTrue);
      expect(result.uri!.queryParameters['token'],
          'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.doNotTouchDots/slash');
      expect(result.uri!.queryParameters['expires'], '1800');
    });
  });

  group('SEC08-F03: SecureDocumentViewerScreen Widget & HTTP Request Tests', () {
    const validPdfHeader = '%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< >>\n%%EOF';
    final pdfBytes = Uint8List.fromList(validPdfHeader.codeUnits);

    final testRecord = MedicalRecord(
      id: 'rec-test-security-101',
      userId: 'patient-uuid-1',
      title: 'Lab Report',
      recordType: 'Lab',
      profileName: 'Self',
      date: '2026-05-18',
      fileName: 'report.pdf',
      mimeType: 'application/pdf',
      storagePath: 'patient/records/report.pdf',
    );

    Widget buildScreen({
      required MedicalRecord record,
      http.Client? httpClient,
      bool? isTestMode,
    }) {
      return MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en', '')],
        home: SecureDocumentViewerScreen(
          record: record,
          httpClient: httpClient,
          isTestMode: isTestMode,
        ),
      );
    }

    setUp(() {
      const userProfile = UserProfile(
        id: 'patient-uuid-1',
        name: 'Test Patient',
        email: 'patient@example.com',
        phone: '+919876543210',
        dateOfBirth: '1990-01-01',
        gender: 'Male',
        height: '175',
        weight: '70',
        bloodGroup: 'O+',
        allergies: [],
        chronicConditions: [],
      );
      ProfileController.resetForTesting(
        initialProfile: userProfile,
        repository: FakeProfileRepository(
          initialProfile: userProfile,
        ),
      );
    });

    testWidgets('Valid signed URL dispatches HTTP GET and loads document bytes', (tester) async {
      int callCount = 0;
      late Uri capturedRequestUri;

      final mockClient = MockClient((request) async {
        callCount++;
        capturedRequestUri = request.url;
        return http.Response.bytes(
          pdfBytes,
          200,
          headers: {'content-type': 'application/pdf'},
        );
      });

      const validSignedUrl =
          'https://testproject.supabase.co/storage/v1/object/sign/medical-records/report.pdf?token=valid_token_xyz&expires=3600';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: validSignedUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // Exactly 1 network request dispatched
      expect(callCount, 1);

      // Captured request preserves full path and exact query parameters
      expect(capturedRequestUri.scheme, 'https');
      expect(capturedRequestUri.host, 'testproject.supabase.co');
      expect(capturedRequestUri.path, '/storage/v1/object/sign/medical-records/report.pdf');
      expect(capturedRequestUri.queryParameters['token'], 'valid_token_xyz');
      expect(capturedRequestUri.queryParameters['expires'], '3600');

      // Viewer rendered document title
      expect(find.text('Lab Report'), findsOneWidget);
    });

    testWidgets('Untrusted / malicious host is rejected without dispatching HTTP GET (callCount == 0)', (
      tester,
    ) async {
      int callCount = 0;

      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response.bytes(pdfBytes, 200);
      });

      const maliciousSignedUrl =
          'https://attacker-lookalike.supabase.co.evil.com/storage/v1/object/sign/doc.pdf?token=stolen_token';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: maliciousSignedUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // Crucial: Zero HTTP calls dispatched
      expect(callCount, 0);

      // Generic error message shown without exposing token or malicious URL
      expect(find.text('Failed to retrieve document from storage.'), findsOneWidget);
      expect(find.textContaining('attacker-lookalike'), findsNothing);
      expect(find.textContaining('stolen_token'), findsNothing);
    });

    testWidgets('Insecure HTTP URL is rejected without dispatching HTTP request (callCount == 0)', (
      tester,
    ) async {
      int callCount = 0;

      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response.bytes(pdfBytes, 200);
      });

      const insecureHttpUrl =
          'http://testproject.supabase.co/storage/v1/object/sign/doc.pdf?token=token123';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: insecureHttpUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(callCount, 0);
      expect(find.text('Failed to retrieve document from storage.'), findsOneWidget);
    });

    testWidgets('Fake URL in dev/test mode does not dispatch HTTP request (callCount == 0)', (
      tester,
    ) async {
      int callCount = 0;

      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response.bytes(pdfBytes, 200);
      });

      const fakeSignedUrl =
          'https://fake.supabase.co/storage/v1/object/sign/medical-records/report.pdf?token=fake_123';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: fakeSignedUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
          isTestMode: true,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // Zero HTTP network calls dispatched
      expect(callCount, 0);
    });

    testWidgets('Path traversal URL is rejected without dispatching HTTP GET (callCount == 0)', (
      tester,
    ) async {
      int callCount = 0;

      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response.bytes(pdfBytes, 200);
      });

      const traversalUrl =
          'https://testproject.supabase.co/storage/v1/object/../../rest/v1/profiles?token=evil_token';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: traversalUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(callCount, 0);
      expect(find.text('Failed to retrieve document from storage.'), findsOneWidget);
    });

    testWidgets('Encoded dot-segment URL (%2e%2e) is rejected without dispatching HTTP request (callCount == 0)', (
      tester,
    ) async {
      int callCount = 0;

      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response.bytes(pdfBytes, 200);
      });

      const encodedDotUrl =
          'https://testproject.supabase.co/storage/v1/object/%2e%2e/rest/v1/profiles?token=evil_token';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: encodedDotUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(callCount, 0);
      expect(find.text('Failed to retrieve document from storage.'), findsOneWidget);
    });

    testWidgets('Backslash path manipulation URL is rejected without dispatching HTTP request (callCount == 0)', (
      tester,
    ) async {
      int callCount = 0;

      final mockClient = MockClient((request) async {
        callCount++;
        return http.Response.bytes(pdfBytes, 200);
      });

      const backslashUrl =
          'https://testproject.supabase.co/storage/v1/object/sign\\doc.pdf?token=evil_token';

      final customRepo = _CustomSignedUrlRecordsRepository(
        signedUrlToReturn: backslashUrl,
      );
      RecordsController.resetForTesting(repository: customRepo);

      await tester.pumpWidget(
        buildScreen(
          record: testRecord,
          httpClient: mockClient,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(callCount, 0);
      expect(find.text('Failed to retrieve document from storage.'), findsOneWidget);
    });
  });
}
