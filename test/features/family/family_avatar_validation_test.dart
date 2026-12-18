import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/family/controllers/family_controller.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _createValidJpeg({int width = 20, int height = 20}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(128, 128, 128));
  return Uint8List.fromList(img.encodeJpg(image, quality: 80));
}

Uint8List _createValidPng({int width = 20, int height = 20}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(128, 128, 128));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late UserProfile primaryPatient;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    primaryPatient = const UserProfile(
      id: 'patient-primary-uuid',
      name: 'John Patient',
      email: 'john@example.com',
      phone: '+919876543210',
      dateOfBirth: '10/10/1980',
      gender: 'male',
      height: '178',
      weight: '75',
      bloodGroup: 'B+',
      allergies: ['Dust'],
      chronicConditions: ['Type 2 Diabetes'],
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

  group('SEC-06 Phase 2 — Family Avatar Binary Validation (F02)', () {
    test('1. Valid JPEG .jpg accepted', () {
      final controller = FamilyController();
      final bytes = _createValidJpeg();
      final file = AppPlatformFile(
        name: 'family_avatar.jpg',
        bytes: bytes,
        size: bytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNotNull);
      expect(result.dataOrNull!.name, 'family_avatar.jpg');
    });

    test('2. Valid JPEG .jpeg accepted', () {
      final controller = FamilyController();
      final bytes = _createValidJpeg();
      final file = AppPlatformFile(
        name: 'family_avatar.jpeg',
        bytes: bytes,
        size: bytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNotNull);
      expect(result.dataOrNull!.name, 'family_avatar.jpeg');
    });

    test('3. Valid PNG .png accepted', () {
      final controller = FamilyController();
      final bytes = _createValidPng();
      final file = AppPlatformFile(
        name: 'family_avatar.png',
        bytes: bytes,
        size: bytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNotNull);
      expect(result.dataOrNull!.name, 'family_avatar.png');
    });

    test('4. Plain text renamed to .png rejected', () {
      final controller = FamilyController();
      final textBytes = Uint8List.fromList(
        'This is plain text masquerading as a PNG avatar image file.'.codeUnits,
      );
      final file = AppPlatformFile(
        name: 'avatar.png',
        bytes: textBytes,
        size: textBytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isNotNull);
    });

    test('5. HTML renamed to .jpg rejected', () {
      final controller = FamilyController();
      final htmlBytes = Uint8List.fromList(
        '<!DOCTYPE html><html><body><h1>Fake Avatar Payload</h1></body></html>'
            .codeUnits,
      );
      final file = AppPlatformFile(
        name: 'avatar.jpg',
        bytes: htmlBytes,
        size: htmlBytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull?.message, contains('HTML error'));
    });

    test('6. JPEG bytes with .png extension rejected', () {
      final controller = FamilyController();
      final jpegBytes = _createValidJpeg();
      final file = AppPlatformFile(
        name: 'avatar.png',
        bytes: jpegBytes,
        size: jpegBytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull?.message, contains('PNG'));
    });

    test('7. PNG bytes with .jpg extension rejected', () {
      final controller = FamilyController();
      final pngBytes = _createValidPng();
      final file = AppPlatformFile(
        name: 'avatar.jpg',
        bytes: pngBytes,
        size: pngBytes.length,
      );
      final result = controller.validateFamilyPhoto(file);
      expect(result.isFailure, isTrue);
      expect(result.failureOrNull?.message, contains('JPEG'));
    });

    test('8. Null and empty bytes rejected', () {
      final controller = FamilyController();

      // Uint8List(0)
      final emptyFile = AppPlatformFile(
        name: 'avatar.jpg',
        bytes: Uint8List(0),
        size: 0,
      );
      final emptyResult = controller.validateFamilyPhoto(emptyFile);
      expect(emptyResult.isFailure, isTrue);
      expect(emptyResult.failureOrNull?.message, contains('empty'));

      // null bytes
      final nullBytesFile = AppPlatformFile(
        name: 'avatar.png',
        bytes: null,
        size: 0,
      );
      final nullResult = controller.validateFamilyPhoto(nullBytesFile);
      expect(nullResult.isFailure, isTrue);
      expect(nullResult.failureOrNull?.message, contains('empty'));
    });

    test('9. Truncated or malformed image data rejected', () {
      final controller = FamilyController();

      // Truncated JPEG (FF D8 FF start, but cut off before valid image stream)
      final fullJpeg = _createValidJpeg();
      final truncatedJpeg = fullJpeg.sublist(0, 15);
      final truncatedJpegFile = AppPlatformFile(
        name: 'avatar.jpg',
        bytes: truncatedJpeg,
        size: truncatedJpeg.length,
      );
      final jpegResult = controller.validateFamilyPhoto(truncatedJpegFile);
      expect(jpegResult.isFailure, isTrue);
      expect(
        jpegResult.failureOrNull?.message,
        contains('Corrupted, truncated, or malformed'),
      );

      // Truncated PNG
      final fullPng = _createValidPng();
      final truncatedPng = fullPng.sublist(0, 12);
      final truncatedPngFile = AppPlatformFile(
        name: 'avatar.png',
        bytes: truncatedPng,
        size: truncatedPng.length,
      );
      final pngResult = controller.validateFamilyPhoto(truncatedPngFile);
      expect(pngResult.isFailure, isTrue);
      expect(
        pngResult.failureOrNull?.message,
        contains('Corrupted, truncated, or malformed'),
      );
    });

    test('10. Files exceeding 5 MB rejected', () {
      final controller = FamilyController();
      final oversizedFile = AppPlatformFile(
        name: 'large_avatar.jpg',
        bytes: Uint8List.fromList(List.filled(6 * 1024 * 1024, 0)),
        size: 6 * 1024 * 1024,
      );
      final result = controller.validateFamilyPhoto(oversizedFile);
      expect(result.isFailure, isTrue);
      expect(
        result.failureOrNull?.message,
        contains('exceeds maximum allowed limit of 5.0MB'),
      );
    });

    test('11. Existing avatar remains unchanged when no replacement is selected',
        () async {
      final originalAvatar = AppPlatformFile(
        name: 'father_original.jpg',
        bytes: _createValidJpeg(),
        size: 100,
      );
      final memberWithAvatar = FamilyMember(
        id: 'member-avatar-01',
        name: 'Robert Patient',
        relation: 'Father',
        imageFile: originalAvatar,
      );

      fakeRepo = FakeProfileRepository(
        initialProfile: primaryPatient,
        initialFamily: [memberWithAvatar],
      );
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: primaryPatient,
        initialFamily: [memberWithAvatar],
      );
      final controller = FamilyController();

      // Update without providing imageFile (imageFile: null)
      final updateResult = await controller.updateFamilyMember(
        'member-avatar-01',
        {
          'name': 'Robert Updated',
          'imageFile': null,
        },
      );

      expect(updateResult.isSuccess, isTrue);
      final updatedMember = updateResult.dataOrNull!;
      expect(updatedMember.name, 'Robert Updated');
      expect(updatedMember.imageFile, isNotNull);
      expect(updatedMember.imageFile!.name, 'father_original.jpg');
      expect(updatedMember.imageFile!.bytes, originalAvatar.bytes);

      // Also verify in ProfileController family list
      final inController =
          ProfileController.instance.familyMembersList.firstWhere(
        (m) => m.id == 'member-avatar-01',
      );
      expect(inController.name, 'Robert Updated');
      expect(inController.imageFile, isNotNull);
      expect(inController.imageFile!.name, 'father_original.jpg');
    });

    test('12. Invalid replacement does not overwrite existing avatar',
        () async {
      final originalAvatar = AppPlatformFile(
        name: 'mother_original.png',
        bytes: _createValidPng(),
        size: 100,
      );
      final memberWithAvatar = FamilyMember(
        id: 'member-avatar-02',
        name: 'Mary Patient',
        relation: 'Mother',
        imageFile: originalAvatar,
      );

      fakeRepo = FakeProfileRepository(
        initialProfile: primaryPatient,
        initialFamily: [memberWithAvatar],
      );
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: primaryPatient,
        initialFamily: [memberWithAvatar],
      );
      final controller = FamilyController();

      // Attempt to update with invalid image (HTML disguised as .png)
      final invalidAvatar = AppPlatformFile(
        name: 'exploit.png',
        bytes: Uint8List.fromList(
          '<html><body>exploit</body></html>'.codeUnits,
        ),
        size: 50,
      );
      final updateResult = await controller.updateFamilyMember(
        'member-avatar-02',
        {
          'name': 'Hacker Name',
          'imageFile': invalidAvatar,
        },
      );

      expect(updateResult.isFailure, isTrue);

      // Existing member in controller remains unchanged
      final inController =
          ProfileController.instance.familyMembersList.firstWhere(
        (m) => m.id == 'member-avatar-02',
      );
      expect(inController.name, 'Mary Patient');
      expect(inController.imageFile, isNotNull);
      expect(inController.imageFile!.name, 'mother_original.png');
      expect(inController.imageFile!.bytes, originalAvatar.bytes);
    });

    test('13. Controller/service boundary cannot bypass validation', () async {
      fakeRepo = FakeProfileRepository(
        initialProfile: primaryPatient,
        initialFamily: [],
      );
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: primaryPatient,
      );
      final controller = FamilyController();

      // 1. Direct addFamilyMember with text file disguised as .jpg
      final invalidAddFile = AppPlatformFile(
        name: 'malicious.jpg',
        bytes: Uint8List.fromList('malicious script content'.codeUnits),
        size: 24,
      );
      final addResult = await controller.addFamilyMember({
        'name': 'Unauthorized Member',
        'relation': 'Sibling',
        'imageFile': invalidAddFile,
      });
      expect(addResult.isFailure, isTrue);
      expect(ProfileController.instance.familyMembersList, isEmpty);

      // 2. Direct addFamilyMember with valid image succeeds
      final validFile = AppPlatformFile(
        name: 'sibling.jpg',
        bytes: _createValidJpeg(),
        size: 50,
      );
      final validAddResult = await controller.addFamilyMember({
        'id': 'sibling-01',
        'name': 'Valid Sibling',
        'relation': 'Sibling',
        'imageFile': validFile,
      });
      expect(validAddResult.isSuccess, isTrue);
      expect(ProfileController.instance.familyMembersList.length, 1);

      // 3. Direct updateFamilyMember with oversized > 5MB file fails
      final oversizedFile = AppPlatformFile(
        name: 'huge.jpg',
        bytes: Uint8List.fromList(List.filled(6 * 1024 * 1024, 0)),
        size: 6 * 1024 * 1024,
      );
      final updateOversizedResult = await controller.updateFamilyMember(
        'sibling-01',
        {
          'imageFile': oversizedFile,
        },
      );
      expect(updateOversizedResult.isFailure, isTrue);
      expect(
        updateOversizedResult.failureOrNull?.message,
        contains('5.0MB'),
      );

      // 4. Direct updateFamilyMember with mismatched signature fails
      final mismatchedFile = AppPlatformFile(
        name: 'mismatched.jpg',
        bytes: _createValidPng(),
        size: 50,
      );
      final updateMismatchedResult = await controller.updateFamilyMember(
        'sibling-01',
        {
          'imageFile': mismatchedFile,
        },
      );
      expect(updateMismatchedResult.isFailure, isTrue);
      expect(
        updateMismatchedResult.failureOrNull?.message,
        contains('JPEG'),
      );
    });
  });
}
