import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/utils/binary_file_validator.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/core/utils/validators.dart';
import 'package:nuroved_patient/features/family/controllers/family_controller.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Helper to build a lightweight synthetic PNG without raster allocations.
Uint8List _createSyntheticPng({
  required int width,
  required int height,
  bool includeExtraBytes = true,
}) {
  final bytes = BytesBuilder();
  // 8-byte PNG signature
  bytes.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  // IHDR chunk length (13 bytes)
  bytes.add([0x00, 0x00, 0x00, 0x0D]);
  // IHDR chunk type
  bytes.add([0x49, 0x48, 0x44, 0x52]);
  // Width (4 bytes big-endian)
  bytes.add([
    (width >> 24) & 0xFF,
    (width >> 16) & 0xFF,
    (width >> 8) & 0xFF,
    width & 0xFF,
  ]);
  // Height (4 bytes big-endian)
  bytes.add([
    (height >> 24) & 0xFF,
    (height >> 16) & 0xFF,
    (height >> 8) & 0xFF,
    height & 0xFF,
  ]);
  // Bit depth (8), color type (6), compression (0), filter (0), interlace (0)
  bytes.add([0x08, 0x06, 0x00, 0x00, 0x00]);
  // CRC (4 dummy bytes)
  bytes.add([0x00, 0x00, 0x00, 0x00]);

  if (includeExtraBytes) {
    // Dummy IEND chunk to complete structure
    bytes.add([0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]);
  }
  return bytes.toBytes();
}

/// Helper to build a lightweight synthetic JPEG without raster allocations.
Uint8List _createSyntheticJpeg({
  required int width,
  required int height,
  bool includeEoi = true,
}) {
  final bytes = BytesBuilder();
  // SOI
  bytes.add([0xFF, 0xD8]);
  // SOF0 marker
  bytes.add([0xFF, 0xC0]);
  // Segment length: 17 bytes (0x00, 0x11)
  bytes.add([0x00, 0x11]);
  // Data precision (8 bits)
  bytes.add([0x08]);
  // Height (2 bytes big-endian)
  bytes.add([
    (height >> 8) & 0xFF,
    height & 0xFF,
  ]);
  // Width (2 bytes big-endian)
  bytes.add([
    (width >> 8) & 0xFF,
    width & 0xFF,
  ]);
  // Components (3)
  bytes.add([0x03]);
  // Component specs (9 bytes)
  bytes.add([
    0x01, 0x11, 0x00,
    0x02, 0x11, 0x01,
    0x03, 0x11, 0x01,
  ]);
  if (includeEoi) {
    // EOI
    bytes.add([0xFF, 0xD9]);
  }
  return bytes.toBytes();
}

/// Helper to create fully decodable genuine JPEG bytes.
Uint8List _createDecodableJpeg({int width = 20, int height = 20}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(100, 150, 200));
  return Uint8List.fromList(img.encodeJpg(image, quality: 80));
}

