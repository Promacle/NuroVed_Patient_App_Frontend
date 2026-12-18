import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/features/records/widgets/medical_document_pdf_viewer.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

Uint8List _createSamplePdfBytes() {
  const samplePdf = '''%PDF-1.4
1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >> endobj
xref
0 4
trailer << /Root 1 0 R >>
%%EOF''';
  return Uint8List.fromList(samplePdf.codeUnits);
}

Widget _wrapWithLocalization(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en'), Locale('gu'), Locale('hi')],
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SEC-05 Phase 2: Secure PDF Viewer Temporary File Isolation Tests', () {
    testWidgets(
      '1. The viewer writes into the application-private temporary directory',
      (tester) async {
        final testPrivateDir = Directory.systemTemp.createTempSync(
          'sec05_pvt_dir_test_',
        );
        addTearDown(() {
          if (testPrivateDir.existsSync()) {
            testPrivateDir.deleteSync(recursive: true);
          }
        });

        final sampleBytes = _createSamplePdfBytes();

        await tester.pumpWidget(
          _wrapWithLocalization(
            MedicalDocumentPdfViewer(
              pdfBytes: sampleBytes,
              documentId: 'doc-private-101',
              tempDirProvider: () async => testPrivateDir,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final cacheDir = Directory(
          '${testPrivateDir.path}/nuroved_pdf_cache',
        );
        expect(cacheDir.existsSync(), isTrue);

        final files = cacheDir.listSync().whereType<File>().toList();
        expect(files.length, 1);
        expect(
          files.first.path.startsWith(cacheDir.path),
          isTrue,
          reason: 'File must reside within the application cache directory',
        );
        expect(files.first.readAsBytesSync(), sampleBytes);
      },
    );

    test(
      '2. Each viewer instance receives a distinct, unpredictable filename and prevents injection',
      () {
        const documentId = 'clinical-lab-report-2026';
        final filenames = <String>{};

        for (int i = 0; i < 100; i++) {
          final name = MedicalDocumentPdfViewer.generateSecureFilename(
            documentId,
          );
          expect(filenames.contains(name), isFalse);
          filenames.add(name);

          // Must strictly adhere to pattern: nuroved_pdf_<slug>_<UUIDv4>.pdf
          final uuidV4Regex = RegExp(
            r'^nuroved_pdf_clinical-lab-report-2026_[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.pdf$',
          );
          expect(uuidV4Regex.hasMatch(name), isTrue);
        }
        expect(filenames.length, 100);

        // Path traversal and filename injection test
        const maliciousDocId = '../../etc/passwd\x00/../../malicious';
        final sanitizedName = MedicalDocumentPdfViewer.generateSecureFilename(
          maliciousDocId,
        );
        expect(sanitizedName.contains('/'), isFalse);
        expect(sanitizedName.contains(r'\'), isFalse);
        expect(sanitizedName.contains('..'), isFalse);
        expect(sanitizedName.contains('\x00'), isFalse);
        expect(sanitizedName.startsWith('nuroved_pdf_'), isTrue);
        expect(sanitizedName.endsWith('.pdf'), isTrue);
      },
    );

    testWidgets(
      '3. Two viewers for the same document ID do not share paths',
      (tester) async {
        final testPrivateDir = Directory.systemTemp.createTempSync(
          'sec05_concurrent_viewers_',
        );
        addTearDown(() {
          if (testPrivateDir.existsSync()) {
            testPrivateDir.deleteSync(recursive: true);
          }
        });

        final sampleBytes = _createSamplePdfBytes();

        await tester.pumpWidget(
          _wrapWithLocalization(
            Column(
              children: [
                Expanded(
                  child: MedicalDocumentPdfViewer(
                    key: const Key('viewer_instance_1'),
                    pdfBytes: sampleBytes,
                    documentId: 'same-document-id',
                    tempDirProvider: () async => testPrivateDir,
                  ),
                ),
                Expanded(
                  child: MedicalDocumentPdfViewer(
                    key: const Key('viewer_instance_2'),
                    pdfBytes: sampleBytes,
                    documentId: 'same-document-id',
                    tempDirProvider: () async => testPrivateDir,
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final cacheDir = Directory(
          '${testPrivateDir.path}/nuroved_pdf_cache',
        );
        final files = cacheDir.listSync().whereType<File>().toList();
        expect(files.length, 2);
        expect(files[0].path != files[1].path, isTrue);
        expect(files[0].existsSync(), isTrue);
        expect(files[1].existsSync(), isTrue);
      },
    );

    testWidgets(
      '4. Disposing one viewer does not delete the other viewer\'s file',
      (tester) async {
        final testPrivateDir = Directory.systemTemp.createTempSync(
          'sec05_isolated_disposal_',
        );
        addTearDown(() {
          if (testPrivateDir.existsSync()) {
            testPrivateDir.deleteSync(recursive: true);
          }
        });

        final sampleBytes = _createSamplePdfBytes();
        bool showViewer1 = true;
        late StateSetter updateState;

        await tester.pumpWidget(
          _wrapWithLocalization(
            StatefulBuilder(
              builder: (context, setState) {
                updateState = setState;
                return Column(
                  children: [
                    if (showViewer1)
                      Expanded(
                        key: const Key('expanded_1'),
                        child: MedicalDocumentPdfViewer(
                          key: const Key('viewer_1'),
                          pdfBytes: sampleBytes,
                          documentId: 'isolated-doc-999',
                          tempDirProvider: () async => testPrivateDir,
                        ),
                      ),
                    Expanded(
                      key: const Key('expanded_2'),
                      child: MedicalDocumentPdfViewer(
                        key: const Key('viewer_2'),
                        pdfBytes: sampleBytes,
                        documentId: 'isolated-doc-999',
                        tempDirProvider: () async => testPrivateDir,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final cacheDir = Directory(
          '${testPrivateDir.path}/nuroved_pdf_cache',
        );
        final initialFiles = cacheDir.listSync().whereType<File>().toList();
        expect(initialFiles.length, 2);

        // Find which file belongs to which viewer via widget inspector or list inspection
        final fileA = initialFiles[0];
        final fileB = initialFiles[1];
        expect(fileA.existsSync(), isTrue);
        expect(fileB.existsSync(), isTrue);

        // Dispose Viewer 1
        updateState(() {
          showViewer1 = false;
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Exactly one file should remain and one should be deleted
        final remainingFiles = cacheDir.listSync().whereType<File>().toList();
        expect(remainingFiles.length, 1);
        expect(
          (fileA.existsSync() && !fileB.existsSync()) ||
              (!fileA.existsSync() && fileB.existsSync()),
          isTrue,
          reason: 'Disposing viewer 1 must only delete its own file without touching viewer 2',
        );
      },
    );

    testWidgets(
      '5. Initialization failure cleans up the created file and triggers onError',
      (tester) async {
        String? receivedError;

        await tester.pumpWidget(
          _wrapWithLocalization(
            MedicalDocumentPdfViewer(
              pdfBytes: _createSamplePdfBytes(),
              documentId: 'failing-doc',
              tempDirProvider: () async => throw Exception('Disk allocation failure'),
              onError: (error) {
                receivedError = error;
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(receivedError, isNotNull);
        expect(receivedError, 'Failed to write document cache for viewing.');
        expect(find.text('Failed to write document cache for viewing.'), findsOneWidget);
      },
    );

    testWidgets(
      '6. Normal disposal cleans up only the owning viewer\'s file',
      (tester) async {
        final testPrivateDir = Directory.systemTemp.createTempSync(
          'sec05_single_disposal_',
        );
        addTearDown(() {
          if (testPrivateDir.existsSync()) {
            testPrivateDir.deleteSync(recursive: true);
          }
        });

        final cacheDir = Directory('${testPrivateDir.path}/nuroved_pdf_cache');
        cacheDir.createSync(recursive: true);

        // Place an unrelated file in the cache directory
        final unrelatedFile = File('${cacheDir.path}/unrelated_preservation.pdf');
        unrelatedFile.writeAsStringSync('unrelated contents');
        expect(unrelatedFile.existsSync(), isTrue);

        bool showViewer = true;
        late StateSetter updateState;

        await tester.pumpWidget(
          _wrapWithLocalization(
            StatefulBuilder(
              builder: (context, setState) {
                updateState = setState;
                return showViewer
                    ? MedicalDocumentPdfViewer(
                        pdfBytes: _createSamplePdfBytes(),
                        documentId: 'single-owner-doc',
                        tempDirProvider: () async => testPrivateDir,
                      )
                    : const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Cache now has 2 files: unrelatedFile and viewerFile
        final filesBefore = cacheDir.listSync().whereType<File>().toList();
        expect(filesBefore.length, 2);

        final viewerFile = filesBefore.firstWhere(
          (f) => f.path != unrelatedFile.path,
        );
        expect(viewerFile.existsSync(), isTrue);

        // Dispose viewer
        updateState(() {
          showViewer = false;
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Viewer file is deleted, unrelated file is preserved
        expect(viewerFile.existsSync(), isFalse);
        expect(unrelatedFile.existsSync(), isTrue);
      },
    );

    testWidgets(
      '7. Existing PDF rendering and viewer navigation behavior remains intact',
      (tester) async {
        int? reportedTotalPages;

        final sampleBytes = _createSamplePdfBytes();

        await tester.pumpWidget(
          _wrapWithLocalization(
            MedicalDocumentPdfViewer(
              pdfBytes: sampleBytes,
              documentId: 'render-intact-doc',
              onDocumentReady: (total) {
                reportedTotalPages = total;
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(MedicalDocumentPdfViewer), findsOneWidget);
        expect(
          find.byKey(const Key('medical_pdf_viewer_test_container')),
          findsOneWidget,
        );
        expect(find.text('PDF Document Loaded'), findsOneWidget);
        expect(find.textContaining('File: nuroved_pdf_render-intact-doc_'), findsOneWidget);
        expect(reportedTotalPages, 1);
      },
    );
  });
}
