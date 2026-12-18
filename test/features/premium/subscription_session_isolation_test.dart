import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:nuroved_patient/core/services/storage/secure_subscription_storage.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/premium/controllers/subscription_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory mock secure storage driver for testing isolation, delay races, and failure paths.
class FakeSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> store = {};
  bool shouldThrowOnRead = false;
  bool shouldThrowOnWrite = false;
  Duration readDelay = Duration.zero;

  @override
  Future<String?> read({required String key}) async {
    if (readDelay > Duration.zero) {
      await Future.delayed(readDelay);
    }
    if (shouldThrowOnRead) {
      throw const SecureStorageException('Simulated secure storage read failure');
    }
    return store[key];
  }

  @override
  Future<void> write({required String key, required String value}) async {
    if (shouldThrowOnWrite) {
      throw const SecureStorageException('Simulated secure storage write failure');
    }
    store[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    store.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    store.clear();
  }

  @override
  Future<bool> containsKey({required String key}) async {
    return store.containsKey(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userAId = '11111111-aaaa-1111-aaaa-111111111111';
  const userBId = '22222222-bbbb-2222-bbbb-222222222222';
  const familySubjectId = '99999999-ffff-9999-ffff-999999999999';

  late FakeSecureStorageDriver fakeDriver;
  late SecureSubscriptionStorage secureStorage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fakeDriver = FakeSecureStorageDriver();
    secureStorage = SecureSubscriptionStorage(driver: fakeDriver);
    SubscriptionController.resetForTesting(
      userId: userAId,
      secureStorage: secureStorage,
    );
  });

  group('SEC04-STEP-01: User-Scoped Secure Entitlement Persistence', () {
    test('1. User A entitlement is never loaded for User B', () async {
      // 1. Authenticate User A and persist Premium status
      await SubscriptionController.instance.onUserAuthenticated(userAId);
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Yearly Premium',
        renewalDate: DateTime(2027, 1, 1),
      );

      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, SubscriptionTier.premium);
      expect(SubscriptionController.instance.activePlanName, 'Yearly Premium');

      // Verify User A key exists in secure storage driver
      final keyA = SecureSubscriptionStorage.entitlementKey(userAId);
      expect(fakeDriver.store.containsKey(keyA), isTrue);

      // 2. Switch to User B (free user with no prior record)
      await SubscriptionController.instance.onUserAuthenticated(userBId);

      // User B must start with free preview tier, never User A's premium
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
      expect(SubscriptionController.instance.status, SubscriptionStatus.inPreview);
      expect(SubscriptionController.instance.activePlanName, isNull);
      expect(SubscriptionController.instance.renewalDate, isNull);

      // Verify User B key in secure storage is not created until written
      final keyB = SecureSubscriptionStorage.entitlementKey(userBId);
      expect(fakeDriver.store.containsKey(keyB), isFalse);

      // Verify User A's data was NOT overwritten or wiped by User B's login
      final entitlementA = await secureStorage.readEntitlement(userAId);
      expect(entitlementA, isNotNull);
      expect(entitlementA!.tier, SubscriptionTier.premium);
      expect(entitlementA.planName, 'Yearly Premium');
    });

    test('2. Logout resets in-memory entitlement state immediately', () async {
      // Authenticate User A and grant Premium
      await SubscriptionController.instance.onUserAuthenticated(userAId);
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Monthly Premium',
      );
      expect(SubscriptionController.instance.isPremiumActive, isTrue);

      // User logs out
      SubscriptionController.instance.onUserLoggedOut();

      // In-memory state must be clean and unauthenticated
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
      expect(SubscriptionController.instance.status, SubscriptionStatus.inPreview);
      expect(SubscriptionController.instance.activePlanName, isNull);
      expect(SubscriptionController.instance.renewalDate, isNull);
      expect(SubscriptionController.instance.activeUserId, isNull);
    });

    test('3. AuthController logout triggers SubscriptionController cleanup', () async {
      final fakeAuth = FakeAuthRepository(
        initialUser: UserProfile.empty().copyWith(id: userAId, email: 'usera@nuroved.com'),
      );
      final authController = AuthController(authRepository: fakeAuth);

      // User A is active and has premium
      await SubscriptionController.instance.onUserAuthenticated(userAId);
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
      );
      expect(SubscriptionController.instance.isPremiumActive, isTrue);

      // AuthController logout
      await authController.logout();

      // SubscriptionController must be reset to free
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.activeUserId, isNull);

      authController.dispose();
      fakeAuth.dispose();
    });

    test('3b. AuthController deleteAccount triggers SubscriptionController cleanup', () async {
      final user = UserProfile.empty().copyWith(
        id: 'user-delete-uuid-1',
        email: 'user_delete@nuroved.com',
      );
      final fakeAuth = FakeAuthRepository(initialUser: user);
      final authController = AuthController(authRepository: fakeAuth);
      final userId = user.id;

      await SubscriptionController.instance.onUserAuthenticated(userId);
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
      );
      expect(SubscriptionController.instance.isPremiumActive, isTrue);

      final result = await authController.deleteAccount(passwordConfirm: 'password123');
      expect(result.isSuccess, isTrue);

      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.activeUserId, isNull);

      authController.dispose();
      fakeAuth.dispose();
    });

    test('4. Account switching does not expose previous user premium state during async load', () async {
      // User A is premium
      await SubscriptionController.instance.onUserAuthenticated(userAId);
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Yearly Plan',
      );

      // Introduce delay in reading storage for User B
      fakeDriver.readDelay = const Duration(milliseconds: 100);

      // Switch to User B without awaiting completion immediately
      final switchFuture = SubscriptionController.instance.onUserAuthenticated(userBId);

      // Synchronously, state MUST immediately be free / uninitialized
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
      expect(SubscriptionController.instance.activePlanName, isNull);

      await switchFuture;

      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
    });

    test('5. Legacy global premium=true in SharedPreferences is never migrated as active entitlement', () async {
      // Simulate legacy app state where global plaintext keys exist
      SharedPreferences.setMockInitialValues({
        'nuroved_is_premium_active': true,
        'nuroved_premium_plan_name': 'Forged Legacy Plan',
        'nuroved_premium_renewal_ms': 1893456000000,
      });

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('nuroved_is_premium_active'), isTrue);

      // Create storage with prefsOverride and execute legacy purge
      final storageWithLegacy = SecureSubscriptionStorage(
        driver: fakeDriver,
        prefsOverride: prefs,
      );

      await storageWithLegacy.cleanLegacySharedPreferences();

      // Authenticate User B
      final entitlement = await storageWithLegacy.readEntitlement(userBId);

      // Entitlement must be null (no entitlement granted from legacy global keys)
      expect(entitlement, isNull);

      // Verify legacy keys were purged from SharedPreferences
      expect(prefs.containsKey('nuroved_is_premium_active'), isFalse);
      expect(prefs.containsKey('nuroved_premium_plan_name'), isFalse);
      expect(prefs.containsKey('nuroved_premium_renewal_ms'), isFalse);
    });

    test('6. Secure storage read failure fails closed and does not grant premium', () async {
      // User A writes premium
      await secureStorage.writeEntitlement(
        userAId,
        UserEntitlement(
          userId: userAId,
          tier: SubscriptionTier.premium,
          status: SubscriptionStatus.active,
          updatedAt: DateTime.now(),
        ),
      );

      // Force driver read exception
      fakeDriver.shouldThrowOnRead = true;

      // Controller authenticates User A
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // Must fail closed to free tier
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
      expect(SubscriptionController.instance.status, SubscriptionStatus.inPreview);
    });

    test('7. Secure storage write failure does not leave an inconsistent premium state', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // Force write failure
      fakeDriver.shouldThrowOnWrite = true;

      // Attempt to set subscription to premium
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Failed Plan',
      );

      // In-memory state must remain / revert to free, never showing premium
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
      expect(SubscriptionController.instance.activePlanName, isNull);
    });

    test('8. Delayed asynchronous read from old session cannot overwrite newer session', () async {
      // User A is premium
      await secureStorage.writeEntitlement(
        userAId,
        UserEntitlement(
          userId: userAId,
          tier: SubscriptionTier.premium,
          status: SubscriptionStatus.active,
          planName: 'User A Plan',
          updatedAt: DateTime.now(),
        ),
      );

      // User B is free
      await secureStorage.writeEntitlement(
        userBId,
        UserEntitlement(
          userId: userBId,
          tier: SubscriptionTier.free,
          status: SubscriptionStatus.inPreview,
          updatedAt: DateTime.now(),
        ),
      );

      // Make reads for User A take 150ms
      fakeDriver.readDelay = const Duration(milliseconds: 150);

      // Trigger load for User A (slow async load)
      final loadUserAFuture = SubscriptionController.instance.onUserAuthenticated(userAId);

      // Quickly switch to User B before User A load completes
      fakeDriver.readDelay = Duration.zero;
      await SubscriptionController.instance.onUserAuthenticated(userBId);

      // Active state must be User B (free)
      expect(SubscriptionController.instance.activeUserId, userBId);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);

      // Wait for User A's slow read to complete
      await loadUserAFuture;

      // The slow read from User A must NOT have overwritten User B's state!
      expect(SubscriptionController.instance.activeUserId, userBId);
      expect(SubscriptionController.instance.tier, SubscriptionTier.free);
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.activePlanName, isNull);
    });

    test('9. Active family subject IDs cannot be used to spoof authenticated entitlement identity', () async {
      // Authenticate account user A
      await SubscriptionController.instance.onUserAuthenticated(userAId);
      expect(SubscriptionController.instance.activeUserId, userAId);

      // Attempting to read entitlement with family member subject ID yields separate or empty record
      final subjectEntitlement = await secureStorage.readEntitlement(familySubjectId);
      expect(subjectEntitlement, isNull);

      // Writing with invalid or mismatched user ID throws ArgumentError
      expect(
        () => secureStorage.writeEntitlement(
          familySubjectId,
          UserEntitlement(
            userId: userAId, // Mismatch: key is familySubjectId, but payload userId is userAId
            tier: SubscriptionTier.premium,
            status: SubscriptionStatus.active,
            updatedAt: DateTime.now(),
          ),
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('10. Identity mismatch in decrypted storage payload fails closed and purges corrupted entry', () async {
      // Craft a payload where stored JSON has userId = 'hacked-id' under userAId's key
      final corruptedPayload = jsonEncode({
        'userId': 'hacked-different-user-id',
        'tier': 'premium',
        'status': 'active',
        'planName': 'Forged Plan',
        'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      });

      final keyA = SecureSubscriptionStorage.entitlementKey(userAId);
      fakeDriver.store[keyA] = corruptedPayload;

      // Reading for userAId must detect identity mismatch, purge key, and return null
      final result = await secureStorage.readEntitlement(userAId);
      expect(result, isNull);
      expect(fakeDriver.store.containsKey(keyA), isFalse);
    });
  });
}
