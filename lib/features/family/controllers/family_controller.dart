import '../../../core/errors/failures.dart';
import '../../../core/models/family_connection_request.dart';
import '../../../core/models/family_member.dart';
import '../../../core/models/user_public_profile.dart';
import '../../../core/utils/binary_file_validator.dart';
import '../../../core/utils/platform_file.dart';
import '../../../core/utils/result.dart';
import '../../../core/utils/uuid_generator.dart';
import '../../../core/utils/validators.dart';
import '../../profile/controllers/profile_controller.dart';

/// Controller coordinating family profile operations against [ProfileController].
class FamilyController {
  static final FamilyController _instance = FamilyController._internal();
  factory FamilyController() => _instance;
  FamilyController._internal();

  ProfileController get _profileController => ProfileController.instance;

  List<Map<String, dynamic>> get familyMembers =>
      _profileController.familyMembers;

  List<FamilyMember> get typedMembers => _profileController.familyMembersList;

  List<FamilyConnectionRequest> get incomingRequests =>
      _profileController.incomingRequests;

  List<FamilyConnectionRequest> get outgoingRequests =>
      _profileController.outgoingRequests;

  int get pendingIncomingCount =>
      _profileController.pendingIncomingRequestsCount;

  Future<void> loadConnectionRequests() =>
      _profileController.loadConnectionRequests();

  Future<Result<UserPublicProfile?>> lookupUserByNurovedId(String id) =>
      _profileController.lookupUserByNurovedId(id);

  Future<Result<FamilyConnectionRequest>> sendConnectionRequest({
    required String recipientNurovedId,
    required String relation,
  }) =>
      _profileController.sendConnectionRequest(
        recipientNurovedId: recipientNurovedId,
        relation: relation,
      );

  Future<Result<FamilyMember>> acceptConnectionRequest(
    String requestId, {
    required String reciprocalRelation,
  }) =>
      _profileController.acceptConnectionRequest(
        requestId,
        reciprocalRelation: reciprocalRelation,
      );

  Future<Result<void>> rejectConnectionRequest(String requestId) =>
      _profileController.rejectConnectionRequest(requestId);

  Future<Result<void>> cancelConnectionRequest(String requestId) =>
      _profileController.cancelConnectionRequest(requestId);

