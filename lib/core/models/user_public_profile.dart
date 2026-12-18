import 'package:flutter/foundation.dart';

/// Minimal public profile information returned during user lookup.
/// Strictly excludes medical records, conditions, allergies, or private contact details.
@immutable
class UserPublicProfile {
  final String userId;
  final String nurovedId;
  final String displayName;
  final String? photoUrl;

  const UserPublicProfile({
    required this.userId,
    required this.nurovedId,
    required this.displayName,
    this.photoUrl,
  });

  Map<String, dynamic> toMap() {
    return {
      'user_id': userId,
      'nuroved_id': nurovedId,
      'display_name': displayName,
      'photo_url': photoUrl,
    };
  }

  factory UserPublicProfile.fromMap(Map<String, dynamic> map) {
    return UserPublicProfile(
      userId: map['user_id']?.toString() ?? '',
      nurovedId: map['nuroved_id']?.toString() ?? '',
      displayName: map['display_name']?.toString() ?? 'NuroVed User',
      photoUrl: map['photo_url']?.toString(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserPublicProfile &&
          runtimeType == other.runtimeType &&
          userId == other.userId &&
          nurovedId == other.nurovedId;

  @override
  int get hashCode => userId.hashCode ^ nurovedId.hashCode;
}
