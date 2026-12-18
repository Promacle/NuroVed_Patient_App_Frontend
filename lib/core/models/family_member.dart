import 'package:flutter/foundation.dart';
import '../utils/platform_file.dart';
import '../utils/uuid_generator.dart';

/// Strongly-typed immutable domain model for family member.
@immutable
class FamilyMember {
  final String id;
  final String name;
  final String relation;
  final bool isMain;
  final bool isEmergencyContact;
  final String? phone;
  final String? bloodGroup;
  final String? photoUrl;
  final AppPlatformFile? imageFile;
  final String? memberUserId;
  final String? nurovedId;

  const FamilyMember({
    required this.id,
    required this.name,
    required this.relation,
    this.isMain = false,
    this.isEmergencyContact = false,
    this.phone,
    this.bloodGroup,
    this.photoUrl,
    this.imageFile,
    this.memberUserId,
    this.nurovedId,
  });

  /// Returns true if this member is a registered NuroVed user with a mutual connection.
  bool get isConnectedAccount => memberUserId != null && memberUserId!.isNotEmpty;

  FamilyMember copyWith({
    String? id,
    String? name,
    String? relation,
    bool? isMain,
    bool? isEmergencyContact,
    String? phone,
    String? bloodGroup,
    String? photoUrl,
    AppPlatformFile? imageFile,
    String? memberUserId,
    String? nurovedId,
  }) {
    return FamilyMember(
      id: id ?? this.id,
      name: name ?? this.name,
      relation: relation ?? this.relation,
      isMain: isMain ?? this.isMain,
      isEmergencyContact: isEmergencyContact ?? this.isEmergencyContact,
      phone: phone ?? this.phone,
      bloodGroup: bloodGroup ?? this.bloodGroup,
      photoUrl: photoUrl ?? this.photoUrl,
      imageFile: imageFile ?? this.imageFile,
      memberUserId: memberUserId ?? this.memberUserId,
      nurovedId: nurovedId ?? this.nurovedId,
    );
  }

  /// Produces a clean, JSON-serializable Map specifically for database persistence.
  ///
  /// Guarantees that no binary objects (such as [AppPlatformFile] or [Uint8List])
  /// leak into the persistence payload, preventing JSON encoding failures.
  Map<String, dynamic> toPersistenceMap() {
    return {
      if (id.isNotEmpty) 'id': id,
      'name': name,
      'relation': relation,
      'is_main': isMain,
      'is_emergency_contact': isEmergencyContact,
      'phone': phone,
      'blood_group': bloodGroup,
      'photo_url': photoUrl,
      if (memberUserId != null) 'member_user_id': memberUserId,
      if (nurovedId != null) 'nuroved_id': nurovedId,
    };
  }

  /// Serializes the model into a standard JSON-compatible Map.
  ///
  /// Note: Temporary in-memory upload objects like [imageFile] are excluded
  /// to ensure safe JSON serialization via [jsonEncode].
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'relation': relation,
      'isMain': isMain,
      'is_main': isMain,
      'is_emergency_contact': isEmergencyContact,
      'phone': phone,
      'blood_group': bloodGroup,
      'photo_url': photoUrl,
      if (memberUserId != null) 'member_user_id': memberUserId,
      if (nurovedId != null) 'nuroved_id': nurovedId,
    };
  }

  factory FamilyMember.fromMap(Map<String, dynamic> map) {
    return FamilyMember(
      id: map['id']?.toString() ?? UuidGenerator.v4(),
      name: map['name']?.toString() ?? 'Not provided',
      relation: map['relation']?.toString() ?? 'Other',
      isMain: map['is_main'] == true || map['isMain'] == true,
      isEmergencyContact: map['is_emergency_contact'] == true ||
          map['isEmergencyContact'] == true,
      phone: map['phone']?.toString(),
      bloodGroup: (map['blood_group'] ?? map['blood'])?.toString(),
      photoUrl: map['photo_url']?.toString(),
      imageFile: map['imageFile'] is AppPlatformFile
          ? map['imageFile'] as AppPlatformFile
          : null,
      memberUserId: map['member_user_id']?.toString(),
      nurovedId: map['nuroved_id']?.toString(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyMember &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          relation == other.relation;

  @override
  int get hashCode => id.hashCode ^ name.hashCode ^ relation.hashCode;

  @override
  String toString() =>
      'FamilyMember(id: $id, name: $name, relation: $relation, memberUserId: $memberUserId, nurovedId: $nurovedId)';
}
