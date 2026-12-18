import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/qr_payload_service.dart';
import 'package:qr/qr.dart';

void main() {
  group('QrPayloadService — Encoding & Validation', () {
    test('encode creates canonical versioned URI with uppercase ID', () {
      final payload = QrPayloadService.encode(nurovedId: 'nv-8821-4402');
      expect(payload, 'nuroved://care/connect?v=1&uid=NV-8821-4402');
    });

    test('1. Valid NuroVed Family Care QR parses accurately', () {
      const raw = 'nuroved://care/connect?v=1&uid=NV-8821-4402';
      final result = QrPayloadService.decode(raw);

      expect(result.nurovedId, 'NV-8821-4402');
      expect(result.version, 1);
    });

    test('2. Valid payload with an invalid User ID is rejected', () {
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid=12345'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid=NV-8821-440'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid='),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('3. Random plain text is rejected safely', () {
      expect(
        () => QrPayloadService.decode('Hello world, this is random text'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('NV-8821-4402'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('4. Arbitrary website URL is rejected safely', () {
      expect(
        () => QrPayloadService.decode('https://example.com/patient/123'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('http://nuroved.com/care/connect?v=1&uid=NV-8821-4402'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('5. Malicious-looking URL is rejected safely', () {
      expect(
        () => QrPayloadService.decode('http://evil-phishing.site/care/connect?v=1&uid=NV-8821-4402'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('6. JavaScript URL is rejected safely', () {
      expect(
        () => QrPayloadService.decode('javascript:alert("pwned")'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('7. Data URL is rejected safely', () {
      expect(
        () => QrPayloadService.decode('data:text/html;base64,PHNjcmlwdD5hbGVydCgxKTwvc2NyaXB0Pg=='),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('8. HTML-like content is rejected safely', () {
      expect(
        () => QrPayloadService.decode('<html><body><script>alert(1)</script></body></html>'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('<img src=x onerror=alert(1)>'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('9. Malformed JSON or malformed payload is rejected safely', () {
      expect(
        () => QrPayloadService.decode('{"scheme":"nuroved","action":"connect","uid":"NV-8821-4402"}'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('10. Unsupported QR version throws UnsupportedQrVersionException', () {
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=2&uid=NV-8821-4402'),
        throwsA(isA<UnsupportedQrVersionException>().having(
          (e) => e.payloadVersion,
          'payloadVersion',
          2,
        )),
      );
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=99&uid=NV-8821-4402'),
        throwsA(isA<UnsupportedQrVersionException>().having(
          (e) => e.payloadVersion,
          'payloadVersion',
          99,
        )),
      );
    });

    test('11. Unsupported payload type or unknown endpoint is rejected safely', () {
      expect(
        () => QrPayloadService.decode('nuroved://care/unknown?v=1&uid=NV-8821-4402'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('nuroved://medical_records/view?v=1&uid=NV-8821-4402'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('12. Empty or whitespace payload is rejected safely', () {
      expect(
        () => QrPayloadService.decode(''),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('   '),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('13. Oversized payload is rejected before parsing', () {
      final oversized = 'nuroved://care/connect?v=1&uid=NV-8821-4402&junk=${'A' * 300}';
      expect(
        () => QrPayloadService.decode(oversized),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('14. Unexpected fields in query parameters are rejected', () {
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid=NV-8821-4402&admin=true'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid=NV-8821-4402&extra=123'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('15. Invalid encoding and illegal control characters are rejected', () {
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid=NV-8821-4402\x00inject'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
      expect(
        () => QrPayloadService.decode('nuroved://care/connect?v=1&uid=NV-8821-4402\x07bell'),
        throwsA(isA<InvalidQrPayloadException>()),
      );
    });

    test('isValidNurovedId validates standard canonical NuroVed ID format', () {
      // Valid canonical hexadecimal IDs
      expect(QrPayloadService.isValidNurovedId('NV-8821-4402'), isTrue);
      expect(QrPayloadService.isValidNurovedId('nv-8821-4402'), isTrue);
      expect(QrPayloadService.isValidNurovedId('   NV-8821-4402   '), isTrue);
      expect(QrPayloadService.isValidNurovedId('NV-ABCD-EF01'), isTrue);
      expect(QrPayloadService.isValidNurovedId('nv-abcd-ef01'), isTrue);
      expect(QrPayloadService.isValidNurovedId('NV-0123-4567'), isTrue);
      expect(QrPayloadService.isValidNurovedId('NV-89AB-CDEF'), isTrue);

      // Non-hexadecimal characters
      expect(QrPayloadService.isValidNurovedId('NV-ZZZZ-9999'), isFalse);
      expect(QrPayloadService.isValidNurovedId('NV-GHIJ-KLMN'), isFalse);
      expect(QrPayloadService.isValidNurovedId('NV-USER-RAME'), isFalse);

      // Raw UUIDs
      expect(QrPayloadService.isValidNurovedId('88214402-1234-4000-8000-000000001234'), isFalse);
      expect(QrPayloadService.isValidNurovedId('user-primary-uuid-0001'), isFalse);

      // Malformed length and partial IDs
      expect(QrPayloadService.isValidNurovedId('NV-8821-440'), isFalse);
      expect(QrPayloadService.isValidNurovedId('NV-8821-44021'), isFalse);
      expect(QrPayloadService.isValidNurovedId('NV-8821'), isFalse);
      expect(QrPayloadService.isValidNurovedId('12345'), isFalse);
      expect(QrPayloadService.isValidNurovedId(''), isFalse);
      expect(QrPayloadService.isValidNurovedId('   '), isFalse);

      // Wildcards & SQL injection attempts
      expect(QrPayloadService.isValidNurovedId('NV-%-4402'), isFalse);
      expect(QrPayloadService.isValidNurovedId('NV-12_4-5678'), isFalse);
      expect(QrPayloadService.isValidNurovedId("NV-8821-4402' OR '1'='1"), isFalse);
      expect(QrPayloadService.isValidNurovedId('NV-8821-4402; DROP TABLE profiles;'), isFalse);
    });
  });

  group('Standard QR Matrix Generation (package:qr)', () {
    test('QrCode.fromData generates real ISO/IEC 18004 matrix for NuroVed payload', () {
      final payload = QrPayloadService.encode(nurovedId: 'NV-8821-4402');
      final qrCode = QrCode.fromData(
        data: payload,
        errorCorrectLevel: QrErrorCorrectLevel.M,
      );
      final qrImage = QrImage(qrCode);

      // Verify matrix bounds are standard square QR size (e.g. 29x29 for V3 or 33x33 for V4)
      expect(qrImage.moduleCount, greaterThanOrEqualTo(21));

      // Finder pattern at (0,0) must have dark center at (3,3)
      expect(qrImage.isDark(3, 3), isTrue);
      // Quiet separator inside finder border
      expect(qrImage.isDark(1, 1), isFalse);
    });
  });
}