  /// Validates family member avatar image:
  /// - Non-empty bytes (fail closed)
  /// - Format: JPG, JPEG, PNG only
  /// - Size limit: 5 MB (5 * 1024 * 1024 bytes)
  /// - Binary content signatures (rejects HTML, JSON, PDFs, executables, unsupported types)
  /// - Content matches declared extension
  /// - Format integrity & decodability (rejects truncated or malformed images)
  Result<AppPlatformFile> validateFamilyPhoto(AppPlatformFile file) {
    // 1. Fail closed if file bytes are missing or empty
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'File data cannot be empty'),
      );
    }

    // 2. Format check (jpg, jpeg, png)
    final typeCheck = Validators.validateFileType(file.name, [
      'jpg',
      'jpeg',
      'png',
    ]);
    if (typeCheck != null) {
      return Result.failure(ValidationFailure(message: typeCheck));
    }

    // 3. Size check (5MB limit for family avatar)
    final sizeCheck = Validators.validateFileSize(
      bytes.length,
      5 * 1024 * 1024,
    );
    if (sizeCheck != null) {
      return Result.failure(ValidationFailure(message: sizeCheck));
    }

    // 4. Binary signature validation & error response detection
    final binaryResult = BinaryFileValidator.validate(
      bytes,
      claimedFileName: file.name,
    );
    if (!binaryResult.isValid) {
      return Result.failure(
        ValidationFailure(
          message: binaryResult.errorMessage ?? 'Invalid image file.',
        ),
      );
    }

    // 5. Ensure binary signature corresponds to an image format (reject PDFs or other non-images)
    if (binaryResult.type != ValidatedDocumentType.image) {
      return const Result.failure(
        ValidationFailure(
          message: 'File content does not match an image format.',
        ),
      );
    }

    // 6. Cross-check content signature against declared extension
    final signatureError = Validators.validateContentSignature(file.name, bytes);
    if (signatureError != null) {
      return Result.failure(ValidationFailure(message: signatureError));
    }

    // 7. Validate image dimensions before full decompression (max 4096 x 4096, max 16 MP)
    final dimensionResult = BinaryFileValidator.validateImageDimensions(bytes);
    if (!dimensionResult.isValid) {
      return Result.failure(
        ValidationFailure(
          message: dimensionResult.errorMessage ?? 'Invalid image dimensions.',
        ),
      );
    }

    // 8. Verify image is well-formed, complete, and decodable (reject truncated/malformed payloads)
    if (!BinaryFileValidator.isValidImageBytes(bytes)) {
      return const Result.failure(
        ValidationFailure(
          message: 'Corrupted, truncated, or malformed image data.',
        ),
      );
    }

    return Result.success(file);
  }

  Future<Result<FamilyMember>> addFamilyMember(
    Map<String, dynamic> data,
  ) async {
    final imageFile = data['imageFile'] is AppPlatformFile
        ? data['imageFile'] as AppPlatformFile
        : null;

    if (imageFile != null) {
      final photoValidation = validateFamilyPhoto(imageFile);
      if (photoValidation.isFailure) {
        return Result.failure(photoValidation.failureOrNull!);
      }
    }

    final member = FamilyMember(
      id: data['id']?.toString() ?? UuidGenerator.v4(),
      name: data['name']?.toString() ?? 'Unnamed',
      relation: data['relation']?.toString() ?? 'Relative',
      isMain: data['isMain'] == true,
      isEmergencyContact: data['is_emergency_contact'] == true,
      phone: data['phone']?.toString(),
      bloodGroup: data['blood']?.toString() ?? data['blood_group']?.toString(),
      photoUrl: data['photo_url']?.toString(),
      imageFile: imageFile,
    );
    return _profileController.addFamilyMember(member);
  }

  Future<Result<FamilyMember>> updateFamilyMember(
    dynamic idOrIndex,
    Map<String, dynamic> updatedData,
  ) async {
    String id = '';
    if (idOrIndex is int) {
      final members = _profileController.familyMembers;
      if (idOrIndex >= 0 && idOrIndex < members.length) {
        id = members[idOrIndex]['id']?.toString() ?? '';
      }
    } else {
      id = idOrIndex.toString();
    }

    final existingIndex = _profileController.familyMembersList.indexWhere(
      (m) => m.id == id,
    );
    if (existingIndex == -1) {
      return const Result.failure(
        ValidationFailure(message: 'Family member not found'),
      );
    }
    final existing = _profileController.familyMembersList[existingIndex];

    AppPlatformFile? effectiveImageFile = existing.imageFile;
    if (updatedData.containsKey('imageFile') && updatedData['imageFile'] != null) {
      final newImageFile = updatedData['imageFile'] is AppPlatformFile
          ? updatedData['imageFile'] as AppPlatformFile
          : null;
      if (newImageFile != null) {
        final photoValidation = validateFamilyPhoto(newImageFile);
        if (photoValidation.isFailure) {
          return Result.failure(photoValidation.failureOrNull!);
        }
        effectiveImageFile = newImageFile;
      }
    }

    final updated = existing.copyWith(
      name: updatedData['name']?.toString() ?? existing.name,
      relation: updatedData['relation']?.toString() ?? existing.relation,
      isEmergencyContact: updatedData['is_emergency_contact'] != null
          ? updatedData['is_emergency_contact'] == true
          : existing.isEmergencyContact,
      phone: updatedData['phone']?.toString() ?? existing.phone,
      bloodGroup:
          updatedData['blood']?.toString() ??
          updatedData['blood_group']?.toString() ??
          existing.bloodGroup,
      imageFile: effectiveImageFile,
    );

    return _profileController.updateFamilyMember(updated);
  }

  Future<Result<void>> removeFamilyMemberById(String id) async {
    return _profileController.removeFamilyMember(id);
  }

  /// Backward-compatible remove by index
  void removeFamilyMember(int index) {
    final members = _profileController.familyMembers;
    if (index >= 0 && index < members.length) {
      final id = members[index]['id']?.toString();
      if (id != null && id.isNotEmpty && members[index]['isMain'] != true) {
        _profileController.removeFamilyMember(id);
      }
    }
  }
}
