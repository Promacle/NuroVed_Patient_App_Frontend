import '../models/care_access_grant.dart';
import '../models/family_connection_request.dart';
import '../models/family_member.dart';
import '../models/user_profile.dart';
import '../models/user_public_profile.dart';
import '../utils/result.dart';

abstract class ProfileRepository {
  Future<Result<UserProfile>> getProfile();

  Future<Result<UserProfile>> updateProfile(UserProfile profile);

  Future<Result<List<FamilyMember>>> getFamilyMembers();

  Future<Result<FamilyMember>> addFamilyMember(FamilyMember member);

  Future<Result<FamilyMember>> updateFamilyMember(FamilyMember member);

  Future<Result<void>> deleteFamilyMember(String memberId);

  /// Family Care Connection (Mutual User-to-User Connection)
  Future<Result<UserPublicProfile?>> lookupUserByNurovedId(String nurovedId);

  Future<Result<FamilyConnectionRequest>> sendConnectionRequest({
    required String recipientNurovedId,
    required String relation,
  });

  Future<Result<List<FamilyConnectionRequest>>> getIncomingConnectionRequests();

  Future<Result<List<FamilyConnectionRequest>>> getOutgoingConnectionRequests();

  Future<Result<FamilyMember>> acceptConnectionRequest(
    String requestId, {
    required String reciprocalRelation,
  });

  Future<Result<void>> rejectConnectionRequest(String requestId);

  Future<Result<void>> cancelConnectionRequest(String requestId);

  /// Caregiver relationship (one explicitly authorised caregiver)
  Future<Result<CareAccessGrant?>> getCaregiverGrant();

  Future<Result<CareAccessGrant>> inviteCaregiver({
    required String email,
    required String name,
    required List<String> scopes,
    String accessType = 'view_only',
    String purpose = 'Continuity of diabetes care',
    Duration duration = const Duration(days: 30),
  });

  Future<Result<CareAccessGrant>> acceptCaregiverInvite(String grantId);

  Future<Result<CareAccessGrant>> updateCaregiverScopes(
    String grantId,
    List<String> scopes,
  );

  Future<Result<void>> revokeCaregiver(String grantId);
}
