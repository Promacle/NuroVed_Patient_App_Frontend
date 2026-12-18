import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_records_repository.dart';
import 'package:nuroved_patient/core/services/storage/medical_signed_url_cache.dart';
import 'package:nuroved_patient/core/utils/result.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/records/controllers/records_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CountingRecordsRepository extends FakeRecordsRepository {
  int getSignedUrlCalls = 0;
  bool shouldReturnFailure = false;
  String? overrideUrl;
  Completer<Result<String>>? delayedCompleter;

  _CountingRecordsRepository();

  @override
  Future<Result<String>> getSignedUrl(
    String recordId, {
    Duration expiresIn = const Duration(minutes: 15),
  }) async {
    getSignedUrlCalls++;
    if (delayedCompleter != null) {
      return delayedCompleter!.future;
    }
    if (shouldReturnFailure) {
      return const Result.failure(
        RateLimitFailure(
          message: 'Medical file authorization limit reached.',
          retryAfter: Duration(minutes: 5),
        ),
      );
    }
    if (overrideUrl != null) {
      return Result.success(overrideUrl!);
    }
    return Result.success(
      'https://testproject.supabase.co/storage/v1/object/sign/medical-records/$recordId.pdf?token=valid',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _CountingRecordsRepository fakeRepo;
  late RecordsController controller;
  late FakeProfileRepository fakeProfileRepo;
  late FakeAuthRepository fakeAuthRepo;
  late MedicalSignedUrlCache cache;

  const primaryAuthUserId = 'patient-primary-uuid';

  setUp(() {
    SharedPreferences.setMockInitialValues({});

    fakeProfileRepo = FakeProfileRepository(
      initialProfile: UserProfile.empty().copyWith(
        id: primaryAuthUserId,
        name: 'Jane Doe',
        phone: '+919876543210',
      ),
    );
    ProfileController.resetForTesting(repository: fakeProfileRepo);

    fakeAuthRepo = FakeAuthRepository(
      initialUser: UserProfile.empty().copyWith(
        id: primaryAuthUserId,
        name: 'Jane Doe',
      ),
    );
    AppRouter.authRepository = fakeAuthRepo;

    fakeRepo = _CountingRecordsRepository();
    cache = MedicalSignedUrlCache();

    RecordsController.resetForTesting(
      repository: fakeRepo,
      signedUrlCache: cache,
      authRepository: fakeAuthRepo,
    );
    controller = RecordsController.instance;
  });

  tearDown(() {
    AppRouter.authRepository = null;
  });

  group('RecordsController Medical Signed URL Cache - Authenticated Identity Enforcement (SEC09-ADV-01)', () {
    test('1. A supplied userId cannot select another user\'s cache entry (SEC09-ADV-01)', () async {
      const victimUserId = 'user-victim-uuid';
      const recordId = 'rec-sensitive-001';
      const victimUrl = 'https://supabase.co/storage/v1/object/sign/victim.pdf';

      // Pre-populate victim's entry in cache directly
      await cache.getOrFetch(
        userId: victimUserId,
        recordId: recordId,
        fetcher: () async => const Result.success(victimUrl),
      );
      expect(cache.get(userId: victimUserId, recordId: recordId), victimUrl);
      expect(fakeRepo.getSignedUrlCalls, 0);

      // Attacker is authenticated as primaryAuthUserId ('patient-primary-uuid').
      // Attacker explicitly passes userId: victimUserId attempting to access or hijack victim's cache entry.
      // ignore: deprecated_member_use_from_same_package
      final result = await controller.getSignedUrl(recordId, userId: victimUserId);

      // Must succeed by calling repository for primaryAuthUserId, NOT returning victim's cached URL
      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNot(victimUrl));
      expect(fakeRepo.getSignedUrlCalls, 1);

      // Cache entry must be created under authenticated identity, never under victim identity
      expect(cache.get(userId: primaryAuthUserId, recordId: recordId), result.dataOrNull);
      expect(cache.get(userId: victimUserId, recordId: recordId), victimUrl);
    });

    test('2. A stale active profile ID cannot override authenticated session ID (SEC09-ADV-01)', () async {
      const staleProfileId = 'stale-cached-profile-uuid';
      const recordId = 'rec-patient-002';

      // Simulate a state where ProfileController holds a stale or mismatched profile ID
      final staleProfile = UserProfile.empty().copyWith(
        id: staleProfileId,
        name: 'Stale Profile User',
      );
      fakeProfileRepo = FakeProfileRepository(initialProfile: staleProfile);
      ProfileController.resetForTesting(
        repository: fakeProfileRepo,
        initialProfile: staleProfile,
      );

      // Authenticated session remains primaryAuthUserId ('patient-primary-uuid')
      expect(AppRouter.authRepository?.currentUser?.id, primaryAuthUserId);
      expect(ProfileController.instance.profile.id, staleProfileId);

      final result = await controller.getSignedUrl(recordId);
      expect(result.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 1);

      // The entry must be cached strictly under the authenticated session ID, NOT the stale profile ID
      expect(cache.get(userId: primaryAuthUserId, recordId: recordId), result.dataOrNull);
      expect(cache.get(userId: staleProfileId, recordId: recordId), isNull);
    });

    test('3. Switching active family member does not change authenticated cache identity (SEC09-ADV-01)', () async {
      const recordId = 'rec-family-doc-003';
      const familyChildId = 'family-child-dependent-uuid';

      // Primary authenticated user requests signed URL for a document
      final res1 = await controller.getSignedUrl(recordId);
      expect(res1.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 1);

      // User switches active subject in UI to a family dependent
      ProfileController.instance.switchSubject(familyChildId);
      expect(ProfileController.instance.activeSubjectId, familyChildId);

      // Requesting the signed URL again must reuse the cached URL for the authenticated user,
      // because authorization RPC caller is always the authenticated account session.
      final res2 = await controller.getSignedUrl(recordId);
      expect(res2.isSuccess, isTrue);
      expect(res2.dataOrNull, res1.dataOrNull);
      expect(fakeRepo.getSignedUrlCalls, 1); // Served from cache

      // Cache key remains strictly scoped to authenticated user, not dependent subject
      expect(cache.get(userId: primaryAuthUserId, recordId: recordId), isNotNull);
      expect(cache.get(userId: familyChildId, recordId: recordId), isNull);
    });

    test('4. Missing authenticated session identity never falls back to profile ID or supplied ID (SEC09-ADV-01)', () async {
      const recordId = 'rec-unauth-004';
      const rogueSuppliedId = 'attacker-supplied-uuid';

      // Clear authenticated session (user is unauthenticated / logged out)
      await fakeAuthRepo.signOut();
      expect(fakeAuthRepo.currentUser, isNull);

      // ProfileController still has a profile ID from a previous local cache
      expect(ProfileController.instance.profile.id, isNotEmpty);

      // Both calls without authenticated session must bypass cache directly to repository
      // ignore: deprecated_member_use_from_same_package
      final res1 = await controller.getSignedUrl(recordId, userId: rogueSuppliedId);
      // ignore: deprecated_member_use_from_same_package
      final res2 = await controller.getSignedUrl(recordId, userId: rogueSuppliedId);

      expect(res1.isSuccess, isTrue);
      expect(res2.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 2); // Bypassed cache each time

      // Cache must remain completely empty (zero cache pollution when unauthenticated)
      expect(cache.entryCount, 0);
      expect(cache.get(userId: rogueSuppliedId, recordId: recordId), isNull);
      expect(cache.get(userId: ProfileController.instance.profile.id, recordId: recordId), isNull);
    });

    test('5. Two distinct authenticated users remain strictly isolated', () async {
      const recordId = 'rec-shared-template-005';
      const userAlphaId = 'patient-alpha-uuid';
      const userBetaId = 'patient-beta-uuid';

      // Session Alpha
      final authRepoAlpha = FakeAuthRepository(
        initialUser: UserProfile.empty().copyWith(id: userAlphaId, name: 'Alpha'),
      );
      AppRouter.authRepository = authRepoAlpha;
      RecordsController.resetForTesting(
        repository: fakeRepo,
        signedUrlCache: cache,
        authRepository: authRepoAlpha,
      );
      final controllerAlpha = RecordsController.instance;

      final resAlpha = await controllerAlpha.getSignedUrl(recordId);
      expect(resAlpha.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 1);

      // Switch to Session Beta
      final authRepoBeta = FakeAuthRepository(
        initialUser: UserProfile.empty().copyWith(id: userBetaId, name: 'Beta'),
      );
      AppRouter.authRepository = authRepoBeta;
      RecordsController.resetForTesting(
        repository: fakeRepo,
        signedUrlCache: cache,
        authRepository: authRepoBeta,
      );
      final controllerBeta = RecordsController.instance;

      // Beta requests the same recordId: must NOT hit Alpha's cache entry
      final resBeta = await controllerBeta.getSignedUrl(recordId);
      expect(resBeta.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 2);

      // Both entries exist isolated under their respective user IDs
      expect(cache.get(userId: userAlphaId, recordId: recordId), isNotNull);
      expect(cache.get(userId: userBetaId, recordId: recordId), isNotNull);

      // Subsequent query under Beta hits Beta's cache
      final resBetaRepeat = await controllerBeta.getSignedUrl(recordId);
      expect(resBetaRepeat.dataOrNull, resBeta.dataOrNull);
      expect(fakeRepo.getSignedUrlCalls, 2);
    });

    test('6. Existing cache hits, misses, and path traversal validation behave correctly', () async {
      // Hit vs miss for authenticated user
      final res1 = await controller.getSignedUrl('rec-006A');
      expect(res1.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 1);

      // Repeat same record: hit
      final res1Cached = await controller.getSignedUrl('rec-006A');
      expect(res1Cached.dataOrNull, res1.dataOrNull);
      expect(fakeRepo.getSignedUrlCalls, 1);

      // Different record: miss
      final res2 = await controller.getSignedUrl('rec-006B');
      expect(res2.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 2);

      // Path traversal: rejected before cache check or network call
      final traversalRes = await controller.getSignedUrl('../traversal/doc.pdf');
      expect(traversalRes.isFailure, isTrue);
      expect(traversalRes.failureOrNull, isA<ValidationFailure>());
      expect(fakeRepo.getSignedUrlCalls, 2);
    });

    test('7. Logout and generation-counter race protections remain intact', () async {
      const recordId = 'rec-logout-007';

      // 1. Warm cache
      final warmRes = await controller.getSignedUrl(recordId);
      expect(warmRes.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 1);
      expect(cache.entryCount, 1);

      // 2. Clear on logout
      controller.clear();
      expect(cache.entryCount, 0);

      // 3. Request after clear must re-fetch
      final refetchRes = await controller.getSignedUrl(recordId);
      expect(refetchRes.isSuccess, isTrue);
      expect(fakeRepo.getSignedUrlCalls, 2);

      // 4. In-flight race protection: request started before clear() cannot repopulate cache
      fakeRepo.delayedCompleter = Completer<Result<String>>();
      final inFlightFuture = controller.getSignedUrl('rec-delayed-race');

      // Allow in-flight call to register
      await Future<void>.delayed(Duration.zero);
      expect(fakeRepo.getSignedUrlCalls, 3);

      // Invalidate via controller.clear() while request is pending
      controller.clear();
      expect(cache.entryCount, 0);

      // Complete delayed request with signed URL
      fakeRepo.delayedCompleter!.complete(
        const Result.success('https://supabase.co/storage/v1/object/sign/late.pdf?token=late'),
      );

      final inFlightRes = await inFlightFuture;
      expect(inFlightRes.isSuccess, isTrue);

      // Entry must NOT repopulate the invalidated cache
      expect(cache.entryCount, 0);
      expect(cache.get(userId: primaryAuthUserId, recordId: 'rec-delayed-race'), isNull);
    });
  });
}
