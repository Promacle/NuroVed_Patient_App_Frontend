import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/services/storage/secure_auth_storage.dart';
import 'package:nuroved_patient/core/services/storage/secure_subscription_storage.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/premium/controllers/subscription_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Test driver allowing simulation of keystore errors, delays, and state inspection.
class TestSecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> storage = {};
  bool failOnRead = false;
  bool failOnWrite = false;
  Duration readDelay = Duration.zero;
  Completer<void>? readGate;
  Completer<void>? writeGate;
  Completer<void>? writeStarted;

  @override
  Future<String?> read({required String key}) async {
    if (readGate != null) {
      await readGate!.future;
    }
    if (readDelay > Duration.zero) {
      await Future.delayed(readDelay);
    }
    if (failOnRead) {
      throw const SecureStorageException('Simulated storage read failure');
    }
    return storage[key];
  }

  @override
  Future<void> write({required String key, required String value}) async {
    if (writeStarted != null && !writeStarted!.isCompleted) {
      writeStarted!.complete();
    }
    if (writeGate != null) {
      await writeGate!.future;
    }
    if (failOnWrite) {
      throw const SecureStorageException('Simulated storage write failure');
    }
    storage[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    storage.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    storage.clear();
  }

  @override
  Future<bool> containsKey({required String key}) async {
    return storage.containsKey(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userAId = '11111111-aaaa-1111-aaaa-111111111111';
  const userBId = '22222222-bbbb-2222-bbbb-222222222222';

  final fixedNow = DateTime(2026, 11, 10, 12, 0, 0);
  DateTime currentTestClock = fixedNow;
  DateTime getClock() => currentTestClock;

  late TestSecureStorageDriver driver;
  late SecureSubscriptionStorage secureStorage;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    currentTestClock = fixedNow;
    driver = TestSecureStorageDriver();
    secureStorage = SecureSubscriptionStorage(driver: driver);
    SubscriptionController.resetForTesting(
      userId: userAId,
      secureStorage: secureStorage,
      clock: getClock,
    );
    SubscriptionController.instance.onUserLoggedOut();
  });

  group('SEC04-STEP-02: Premium Entitlement Expiration Handling', () {
    test('1. Expiration timestamp in the past transitions entitlement to expired', () async {
      final pastDate = fixedNow.subtract(const Duration(days: 1));
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Monthly Premium',
        renewalDate: pastDate,
        updatedAt: fixedNow.subtract(const Duration(days: 31)),
      );

      // Seed storage with past expiration
      await secureStorage.writeEntitlement(userAId, entitlement);

      // Authenticate user
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // Must not remain active
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.expired));
      expect(SubscriptionController.instance.status, equals(SubscriptionStatus.inPreview));
      expect(SubscriptionController.instance.renewalDate, equals(pastDate));

      // Verify that expired state was persisted to secure storage
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.expired));
      expect(stored.status, equals(SubscriptionStatus.inPreview));
    });

    test('2. Timestamp exactly equal to current evaluation time is evaluated as expired (boundary test)', () async {
      // Expiration boundary: now == renewalDate
      final exactBoundary = fixedNow;
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Yearly Premium',
        renewalDate: exactBoundary,
        updatedAt: fixedNow.subtract(const Duration(days: 365)),
      );

      expect(entitlement.isExpired(fixedNow), isTrue,
          reason: 'now == renewalDate must be evaluated as expired (validity period elapsed)');

      await secureStorage.writeEntitlement(userAId, entitlement);
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.expired));
    });

    test('3. Timestamp in the future remains active premium', () async {
      final futureDate = fixedNow.add(const Duration(days: 30));
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Monthly Premium',
        renewalDate: futureDate,
        updatedAt: fixedNow,
      );

      expect(entitlement.isExpired(fixedNow), isFalse);

      await secureStorage.writeEntitlement(userAId, entitlement);
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.status, equals(SubscriptionStatus.active));
      expect(SubscriptionController.instance.renewalDate, equals(futureDate));
    });

    test('4. Missing expiration metadata does not invent a synthetic duration', () async {
      // Premium entitlement without renewalDate
      final entitlementWithoutRenewal = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Lifetime Special',
        renewalDate: null,
        updatedAt: fixedNow,
      );

      // Conforms to product model: does not invent duration, does not expire
      expect(entitlementWithoutRenewal.isExpired(fixedNow), isFalse);

      await secureStorage.writeEntitlement(userAId, entitlementWithoutRenewal);
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.renewalDate, isNull);

      // Free preview with missing renewal date
      final freeEntitlement = UserEntitlement.initialFree(userAId);
      expect(freeEntitlement.isExpired(fixedNow), isFalse);
      expect(freeEntitlement.isPremium, isFalse);
    });

    test('5. Invalid or malformed expiration metadata fails closed as expired', () {
      // Non-positive timestamp: renewalDateMs <= 0
      final nonPositiveMap = {
        'userId': userAId,
        'tier': 'premium',
        'status': 'active',
        'planName': 'Corrupted Plan',
        'renewalDateMs': 0,
        'updatedAtMs': fixedNow.millisecondsSinceEpoch,
      };
      final nonPositiveEntitlement = UserEntitlement.fromMap(nonPositiveMap);
      expect(nonPositiveEntitlement.tier, equals(SubscriptionTier.expired));
      expect(nonPositiveEntitlement.isPremium, isFalse);
      expect(nonPositiveEntitlement.isExpired(fixedNow), isTrue);

      // Negative timestamp
      final negativeMap = {
        'userId': userAId,
        'tier': 'premium',
        'status': 'active',
        'renewalDateMs': -1000,
        'updatedAtMs': fixedNow.millisecondsSinceEpoch,
      };
      final negativeEntitlement = UserEntitlement.fromMap(negativeMap);
      expect(negativeEntitlement.tier, equals(SubscriptionTier.expired));
      expect(negativeEntitlement.isPremium, isFalse);

      // Malformed non-integer type
      final malformedMap = {
        'userId': userAId,
        'tier': 'premium',
        'status': 'active',
        'renewalDateMs': 'not-an-integer-epoch',
        'updatedAtMs': fixedNow.millisecondsSinceEpoch,
      };
      final malformedEntitlement = UserEntitlement.fromMap(malformedMap);
      expect(malformedEntitlement.tier, equals(SubscriptionTier.expired));
      expect(malformedEntitlement.isPremium, isFalse);
      expect(malformedEntitlement.isExpired(fixedNow), isTrue);
    });

    test('6. Storage read failure during expiration evaluation fails closed to free preview', () async {
      driver.failOnRead = true;

      await SubscriptionController.instance.onUserAuthenticated(userAId);

      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.status, equals(SubscriptionStatus.inPreview));
    });

    test('7. Storage write failure during expiration transition retains expired state in memory', () async {
      final pastDate = fixedNow.subtract(const Duration(days: 10));
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Monthly Premium',
        renewalDate: pastDate,
        updatedAt: fixedNow.subtract(const Duration(days: 40)),
      );

      // Successfully write active state initially
      await secureStorage.writeEntitlement(userAId, entitlement);

      // Inject write failure before authentication triggers expiration persistence
      driver.failOnWrite = true;

      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // In-memory state MUST remain expired and NEVER revert to active premium
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.expired));
      expect(SubscriptionController.instance.status, equals(SubscriptionStatus.inPreview));
    });

    test('8. Expiration evaluation during session restoration and restorePurchases()', () async {
      final pastDate = fixedNow.subtract(const Duration(hours: 2));
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Monthly Premium',
        renewalDate: pastDate,
        updatedAt: fixedNow.subtract(const Duration(days: 30)),
      );

      await secureStorage.writeEntitlement(userAId, entitlement);

      // Pre-seed FakeAuthRepository session data in SharedPreferences
      final user = UserProfile.empty().copyWith(id: userAId, email: 'user@nuroved.com');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('nuroved_fake_session_token', 'valid-fake-token');
      await prefs.setString('nuroved_fake_session_user', jsonEncode(user.toMap()));

      // Simulate AuthController restoreSession
      final fakeAuth = FakeAuthRepository();
      final authController = AuthController(authRepository: fakeAuth);

      final restored = await authController.restoreSession();
      expect(restored, isTrue);

      // Allow async onUserAuthenticated triggered by AuthController to finish
      await Future.delayed(const Duration(milliseconds: 10));

      // Entitlement must evaluate as expired upon restoration
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.expired));

      // Attempting restorePurchases() on expired subscription must fail
      final restoreResult = await SubscriptionController.instance.restorePurchases();
      expect(restoreResult, isFalse);
      expect(SubscriptionController.instance.isPremiumActive, isFalse);

      authController.dispose();
      fakeAuth.dispose();
    });

    test('9. Account switching while expiration evaluation is pending discards stale evaluation', () async {
      final pastDate = fixedNow.subtract(const Duration(days: 5));
      final entitlementA = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Expired User A Plan',
        renewalDate: pastDate,
        updatedAt: fixedNow.subtract(const Duration(days: 35)),
      );
      await secureStorage.writeEntitlement(userAId, entitlementA);

      final futureDate = fixedNow.add(const Duration(days: 60));
      final entitlementB = UserEntitlement(
        userId: userBId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Active User B Plan',
        renewalDate: futureDate,
        updatedAt: fixedNow,
      );
      await secureStorage.writeEntitlement(userBId, entitlementB);

      // Add delay to User A read
      driver.readDelay = const Duration(milliseconds: 50);

      // Start loading User A
      final switchA = SubscriptionController.instance.onUserAuthenticated(userAId);

      // Immediately switch to User B before User A's read completes
      driver.readDelay = Duration.zero;
      final switchB = SubscriptionController.instance.onUserAuthenticated(userBId);

      await Future.wait([switchA, switchB]);

      // Active state must be User B's active premium, not User A's expired plan
      expect(SubscriptionController.instance.activeUserId, equals(userBId));
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.renewalDate, equals(futureDate));
    });

    test('10. Device clock rollback limitation is acknowledged and documented', () {
      final futureExpiry = fixedNow.add(const Duration(days: 10));
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        renewalDate: futureExpiry,
        updatedAt: fixedNow,
      );

      // Under normal time, subscription is active
      expect(entitlement.isExpired(fixedNow), isFalse);

      // At normal expiration, subscription expires
      final afterExpiry = fixedNow.add(const Duration(days: 11));
      expect(entitlement.isExpired(afterExpiry), isTrue);

      // If client rolls device clock backward to 2025, local check cannot detect server truth
      final rolledBackClock = DateTime(2025, 1, 1);
      expect(entitlement.isExpired(rolledBackClock), isFalse,
          reason: 'Acknowledged architectural limitation: Client-side clock checks are inherently vulnerable to device clock rollback without server validation (SEC04-F05/F06).');
    });

    test('11. Dynamic clock advancement triggers real-time expiration via getters and evaluateExpiration()', () async {
      final expiry = fixedNow.add(const Duration(hours: 1));
      final entitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'One Hour Plan',
        renewalDate: expiry,
        updatedAt: fixedNow,
      );

      await secureStorage.writeEntitlement(userAId, entitlement);
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));

      // Advance clock past expiration
      currentTestClock = expiry.add(const Duration(minutes: 1));

      // Synchronous getters must immediately reflect expired state without waiting for async storage
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.expired));
      expect(SubscriptionController.instance.status, equals(SubscriptionStatus.inPreview));

      // evaluateExpiration() explicitly persists transition
      await SubscriptionController.instance.evaluateExpiration();
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored!.tier, equals(SubscriptionTier.expired));
    });
  });

  group('SEC04-STEP-02-R1: Generation-Safe Subscription Mutation (SEC04-ADV-01)', () {
    test('12. In-flight expiration evaluation is invalidated by newer setSubscription mutation (Completer-controlled)', () async {
      // 1. Setup User A with expired entitlement in storage and in-memory active state
      final pastExpiry = fixedNow.subtract(const Duration(days: 2));
      final expiredEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Old Expired Plan',
        renewalDate: pastExpiry,
        updatedAt: fixedNow.subtract(const Duration(days: 30)),
      );
      await secureStorage.writeEntitlement(userAId, expiredEntitlement);

      SubscriptionController.resetForTesting(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Old Expired Plan',
        renewalDate: pastExpiry,
        secureStorage: secureStorage,
        clock: getClock,
      );
      await Future.delayed(const Duration(milliseconds: 10));

      // Arm read gate so evaluateExpiration pauses while reading from secure storage
      final readGate = Completer<void>();
      driver.readGate = readGate;

      // 2. Start evaluateExpiration() - halts on readGate
      final evalFuture = SubscriptionController.instance.evaluateExpiration();

      // 3. While evaluateExpiration is paused, user purchases/sets newer valid subscription
      driver.readGate = null; // Unblock driver for setSubscription
      final futureExpiry = fixedNow.add(const Duration(days: 365));
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'New Annual Plan',
        renewalDate: futureExpiry,
      );

      // Verify immediate state after mutation
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.renewalDate, equals(futureExpiry));

      // 4. Release the old expiration operation
      readGate.complete();
      await evalFuture;

      // 5. Verify the newer entitlement remains active and was NOT overwritten by the old evaluation
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.renewalDate, equals(futureExpiry));

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('New Annual Plan'));
      expect(stored.renewalDate, equals(futureExpiry));
    });

    test('13. In-flight authentication expiration read is discarded if superseded by newer setSubscription', () async {
      final pastExpiry = fixedNow.subtract(const Duration(days: 1));
      final expiredEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Expired Plan',
        renewalDate: pastExpiry,
        updatedAt: fixedNow.subtract(const Duration(days: 30)),
      );
      await secureStorage.writeEntitlement(userAId, expiredEntitlement);

      // Arm readGate so when onUserAuthenticated tries to read the expired entitlement, it pauses
      final readGate = Completer<void>();
      driver.readGate = readGate;

      final authFuture = SubscriptionController.instance.onUserAuthenticated(userAId);
      await Future.delayed(Duration.zero);

      // 2. While read is paused, user renews subscription
      final futureExpiry = fixedNow.add(const Duration(days: 30));
      driver.readGate = null; // Unblock driver for setSubscription
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Fresh Monthly Plan',
        renewalDate: futureExpiry,
      );

      // 3. Release the old read
      readGate.complete();
      await authFuture;

      // 4. In-memory and storage MUST remain the newer Fresh Monthly Plan
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.renewalDate, equals(futureExpiry));

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('Fresh Monthly Plan'));
      expect(stored.renewalDate, equals(futureExpiry));
    });

    test('14. Stale operation cannot affect User B after account switching', () async {
      final pastExpiry = fixedNow.subtract(const Duration(days: 1));
      final entitlementA = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'User A Expired',
        renewalDate: pastExpiry,
        updatedAt: fixedNow.subtract(const Duration(days: 30)),
      );
      await secureStorage.writeEntitlement(userAId, entitlementA);

      // Pause User A's storage read
      final readGate = Completer<void>();
      driver.readGate = readGate;

      final authAFuture = SubscriptionController.instance.onUserAuthenticated(userAId);
      await Future.delayed(Duration.zero);

      // Switch to User B
      driver.readGate = null;
      await SubscriptionController.instance.onUserAuthenticated(userBId);
      final futureExpiry = fixedNow.add(const Duration(days: 60));
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'User B Premium',
        renewalDate: futureExpiry,
      );

      expect(SubscriptionController.instance.activeUserId, equals(userBId));
      expect(SubscriptionController.instance.isPremiumActive, isTrue);

      // Complete User A's stale read
      readGate.complete();
      await authAFuture;

      // User B must be completely unaffected
      expect(SubscriptionController.instance.activeUserId, equals(userBId));
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.renewalDate, equals(futureExpiry));
    });

    test('15. Storage write failure in setSubscription fails closed without corrupting state', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);
      driver.failOnWrite = true;

      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Should Fail',
        renewalDate: fixedNow.add(const Duration(days: 30)),
      );

      // Fails closed to free preview
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.status, equals(SubscriptionStatus.inPreview));
      expect(SubscriptionController.instance.activePlanName, isNull);
      expect(SubscriptionController.instance.renewalDate, isNull);
    });
  });

  group('SEC04-STEP-02-R2: Persistent Entitlement Write Race Remediation', () {
    test('16. Test A: Stale expiration write versus new subscription', () async {
      final pastExpiry = fixedNow.subtract(const Duration(days: 2));
      final expiredEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Old Expiring Plan',
        renewalDate: pastExpiry,
        updatedAt: fixedNow.subtract(const Duration(days: 30)),
      );
      await secureStorage.writeEntitlement(userAId, expiredEntitlement);

      SubscriptionController.resetForTesting(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Old Expiring Plan',
        renewalDate: pastExpiry,
        secureStorage: secureStorage,
        clock: getClock,
      );
      await Future.delayed(const Duration(milliseconds: 10));

      final writeStarted = Completer<void>();
      final writeGate = Completer<void>();
      driver.writeStarted = writeStarted;
      driver.writeGate = writeGate;

      // 1. Start expiration persistence operation for User A
      final expireFuture = SubscriptionController.instance.evaluateExpiration();

      // 2. Pause its storage write after it has entered the driver
      await writeStarted.future;

      // Unhook writeStarted and writeGate so subsequent writes are not blocked
      driver.writeStarted = null;
      driver.writeGate = null;

      // 3. Call setSubscription() with newer future-dated premium entitlement for User A
      final futureExpiry = fixedNow.add(const Duration(days: 365));
      final subFuture = SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'New Annual Plan',
        renewalDate: futureExpiry,
      );

      // 4. Release the old write
      writeGate.complete();

      // 5. Wait for both operations to finish
      await Future.wait([expireFuture, subFuture]);

      // 6. Read secure storage directly
      final stored = await secureStorage.readEntitlement(userAId);

      // 7. Assert stored entitlement is the newer premium plan with correct future expiration
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('New Annual Plan'));
      expect(stored.renewalDate, equals(futureExpiry));
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
    });

    test('17. Test B: Read-back mismatch must not delete newer entitlement', () async {
      final pastExpiry = fixedNow.subtract(const Duration(days: 10));
      final oldEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.expired,
        status: SubscriptionStatus.inPreview,
        planName: 'Old Plan',
        renewalDate: pastExpiry,
        updatedAt: fixedNow.subtract(const Duration(days: 5)),
      );

      final futureExpiry = fixedNow.add(const Duration(days: 365));
      final newerEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Newer Valid Plan',
        renewalDate: futureExpiry,
        updatedAt: fixedNow,
      );

      // 1. Arm readGate so the old write pauses during read-back verification (after driver.write)
      final readGate = Completer<void>();
      driver.readGate = readGate;

      // Start an older write directly to secure storage
      final oldWriteFuture = secureStorage.writeEntitlement(userAId, oldEntitlement);
      await Future.delayed(Duration.zero);

      // 2. While old write is paused awaiting read-back, simulate concurrent write of newer valid entitlement
      driver.readGate = null;
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode(newerEntitlement.toMap()),
      );

      // 3. Resume the old write operation, triggering read-back mismatch
      readGate.complete();

      // The old write experiences read-back mismatch and throws SecureStorageException
      expect(oldWriteFuture, throwsA(isA<SecureStorageException>()));

      // 4. Verify that mismatch cleanup from the older operation did NOT delete the newer valid entitlement
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('Newer Valid Plan'));
      expect(stored.renewalDate, equals(futureExpiry));
    });

    test('18. Test C: Stale queued operation is skipped without touching storage', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // 1. Occupy the write queue with a paused initial write
      final blockerStarted = Completer<void>();
      final blockerGate = Completer<void>();
      driver.writeStarted = blockerStarted;
      driver.writeGate = blockerGate;

      final blockerFuture = SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.free,
        planName: 'Initial Blocker',
        source: EntitlementSource.developmentQa,
      );
      await blockerStarted.future;
      driver.writeStarted = null;
      driver.writeGate = null;

      // 2. Queue an expiration write while blocker is occupying the driver
      final pastExpiry = fixedNow.subtract(const Duration(days: 1));
      final expiredEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Expired In Queue',
        renewalDate: pastExpiry,
        updatedAt: fixedNow.subtract(const Duration(days: 30)),
      );
      final currentGen = SubscriptionController.instance.loadGeneration;
      final expireFuture = SubscriptionController.instance.persistExpiredEntitlementForTesting(
        userAId,
        expiredEntitlement,
        currentGen,
      );

      // 3. Supersede it with a newer subscription mutation before the old operation reaches driver
      final futureExpiry = fixedNow.add(const Duration(days: 365));
      final newSubFuture = SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Superseding Premium Plan',
        renewalDate: futureExpiry,
      );

      // 4. Release the blocker write
      blockerGate.complete();

      // Wait for all queued operations
      await Future.wait([blockerFuture, expireFuture, newSubFuture]);

      // 5. Verify final stored entitlement is the newer subscription
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('Superseding Premium Plan'));
      expect(stored.renewalDate, equals(futureExpiry));
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
    });

    test('19. Test D: Queue recovery after write failure', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // 1. Cause storage write to fail
      driver.failOnWrite = true;

      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Failed Plan',
        renewalDate: fixedNow.add(const Duration(days: 30)),
      );

      // Verify fail-closed in memory
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));

      // 2. Perform a subsequent valid subscription mutation
      driver.failOnWrite = false;
      final futureExpiry = fixedNow.add(const Duration(days: 90));
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Recovered Plan',
        renewalDate: futureExpiry,
      );

      // 3. Verify the queue continues working and newer write succeeds
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.activePlanName, equals('Recovered Plan'));
      expect(SubscriptionController.instance.renewalDate, equals(futureExpiry));

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('Recovered Plan'));
      expect(stored.renewalDate, equals(futureExpiry));
    });

    test('20. Test E: User isolation across independent per-user write queues', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // 1. Start a pending write for User A paused in driver
      final writeAStarted = Completer<void>();
      final writeAGate = Completer<void>();
      driver.writeStarted = writeAStarted;
      driver.writeGate = writeAGate;

      final writeAFuture = SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'User A Pending Plan',
        renewalDate: fixedNow.add(const Duration(days: 30)),
      );

      // Wait until User A's write enters driver and pauses
      await writeAStarted.future;
      driver.writeStarted = null;
      driver.writeGate = null; // Do NOT block User B's write

      // 2. Switch to User B
      await SubscriptionController.instance.onUserAuthenticated(userBId);
      expect(SubscriptionController.instance.activeUserId, equals(userBId));

      // 3. Perform a valid entitlement write for User B
      final futureBExpiry = fixedNow.add(const Duration(days: 180));
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'User B Immediate Plan',
        renewalDate: futureBExpiry,
      );

      // User B write completed immediately!
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.activePlanName, equals('User B Immediate Plan'));

      final storedB = await secureStorage.readEntitlement(userBId);
      expect(storedB, isNotNull);
      expect(storedB!.tier, equals(SubscriptionTier.premium));
      expect(storedB.planName, equals('User B Immediate Plan'));
      expect(storedB.renewalDate, equals(futureBExpiry));

      // 4. Complete User A's pending operation
      writeAGate.complete();
      await writeAFuture;

      // 5. Verify neither user's storage entry is corrupted
      final finalStoredB = await secureStorage.readEntitlement(userBId);
      expect(finalStoredB!.planName, equals('User B Immediate Plan'));
      expect(finalStoredB.renewalDate, equals(futureBExpiry));

      final finalStoredA = await secureStorage.readEntitlement(userAId);
      expect(finalStoredA, isNotNull);
      expect(finalStoredA!.userId, equals(userAId));
      expect(finalStoredA.planName, equals('User A Pending Plan'));

      // In-memory active user remains User B
      expect(SubscriptionController.instance.activeUserId, equals(userBId));
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
    });
  });

  group('SEC04-STEP-03-R1: Trusted Billing Mutation Boundary', () {
    test('21. Calling public mutation API with EntitlementSource.verifiedBilling cannot grant premium without genuine authorization', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // Caller attempts to elevate by simply specifying EntitlementSource.verifiedBilling
      final result = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'Attacker Billing Plan',
        source: EntitlementSource.verifiedBilling,
      );

      expect(result, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.activePlanName, isNull);

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });

    test('22. Verified billing source cannot elevate even if an invalid or mismatched token is presented', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      final devToken = SubscriptionController.createDevelopmentQaToken();
      expect(devToken, isNotNull);

      // Presenting a developmentQa token with source verifiedBilling must be rejected
      final result = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'Forged Billing Plan',
        source: EntitlementSource.verifiedBilling,
        authorityToken: devToken,
      );

      expect(result, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.isPremiumActive, isFalse);

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });

    test('23. Ordinary/unverified caller cannot grant premium entitlement', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // Default source is EntitlementSource.unverified
      final result = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'Hacked Plan',
      );

      expect(result, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.activePlanName, isNull);

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });

    test('24. Unauthorized mutation leaves existing entitlement and storage completely untouched', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // 1. Establish valid entitlement via development QA authority
      final validExpiry = fixedNow.add(const Duration(days: 30));
      final initResult = await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Legitimate Plan',
        renewalDate: validExpiry,
      );
      expect(initResult, isTrue);
      expect(SubscriptionController.instance.isPremiumActive, isTrue);

      // 2. Unverified caller attempts to alter plan/renewal
      final unverifiedResult = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'Attacker Plan',
        renewalDate: fixedNow.add(const Duration(days: 999)),
        source: EntitlementSource.unverified,
      );
      expect(unverifiedResult, isFalse);

      // 3. VerifiedBilling caller without valid token attempts to alter plan/renewal
      final billingResult = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'Attacker Billing Bypass Plan',
        renewalDate: fixedNow.add(const Duration(days: 999)),
        source: EntitlementSource.verifiedBilling,
      );
      expect(billingResult, isFalse);

      // In-memory state remains completely untouched
      expect(SubscriptionController.instance.isPremiumActive, isTrue);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.premium));
      expect(SubscriptionController.instance.activePlanName, equals('Legitimate Plan'));
      expect(SubscriptionController.instance.renewalDate, equals(validExpiry));

      // Storage remains completely untouched
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.planName, equals('Legitimate Plan'));
      expect(stored.renewalDate, equals(validExpiry));

      // 4. System source also cannot grant premium
      final systemResult = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'System Upgrade Plan',
        source: EntitlementSource.system,
      );
      expect(systemResult, isFalse);
      expect(SubscriptionController.instance.activePlanName, equals('Legitimate Plan'));
    });

    test('25. Development QA authority is strictly rejected in release mode', () async {
      // Configure controller with release mode enabled
      SubscriptionController.resetForTesting(
        userId: userAId,
        tier: SubscriptionTier.free,
        status: SubscriptionStatus.inPreview,
        secureStorage: secureStorage,
        clock: getClock,
        isReleaseMode: () => true,
      );

      // Factory refuses to issue a token in release mode
      final token = SubscriptionController.createDevelopmentQaToken();
      expect(token, isNull);

      final result = await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Release QA Attempt',
        renewalDate: fixedNow.add(const Duration(days: 365)),
      );

      expect(result, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.activePlanName, isNull);

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });

    test('26. System source can demote to free but cannot elevate to premium', () async {
      await SubscriptionController.instance.onUserAuthenticated(userAId);

      // Grant premium via QA
      await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Temporary Premium',
        renewalDate: fixedNow.add(const Duration(days: 30)),
      );
      expect(SubscriptionController.instance.isPremiumActive, isTrue);

      // Reset to free uses EntitlementSource.system
      await SubscriptionController.instance.resetToFree();
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));

      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.free));

      // System source trying to grant premium must fail
      final reElevate = await SubscriptionController.instance.setSubscription(
        tier: SubscriptionTier.premium,
        planName: 'System Rogue Upgrade',
        source: EntitlementSource.system,
      );
      expect(reElevate, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
    });

    test('27. Unauthenticated caller cannot mutate subscription', () async {
      SubscriptionController.instance.onUserLoggedOut();

      final result = await SubscriptionController.instance.setSubscriptionForTesting(
        tier: SubscriptionTier.premium,
      );

      expect(result, isFalse);
      expect(SubscriptionController.instance.tier, equals(SubscriptionTier.free));
      expect(SubscriptionController.instance.isPremiumActive, isFalse);
    });
  });

  group('SEC04-FINAL-01: Entitlement Mismatch Predicate Hardening', () {
    test('28. Newer premium entitlement survives an older transaction mismatch cleanup', () async {
      final tOld = fixedNow.subtract(const Duration(days: 5));
      final tNew = fixedNow;

      final oldEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.expired,
        status: SubscriptionStatus.inPreview,
        planName: 'Old Expired Plan',
        renewalDate: fixedNow.subtract(const Duration(days: 10)),
        updatedAt: tOld,
      );

      final newerEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Newer Valid Plan',
        renewalDate: fixedNow.add(const Duration(days: 365)),
        updatedAt: tNew,
      );

      final readGate = Completer<void>();
      driver.readGate = readGate;

      final oldWriteFuture = secureStorage.writeEntitlement(userAId, oldEntitlement);
      await Future.delayed(Duration.zero);

      // Simulate newer write entering storage while old write is paused
      driver.readGate = null;
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode(newerEntitlement.toMap()),
      );

      readGate.complete();
      await expectLater(oldWriteFuture, throwsA(isA<SecureStorageException>()));

      // Assert newer premium is preserved
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.premium));
      expect(stored.planName, equals('Newer Valid Plan'));
      expect(stored.updatedAt.millisecondsSinceEpoch, equals(tNew.millisecondsSinceEpoch));
    });

    test('29. Older premium entitlement is NOT preserved solely because it is premium', () async {
      final tOld = fixedNow.subtract(const Duration(days: 5));
      final tNew = fixedNow;

      final oldPremium = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Stale Premium Plan',
        renewalDate: fixedNow.add(const Duration(days: 100)),
        updatedAt: tOld,
      );

      final newDowngrade = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.free,
        status: SubscriptionStatus.inPreview,
        planName: null,
        renewalDate: null,
        updatedAt: tNew,
      );

      // Put old premium in driver
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode(oldPremium.toMap()),
      );

      // Arm readGate so newDowngrade pauses during read-back
      final readGate = Completer<void>();
      driver.readGate = readGate;

      final downgradeFuture = secureStorage.writeEntitlement(userAId, newDowngrade);
      await Future.delayed(Duration.zero);

      // While paused, simulate storage glitch/overwrite leaving old premium in place
      driver.readGate = null;
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode(oldPremium.toMap()),
      );

      readGate.complete();
      await expectLater(downgradeFuture, throwsA(isA<SecureStorageException>()));

      // Assert older premium was NOT preserved! Key was deleted, failing closed to free preview.
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });

    test('30. Newer free/downgraded entitlement is preserved', () async {
      final tOld = fixedNow.subtract(const Duration(days: 5));
      final tNew = fixedNow;

      final oldPremium = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Old Premium',
        renewalDate: fixedNow.add(const Duration(days: 100)),
        updatedAt: tOld,
      );

      final newerFree = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.free,
        status: SubscriptionStatus.inPreview,
        planName: null,
        renewalDate: null,
        updatedAt: tNew,
      );

      final readGate = Completer<void>();
      driver.readGate = readGate;

      final oldWriteFuture = secureStorage.writeEntitlement(userAId, oldPremium);
      await Future.delayed(Duration.zero);

      // Newer free write arrives and occupies storage
      driver.readGate = null;
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode(newerFree.toMap()),
      );

      readGate.complete();
      await expectLater(oldWriteFuture, throwsA(isA<SecureStorageException>()));

      // Assert newer free entitlement is preserved!
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNotNull);
      expect(stored!.tier, equals(SubscriptionTier.free));
      expect(stored.updatedAt.millisecondsSinceEpoch, equals(tNew.millisecondsSinceEpoch));
    });

    test('31. Equal timestamp behavior is deterministic and safe (deletes and fails closed)', () async {
      final tSame = fixedNow;

      final conflictingPremium = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.premium,
        status: SubscriptionStatus.active,
        planName: 'Conflicting Premium',
        renewalDate: fixedNow.add(const Duration(days: 30)),
        updatedAt: tSame,
      );

      final conflictingFree = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.free,
        status: SubscriptionStatus.inPreview,
        planName: null,
        renewalDate: null,
        updatedAt: tSame,
      );

      final readGate = Completer<void>();
      driver.readGate = readGate;

      final writeFuture = secureStorage.writeEntitlement(userAId, conflictingFree);
      await Future.delayed(Duration.zero);

      // Storage holds conflicting premium with identical millisecond timestamp
      driver.readGate = null;
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode(conflictingPremium.toMap()),
      );

      readGate.complete();
      await expectLater(writeFuture, throwsA(isA<SecureStorageException>()));

      // Assert equal timestamp conflict is purged, failing closed safely
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });

    test('32. Malformed timestamp metadata in stored mismatch fails closed and is purged', () async {
      final validEntitlement = UserEntitlement(
        userId: userAId,
        tier: SubscriptionTier.free,
        status: SubscriptionStatus.inPreview,
        updatedAt: fixedNow,
      );

      final readGate = Completer<void>();
      driver.readGate = readGate;

      final writeFuture = secureStorage.writeEntitlement(userAId, validEntitlement);
      await Future.delayed(Duration.zero);

      // Inject corrupted payload with non-integer updatedAtMs
      driver.readGate = null;
      await driver.write(
        key: SecureSubscriptionStorage.entitlementKey(userAId),
        value: jsonEncode({
          'userId': userAId,
          'tier': 'premium',
          'status': 'active',
          'updatedAtMs': 'not_an_int',
        }),
      );

      readGate.complete();
      await expectLater(writeFuture, throwsA(isA<SecureStorageException>()));

      // Corrupted data must be purged
      final stored = await secureStorage.readEntitlement(userAId);
      expect(stored, isNull);
    });
  });
}