/// Helper to create fully decodable genuine PNG bytes.
Uint8List _createDecodablePng({int width = 20, int height = 20}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(100, 150, 200));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late UserProfile primaryPatient;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    primaryPatient = const UserProfile(
      id: 'patient-test-uuid',
      name: 'Test Patient',
      email: 'patient@example.com',
      phone: '+919876543210',
      dateOfBirth: '15/08/1990',
      gender: 'male',
      height: '175',
      weight: '70',
      bloodGroup: 'O+',
      allergies: [],
      chronicConditions: [],
    );

    fakeRepo = FakeProfileRepository(
      initialProfile: primaryPatient,
      initialFamily: [],
    );

    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: primaryPatient,
    );
  });

  group('SEC-06 Phase 5 — Image Dimension & Decompression-Bomb Protection (F05)', () {
    // -------------------------------------------------------------------------
    // Test 1: Valid JPEG within bounds
    // -------------------------------------------------------------------------
    test('1. Valid JPEG within bounds (200x200) is accepted and dimensions extracted', () {
      final jpegBytes = _createDecodableJpeg(width: 200, height: 200);
      final dims = BinaryFileValidator.extractImageDimensions(jpegBytes);
      expect(dims, isNotNull);
      expect(dims!.width, 200);
      expect(dims.height, 200);

      final result = BinaryFileValidator.validateImageDimensions(jpegBytes);
      expect(result.isValid, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.dimensions?.width, 200);
      expect(result.dimensions?.height, 200);
    });

    // -------------------------------------------------------------------------
    // Test 2: Valid PNG within bounds
    // -------------------------------------------------------------------------
    test('2. Valid PNG within bounds (200x200) is accepted and dimensions extracted', () {
      final pngBytes = _createDecodablePng(width: 200, height: 200);
      final dims = BinaryFileValidator.extractImageDimensions(pngBytes);
      expect(dims, isNotNull);
      expect(dims!.width, 200);
      expect(dims.height, 200);

      final result = BinaryFileValidator.validateImageDimensions(pngBytes);
      expect(result.isValid, isTrue);
      expect(result.errorMessage, isNull);
      expect(result.dimensions?.width, 200);
      expect(result.dimensions?.height, 200);
    });

    // -------------------------------------------------------------------------
    // Test 3: JPEG width exceeding 4096 px
    // -------------------------------------------------------------------------
    test('3. JPEG with width exceeding 4096 px is rejected with specific error', () {
      final jpegBytes = _createSyntheticJpeg(width: 5000, height: 100);
      final result = BinaryFileValidator.validateImageDimensions(jpegBytes);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('width (5000 px) exceeds maximum allowed limit of 4096 px'));
    });

    // -------------------------------------------------------------------------
    // Test 4: JPEG height exceeding 4096 px
    // -------------------------------------------------------------------------
    test('4. JPEG with height exceeding 4096 px is rejected with specific error', () {
      final jpegBytes = _createSyntheticJpeg(width: 100, height: 5000);
      final result = BinaryFileValidator.validateImageDimensions(jpegBytes);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('height (5000 px) exceeds maximum allowed limit of 4096 px'));
    });

    // -------------------------------------------------------------------------
    // Test 5: PNG width exceeding 4096 px
    // -------------------------------------------------------------------------
    test('5. PNG with width exceeding 4096 px is rejected with specific error', () {
      final pngBytes = _createSyntheticPng(width: 5000, height: 100);
      final result = BinaryFileValidator.validateImageDimensions(pngBytes);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('width (5000 px) exceeds maximum allowed limit of 4096 px'));
    });

    // -------------------------------------------------------------------------
    // Test 6: PNG height exceeding 4096 px
    // -------------------------------------------------------------------------
    test('6. PNG with height exceeding 4096 px is rejected with specific error', () {
      final pngBytes = _createSyntheticPng(width: 100, height: 5000);
      final result = BinaryFileValidator.validateImageDimensions(pngBytes);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('height (5000 px) exceeds maximum allowed limit of 4096 px'));
    });

    // -------------------------------------------------------------------------
    // Test 7: Total pixels exceeding 16 MP with individual dimensions <= 4096
    // -------------------------------------------------------------------------
    test('7. Image exceeding 16 MP total pixels (4096x4000 = 16.38 MP) is rejected', () {
      // 4096 * 4000 = 16,384,000 pixels (> 16,000,000)
      final jpegBytes = _createSyntheticJpeg(width: 4096, height: 4000);
      final result = BinaryFileValidator.validateImageDimensions(jpegBytes);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('total pixel count'));
      expect(result.errorMessage, contains('16384000 px'));
    });

    // -------------------------------------------------------------------------
    // Test 8: Non-positive or zero dimensions
    // -------------------------------------------------------------------------
    test('8. Non-positive or zero dimensions (0x0, 0x100, 100x0) are rejected', () {
      final zeroBoth = _createSyntheticPng(width: 0, height: 0);
      final resBoth = BinaryFileValidator.validateImageDimensions(zeroBoth);
      expect(resBoth.isValid, isFalse);
      expect(resBoth.errorMessage, contains('Image dimensions must be positive non-zero'));

      final zeroWidth = _createSyntheticPng(width: 0, height: 100);
      final resWidth = BinaryFileValidator.validateImageDimensions(zeroWidth);
      expect(resWidth.isValid, isFalse);

      final zeroHeight = _createSyntheticPng(width: 100, height: 0);
      final resHeight = BinaryFileValidator.validateImageDimensions(zeroHeight);
      expect(resHeight.isValid, isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 9: Truncated JPEG SOF header
    // -------------------------------------------------------------------------
    test('9. Truncated JPEG SOF header returns invalid', () {
      // Truncate halfway through SOF0
      final fullJpeg = _createSyntheticJpeg(width: 200, height: 200);
      final truncated = fullJpeg.sublist(0, 7); // Cut before width/height
      final result = BinaryFileValidator.validateImageDimensions(truncated);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('Unable to establish image dimensions'));
    });

    // -------------------------------------------------------------------------
    // Test 10: Truncated PNG IHDR header
    // -------------------------------------------------------------------------
    test('10. Truncated PNG IHDR header (< 24 bytes) returns invalid', () {
      final fullPng = _createSyntheticPng(width: 200, height: 200);
      final truncated = fullPng.sublist(0, 20); // Less than 24 bytes
      final result = BinaryFileValidator.validateImageDimensions(truncated);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('Unable to establish image dimensions'));
    });

    // -------------------------------------------------------------------------
    // Test 11: Malformed dimension metadata
    // -------------------------------------------------------------------------
    test('11. Malformed JPEG marker stream returns invalid', () {
      final malformed = Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0x00, 0xC0, // Corrupted marker (not starting with 0xFF)
        0x00, 0x11,
      ]);
      final result = BinaryFileValidator.validateImageDimensions(malformed);
      expect(result.isValid, isFalse);
      expect(result.errorMessage, contains('Unable to establish image dimensions'));
    });

    // -------------------------------------------------------------------------
    // Test 12: Integer-overflow boundary cases
    // -------------------------------------------------------------------------
    test('12. Integer overflow boundary values (0xFFFFFFFF) safely rejected', () {
      // 0xFFFFFFFF = 4,294,967,295
      final overflowPng = _createSyntheticPng(
        width: 0xFFFFFFFF,
        height: 0xFFFFFFFF,
      );
      final result = BinaryFileValidator.validateImageDimensions(overflowPng);
      expect(result.isValid, isFalse);
      // Width is checked first and rejected because 4294967295 > 4096
      expect(result.errorMessage, contains('width'));
    });

    // -------------------------------------------------------------------------
    // Test 13: Permitted boundary edge case
    // -------------------------------------------------------------------------
    test('13. Image at boundary limits (4000x4000 = 16,000,000 pixels) is accepted', () {
      final edgeJpeg = _createSyntheticJpeg(width: 4000, height: 4000);
      final result = BinaryFileValidator.validateImageDimensions(edgeJpeg);
      expect(result.isValid, isTrue);
      expect(result.dimensions?.width, 4000);
      expect(result.dimensions?.height, 4000);
      expect(result.dimensions?.totalPixels, 16000000);
    });

    // -------------------------------------------------------------------------
    // Test 14: ProfileController rejects oversized image
    // -------------------------------------------------------------------------
    test('14. ProfileController.validateProfilePhoto rejects oversized image', () {
      final controller = ProfileController();

      // Width > 4096
      final oversizedBytes = _createSyntheticPng(width: 5000, height: 100);
      final file = AppPlatformFile(
        name: 'avatar.png',
        bytes: oversizedBytes,
        size: oversizedBytes.length,
      );

      final result = controller.validateProfilePhoto(file);
      expect(result.isFailure, isTrue);
      expect(
        result.failureOrNull?.message,
        contains('Image width (5000 px) exceeds maximum allowed limit of 4096 px'),
      );

      // Total pixels > 16 MP
      final bombBytes = _createSyntheticJpeg(width: 4096, height: 4000);
      final bombFile = AppPlatformFile(
        name: 'avatar.jpg',
        bytes: bombBytes,
        size: bombBytes.length,
      );

      final bombResult = controller.validateProfilePhoto(bombFile);
      expect(bombResult.isFailure, isTrue);
      expect(bombResult.failureOrNull?.message, contains('total pixel count'));
    });

    // -------------------------------------------------------------------------
    // Test 15: FamilyController rejects oversized image
    // -------------------------------------------------------------------------
    test('15. FamilyController.validateFamilyPhoto rejects oversized image', () {
      final controller = FamilyController();

      // Width > 4096
      final oversizedBytes = _createSyntheticPng(width: 5000, height: 100);
      final file = AppPlatformFile(
        name: 'family_avatar.png',
        bytes: oversizedBytes,
        size: oversizedBytes.length,
      );

      final result = controller.validateFamilyPhoto(file);
      expect(result.isFailure, isTrue);
      expect(
        result.failureOrNull?.message,
        contains('Image width (5000 px) exceeds maximum allowed limit of 4096 px'),
      );

      // Total pixels > 16 MP
      final bombBytes = _createSyntheticJpeg(width: 4096, height: 4000);
      final bombFile = AppPlatformFile(
        name: 'family_avatar.jpg',
        bytes: bombBytes,
        size: bombBytes.length,
      );

      final bombResult = controller.validateFamilyPhoto(bombFile);
      expect(bombResult.isFailure, isTrue);
      expect(bombResult.failureOrNull?.message, contains('total pixel count'));
    });

    // -------------------------------------------------------------------------
    // Test 16: isValidImageBytes defense-in-depth rejects oversized image
    // -------------------------------------------------------------------------
    test('16. BinaryFileValidator.isValidImageBytes rejects oversized image prior to decode', () {
      final oversizedBytes = _createSyntheticJpeg(width: 5000, height: 100);
      // Must return false without throwing or attempting raster allocation
      expect(BinaryFileValidator.isValidImageBytes(oversizedBytes), isFalse);
    });

    // -------------------------------------------------------------------------
    // Test 17: AppValidators.validateImageDimensions helper behaves correctly
    // -------------------------------------------------------------------------
    test('17. AppValidators.validateImageDimensions returns null on valid, error string on invalid', () {
      final validJpeg = _createDecodableJpeg(width: 200, height: 200);
      expect(AppValidators.validateImageDimensions(validJpeg), isNull);

      final oversizedPng = _createSyntheticPng(width: 5000, height: 100);
      final err = AppValidators.validateImageDimensions(oversizedPng);
      expect(err, isNotNull);
      expect(err, contains('width (5000 px) exceeds maximum allowed limit of 4096 px'));
    });
  });
}
