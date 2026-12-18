import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';

Uint8List _createValidJpeg() {
  return Uint8List.fromList([
    0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01,
    0x01, 0x01, 0x00, 0x48, 0x00, 0x48, 0x00, 0x00, 0xFF, 0xDB, 0x00, 0x43,
    0x00, 0xFF, 0xD9,
  ]);
}

Uint8List _createValidPng() {
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
    0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);
}

Uint8List _createValidPdf() {
  return Uint8List.fromList(
    utf8.encode('%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF'),
  );
}

void main() {
  group('SEC-06 Phase 4 — AppPlatformFile MIME Detection Accuracy (F04)', () {
    // -------------------------------------------------------------------------
    // Test 1: Genuine JPEG bytes
    // -------------------------------------------------------------------------
    test('1. Genuine JPEG bytes are detected as image/jpeg and isImage is true', () {
      final jpegBytes = _createValidJpeg();
      final file = AppPlatformFile(
        name: 'patient_avatar.jpg',
        bytes: jpegBytes,
        size: jpegBytes.length,
      );

      expect(file.mimeType, 'image/jpeg');
      expect(file.declaredMimeType, 'image/jpeg');
      expect(file.isImage, isTrue);
      expect(file.isPdf, isFalse);
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 2: Genuine PNG bytes
    // -------------------------------------------------------------------------
    test('2. Genuine PNG bytes are detected as image/png and isImage is true', () {
      final pngBytes = _createValidPng();
      final file = AppPlatformFile(
        name: 'medical_chart.png',
        bytes: pngBytes,
        size: pngBytes.length,
      );

      expect(file.mimeType, 'image/png');
      expect(file.declaredMimeType, 'image/png');
      expect(file.isImage, isTrue);
      expect(file.isPdf, isFalse);
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 3: PDF bytes with a .jpg filename
    // -------------------------------------------------------------------------
    test('3. PDF bytes with a .jpg filename detect as application/pdf and isImage is false', () {
      final pdfBytes = _createValidPdf();
      final file = AppPlatformFile(
        name: 'disguised_scan.jpg',
        bytes: pdfBytes,
        size: pdfBytes.length,
      );

      // Binary inspection overrules declared extension
      expect(file.mimeType, 'application/pdf');
      expect(file.isPdf, isTrue);
      expect(file.isImage, isFalse);

      // Declared extension properties remain available separately
      expect(file.declaredMimeType, 'image/jpeg');
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 4: Text bytes with a .png filename
    // -------------------------------------------------------------------------
    test('4. Text bytes with a .png filename are rejected from isImage and classified as octet-stream', () {
      final textBytes = Uint8List.fromList(utf8.encode('Hello World not an image'));
      final file = AppPlatformFile(
        name: 'exploit_script.png',
        bytes: textBytes,
        size: textBytes.length,
      );

      expect(file.mimeType, 'application/octet-stream');
      expect(file.isImage, isFalse);
      expect(file.isPdf, isFalse);

      // Declared properties indicate only what the name claimed
      expect(file.declaredMimeType, 'image/png');
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 5: JPEG bytes with a .png filename
    // -------------------------------------------------------------------------
    test('5. JPEG bytes with a .png filename detect true format image/jpeg and isImage is true', () {
      final jpegBytes = _createValidJpeg();
      final file = AppPlatformFile(
        name: 'mislabeled_photo.png',
        bytes: jpegBytes,
        size: jpegBytes.length,
      );

      expect(file.mimeType, 'image/jpeg');
      expect(file.isImage, isTrue);
      expect(file.isPdf, isFalse);

      expect(file.declaredMimeType, 'image/png');
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 6: PNG bytes with a .jpg filename
    // -------------------------------------------------------------------------
    test('6. PNG bytes with a .jpg filename detect true format image/png and isImage is true', () {
      final pngBytes = _createValidPng();
      final file = AppPlatformFile(
        name: 'mislabeled_avatar.jpg',
        bytes: pngBytes,
        size: pngBytes.length,
      );

      expect(file.mimeType, 'image/png');
      expect(file.isImage, isTrue);
      expect(file.isPdf, isFalse);

      expect(file.declaredMimeType, 'image/jpeg');
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 7: Empty bytes
    // -------------------------------------------------------------------------
    test('7. Empty bytes are never represented as verified image or PDF content', () {
      final file = AppPlatformFile(
        name: 'zero_byte.jpg',
        bytes: Uint8List(0),
        size: 0,
      );

      expect(file.mimeType, 'application/octet-stream');
      expect(file.isImage, isFalse);
      expect(file.isPdf, isFalse);

      // Extension still reports declared format
      expect(file.declaredMimeType, 'image/jpeg');
      expect(file.isDeclaredImage, isTrue);
    });

    // -------------------------------------------------------------------------
    // Test 8: Null/unavailable bytes
    // -------------------------------------------------------------------------
    test('8. Null/unavailable bytes are never represented as verified image content', () {
      const file = AppPlatformFile(
        name: 'remote_reference.png',
        bytes: null,
        size: 2048,
      );

      expect(file.mimeType, 'application/octet-stream');
      expect(file.isImage, isFalse);
      expect(file.isPdf, isFalse);

      expect(file.declaredMimeType, 'image/png');
      expect(file.isDeclaredImage, isTrue);
      expect(file.isDeclaredPdf, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 9: Unsupported file extensions
    // -------------------------------------------------------------------------
    test('9. Unsupported file extensions with verified binary content vs non-binary content', () {
      final jpegBytes = _createValidJpeg();
      // Case 9A: Valid JPEG hidden under .bin extension
      final hiddenImage = AppPlatformFile(
        name: 'payload.bin',
        bytes: jpegBytes,
        size: jpegBytes.length,
      );
      expect(hiddenImage.mimeType, 'image/jpeg');
      expect(hiddenImage.isImage, isTrue);
      expect(hiddenImage.isPdf, isFalse);
      expect(hiddenImage.declaredMimeType, 'application/octet-stream');
      expect(hiddenImage.isDeclaredImage, isFalse);

      // Case 9B: Executable binary or arbitrary bytes under .exe
      final exeBytes = Uint8List.fromList([0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00, 0x00, 0x00]);
      final exeFile = AppPlatformFile(
        name: 'malware.exe',
        bytes: exeBytes,
        size: exeBytes.length,
      );
      expect(exeFile.mimeType, 'application/octet-stream');
      expect(exeFile.isImage, isFalse);
      expect(exeFile.isPdf, isFalse);
      expect(exeFile.declaredMimeType, 'application/octet-stream');

      // Case 9C: File without extension containing PDF bytes
      final noExtPdf = AppPlatformFile(
        name: 'lab_result',
        bytes: _createValidPdf(),
        size: 100,
      );
      expect(noExtPdf.mimeType, 'application/pdf');
      expect(noExtPdf.isPdf, isTrue);
      expect(noExtPdf.isImage, isFalse);
      expect(noExtPdf.extension, isEmpty);
      expect(noExtPdf.declaredMimeType, 'application/octet-stream');
    });

    // -------------------------------------------------------------------------
    // Test 10: Existing callers and expected behavior
    // -------------------------------------------------------------------------
    test('10. Existing caller properties and behaviors remain stable', () {
      final jpegBytes = _createValidJpeg();
      final validImageFile = AppPlatformFile(
        name: 'folder/subfolder/blood_test.jpg',
        path: '/tmp/blood_test.jpg',
        bytes: jpegBytes,
        size: jpegBytes.length,
      );

      // Name sanitization and paths
      expect(validImageFile.sanitizedName, 'blood_test.jpg');
      expect(validImageFile.path, '/tmp/blood_test.jpg');
      expect(validImageFile.size, jpegBytes.length);

      // ImageProvider behavior
      final provider = validImageFile.toImageProvider();
      expect(provider, isNotNull);
      expect(provider, isA<MemoryImage>());

      // Non-image bytes do not return MemoryImage
      final textFile = AppPlatformFile(
        name: 'notes.txt',
        bytes: Uint8List.fromList(utf8.encode('clinical notes')),
        size: 14,
      );
      expect(textFile.toImageProvider(), isNull);

      // Null bytes do not return MemoryImage
      const nullBytesFile = AppPlatformFile(
        name: 'placeholder.png',
        bytes: null,
        size: 0,
      );
      expect(nullBytesFile.toImageProvider(), isNull);
    });
  });
}
