import 'dart:async';
import 'package:flutter/foundation.dart';

import '../../../core/services/storage/secure_subscription_storage.dart';
import '../../../core/utils/app_logger.dart';

export '../../../core/services/storage/secure_subscription_storage.dart'
    show SubscriptionTier, SubscriptionStatus, UserEntitlement, InMemorySecureStorageDriver;

/// Represents the authoritative origin of an entitlement mutation.
///
/// SEC04-STEP-03 establishes that arbitrary application or UI code cannot
/// elevate privileges to [SubscriptionTier.premium].
enum EntitlementSource {
  /// Unverified origin (e.g. general UI code, third-party libraries).
  ///
  /// Strictly prohibited from granting [SubscriptionTier.premium].
  unverified,

  /// Internal system lifecycle transition (e.g. demotion to free, expiration).
  ///
  /// Permitted to transition to [SubscriptionTier.free] or [SubscriptionTier.expired].
  system,

  /// Hermetic development and automated QA testing.
  ///
  /// Strictly rejected in release mode ([kReleaseMode]).
  developmentQa,

  /// Cryptographically verified store receipt / backend billing verification.
  ///
  /// Architectural placeholder for future milestone when IAP SDK & server verification are introduced.
  verifiedBilling,
}

/// An unforgeable capability token required to authorize premium entitlement elevation.
///
/// Under SEC04-STEP-03-R1, public enum values like [EntitlementSource.verifiedBilling]
/// cannot elevate privileges on their own. Premium elevation strictly requires
/// a valid [EntitlementMutationToken].
///
/// Ordinary application and UI code cannot construct, implement, or forge this token.
/// In production, genuine tokens will be issued exclusively by a trusted backend billing
/// verification bridge. For hermetic automated testing, a token can only be obtained
/// via [@visibleForTesting] test harness methods, which are strictly invalidated in release builds.
final class EntitlementMutationToken {
  /// The verified origin of this mutation capability.
  final EntitlementSource source;

  final String _description;

  // Private generative constructor: impossible to invoke outside subscription_controller.dart.
  const EntitlementMutationToken._({
    required this.source,
    required String description,
  }) : _description = description;

  @override
  String toString() =>
      'EntitlementMutationToken(source: $source, description: $_description)';
}

/// Central controller managing user-scoped subscription state, entitlement checks,
/// and secure store verification in a clean, observable pattern.
///
/// Complies with SEC04-STEP-01, SEC04-STEP-02, SEC04-STEP-03, & SEC04-STEP-03-R1:
/// - User-scoped encrypted persistence using [SecureSubscriptionStorage].
/// - Zero leakage of entitlement state across logout or account switching.
/// - Generational race condition defense against delayed asynchronous reads and mutations.
/// - Serialized write queue preventing concurrent out-of-order storage writes.
/// - Automatic legacy plaintext [SharedPreferences] cleanup without migration.
/// - Fail-closed error handling.
/// - Entitlement Mutation Authority: Ordinary application code cannot grant premium,
///   and passing [EntitlementSource.verifiedBilling] without an unforgeable
///   [EntitlementMutationToken] is strictly rejected.
///
/// Architectural Authority Limitation:
/// Local storage and [SubscriptionController] provide secure client-side caching
/// and session isolation, but do NOT constitute authoritative server verification.
/// In production, genuine entitlement authority will derive from verified store
/// receipts (StoreKit / Google Play Billing) validated by backend infrastructure.
class SubscriptionController extends ChangeNotifier {
  static final SubscriptionController _instance =
      SubscriptionController._internal();
  factory SubscriptionController() => _instance;
  static SubscriptionController get instance => _instance;

  SecureSubscriptionStorage _secureStorage;
  DateTime Function() _clock = DateTime.now;
  bool Function() _isReleaseMode = () => kReleaseMode;

  String? _activeUserId;
  SubscriptionTier _tier = SubscriptionTier.free;
  SubscriptionStatus _status = SubscriptionStatus.inPreview;
  String? _activePlanName;
  DateTime? _renewalDate;
  bool _isInitialized = false;

  /// Generation counter protecting against stale asynchronous storage reads and mutations
  int _loadGeneration = 0;

  /// Per-user FIFO serialization queue for storage write operations.
  final Map<String, Future<void>> _writeQueues = {};

  /// Enqueues a write operation for [userId] in a per-user sequential queue.
  ///
  /// Guarantees that write operations for the same user execute in FIFO order
  /// and never concurrently.
  /// Uses `.catchError((_) {})` on the predecessor Future so that a storage
  /// failure never poisons subsequent queued operations.
  Future<void> _enqueueWrite(
    String userId,
    Future<void> Function() action,
  ) {
    final cleanId = userId.trim();
    final prev = _writeQueues[cleanId] ?? Future.value();
    final completer = Completer<void>();

    final next = prev.catchError((_) {}).then((_) async {
      try {
        await action();
        if (!completer.isCompleted) completer.complete();
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });

    _writeQueues[cleanId] = next;

    next.whenComplete(() {
      if (_writeQueues[cleanId] == next) {
        _writeQueues.remove(cleanId);
      }
    });

    return completer.future;
  }

  SubscriptionController._internal({
    SecureSubscriptionStorage? secureStorage,
    DateTime Function()? clock,
  })  : _secureStorage = secureStorage ?? SecureSubscriptionStorage(),
        _clock = clock ?? DateTime.now {
    _initialize();
  }

  /// Initial startup routine: purges legacy unencrypted SharedPreferences keys
  /// and establishes fail-closed default state until a user is authenticated.
  Future<void> _initialize() async {
    try {
      await _secureStorage.cleanLegacySharedPreferences();
    } catch (e) {
      AppLogger.warning(
        '[SubscriptionController] Failed to purge legacy SharedPreferences',
        e,
      );
    } finally {
      _isInitialized = true;
      notifyListeners();
    }
  }

  /// Resets instance state for hermetic unit and widget testing.
  @visibleForTesting
  static void resetForTesting({
    SubscriptionTier tier = SubscriptionTier.free,
    SubscriptionStatus status = SubscriptionStatus.inPreview,
    String? planName,
    DateTime? renewalDate,
    String? userId,
    SecureSubscriptionStorage? secureStorage,
    DateTime Function()? clock,
    bool Function()? isReleaseMode,
  }) {
    _instance._clock = clock ?? DateTime.now;
    _instance._isReleaseMode = isReleaseMode ?? () => kReleaseMode;
    _instance._loadGeneration++;
    _instance._writeQueues.clear();
    final cleanUserId = userId ?? 'test_user';
    final testStorage = secureStorage ??
        SecureSubscriptionStorage(driver: InMemorySecureStorageDriver());
    _instance._secureStorage = testStorage;
    _instance._activeUserId = cleanUserId;
    _instance._tier = tier;
    _instance._status = status;
    _instance._activePlanName = planName;
    _instance._renewalDate = renewalDate;
    _instance._isInitialized = true;

    if (tier == SubscriptionTier.premium || tier == SubscriptionTier.expired) {
      testStorage.writeEntitlement(
        cleanUserId,
        UserEntitlement(
          userId: cleanUserId,
          tier: tier,
          status: status,
          planName: planName,
          renewalDate: renewalDate,
          updatedAt: _instance._clock(),
        ),
      );
    }

    _instance.notifyListeners();
  }

  /// Current generation counter exposed for hermetic concurrency testing.
  @visibleForTesting
  int get loadGeneration => _loadGeneration;

  /// Exposes expired entitlement persistence for testing queue ordering and staleness.
  @visibleForTesting
  Future<void> persistExpiredEntitlementForTesting(
    String userId,
    UserEntitlement entitlement,
    int generation,
  ) =>
      _persistExpiredEntitlement(userId, entitlement, generation);

  /// Factory available ONLY for automated unit and integration testing.
  ///
  /// Strictly rejected when running in release mode ([kReleaseMode]).
  @visibleForTesting
  static EntitlementMutationToken? createDevelopmentQaToken() {
    if (_instance._isReleaseMode()) {
      AppLogger.error(
        '[SubscriptionController] Cannot issue development QA token in release builds.',
      );
      return null;
    }
    return const EntitlementMutationToken._(
      source: EntitlementSource.developmentQa,
      description: 'Development QA Authorized Capability',
    );
  }

  /// Hermetic mutation method exposed strictly for test suites.
  ///
  /// Internally acquires a [createDevelopmentQaToken] and delegates to [setSubscription].
  /// Fails closed and returns `false` if invoked in release builds.
  @visibleForTesting
  Future<bool> setSubscriptionForTesting({
    required SubscriptionTier tier,
    String? planName,
    DateTime? renewalDate,
    EntitlementSource source = EntitlementSource.developmentQa,
  }) {
    final token = createDevelopmentQaToken();
    return setSubscription(
      tier: tier,
      planName: planName,
      renewalDate: renewalDate,
      source: source,
      authorityToken: token,
    );
  }

  /// Returns the current subscription tier, evaluating real-time expiration against the active clock.
  SubscriptionTier get tier {
    if (_tier == SubscriptionTier.premium && _isEntitlementExpired()) {
      return SubscriptionTier.expired;
    }
    return _tier;
  }

  /// Returns the current subscription status, reverting to inPreview if expired.
  SubscriptionStatus get status {
    if (_tier == SubscriptionTier.premium && _isEntitlementExpired()) {
      return SubscriptionStatus.inPreview;
    }
    return _status;
  }

  String? get activePlanName => _activePlanName;
  DateTime? get renewalDate => _renewalDate;
  bool get isInitialized => _isInitialized;
  String? get activeUserId => _activeUserId;

  /// Returns true if the currently authenticated user has an active, unexpired premium entitlement.
  bool get isPremiumActive {
    if (_tier != SubscriptionTier.premium) return false;
    if (_isEntitlementExpired()) return false;
    return true;
  }

  /// Internal check evaluating if the active renewal date has passed relative to [_clock].
  bool _isEntitlementExpired() {
    if (_tier == SubscriptionTier.expired) return true;
    if (_renewalDate == null) return false;
    return !_clock().isBefore(_renewalDate!); // now >= renewalDate
  }

  /// Called when a user authenticates or session restores.
  ///
  /// Immediately clears the previous user's cached in-memory state to prevent
  /// stale entitlement exposure, then securely loads the authenticated user's
  /// personal entitlement. Defends against asynchronous read races.
  Future<void> onUserAuthenticated(
    String userId, {
    bool forceReload = false,
  }) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty || cleanId == 'Not provided') {
      onUserLoggedOut();
      return;
    }

    if (_activeUserId == cleanId && _isInitialized && !forceReload) {
      return;
    }

    _loadGeneration++;
    final currentGen = _loadGeneration;

    // Immediately isolate in-memory state before initiating async storage read
    _activeUserId = cleanId;
    _tier = SubscriptionTier.free;
    _status = SubscriptionStatus.inPreview;
    _activePlanName = null;
    _renewalDate = null;
    _isInitialized = false;
    notifyListeners();

    try {
      final entitlement = await _secureStorage.readEntitlement(cleanId);

      // Verify that this load request was not superseded by a subsequent user switch or logout
      if (_loadGeneration != currentGen || _activeUserId != cleanId) {
        AppLogger.info(
          '[SubscriptionController] Discarded stale entitlement read for user: $cleanId',
        );
        return;
      }

      if (entitlement != null) {
        final now = _clock();
        if (entitlement.isExpired(now)) {
          _tier = SubscriptionTier.expired;
          _status = SubscriptionStatus.inPreview;
          _activePlanName = entitlement.planName;
          _renewalDate = entitlement.renewalDate;
          // Safely persist the expired transition
          await _persistExpiredEntitlement(cleanId, entitlement, currentGen);
        } else {
          _tier = entitlement.tier;
          _status = entitlement.status;
          _activePlanName = entitlement.planName;
          _renewalDate = entitlement.renewalDate;
        }
      } else {
        _tier = SubscriptionTier.free;
        _status = SubscriptionStatus.inPreview;
        _activePlanName = null;
        _renewalDate = null;
      }
    } catch (e, stack) {
      AppLogger.error(
        '[SubscriptionController] Failed to load entitlement for $cleanId. Failing closed.',
        e,
        stack,
      );
      if (_loadGeneration == currentGen && _activeUserId == cleanId) {
        _tier = SubscriptionTier.free;
        _status = SubscriptionStatus.inPreview;
        _activePlanName = null;
        _renewalDate = null;
      }
    } finally {
      if (_loadGeneration == currentGen && _activeUserId == cleanId) {
        _isInitialized = true;
        notifyListeners();
      }
    }
  }

  /// Safely persists the expired entitlement transition to secure storage for [userId].
  ///
  /// Enforces fail-closed semantics: if writing fails, in-memory state remains
  /// expired and NEVER reverts to active premium.
  ///
  /// Uses [_enqueueWrite] to ensure sequential, non-interleaved write transactions per user.
  Future<void> _persistExpiredEntitlement(
    String userId,
    UserEntitlement entitlement,
    int generation,
  ) async {
    if (_loadGeneration != generation || _activeUserId != userId) {
      AppLogger.info(
        '[SubscriptionController] Aborted expired entitlement persistence for $userId: stale generation $generation (current: $_loadGeneration)',
      );
      return;
    }

    final expired = entitlement.copyWith(
      tier: SubscriptionTier.expired,
      status: SubscriptionStatus.inPreview,
      updatedAt: _clock(),
    );

    return _enqueueWrite(userId, () async {
      // Pre-driver staleness check: operation may have become stale while waiting in queue
      if (_loadGeneration != generation || _activeUserId != userId) {
        AppLogger.info(
          '[SubscriptionController] Skipped stale expired entitlement persistence in queue for $userId: generation $generation superseded by $_loadGeneration',
        );
        return;
      }

      try {
        await _secureStorage.writeEntitlement(userId, expired);
        if (_loadGeneration != generation || _activeUserId != userId) {
          AppLogger.info(
            '[SubscriptionController] Discarded expired entitlement persistence result for $userId: generation changed during write',
          );
          return;
        }
      } catch (e) {
        AppLogger.warning(
          '[SubscriptionController] Failed to persist expired entitlement transition for $userId: $e',
        );
        // Fail closed: In-memory state remains expired only if this generation is still current
        if (_loadGeneration == generation && _activeUserId == userId) {
          _tier = SubscriptionTier.expired;
          _status = SubscriptionStatus.inPreview;
        }
      }
    });
  }

  /// Explicitly re-evaluates the active user's entitlement against the current clock
  /// and persists transition to expired if the boundary timestamp has elapsed.
  Future<void> evaluateExpiration() async {
    if (_activeUserId == null || _activeUserId!.isEmpty) return;
    if (_tier != SubscriptionTier.premium) return;

    if (_isEntitlementExpired()) {
      final currentGen = _loadGeneration;
      final userId = _activeUserId!;
      _tier = SubscriptionTier.expired;
      _status = SubscriptionStatus.inPreview;
      notifyListeners();

      try {
        final existing = await _secureStorage.readEntitlement(userId);
        if (_loadGeneration == currentGen &&
            _activeUserId == userId &&
            existing != null) {
          await _persistExpiredEntitlement(userId, existing, currentGen);
        }
      } catch (e) {
        AppLogger.warning(
          '[SubscriptionController] Error during evaluateExpiration persistence for $userId: $e',
        );
      }
    }
  }

  /// Resets in-memory premium state on user logout or session termination.
  ///
  /// Ensures no entitlement data leaks to the next session on shared devices.
  void onUserLoggedOut() {
    _loadGeneration++;
    _activeUserId = null;
    _tier = SubscriptionTier.free;
    _status = SubscriptionStatus.inPreview;
    _activePlanName = null;
    _renewalDate = null;
    _isInitialized = true;
    notifyListeners();
  }

  /// Sets or updates the subscription status for the active authenticated user.
  ///
  /// Complies with SEC04-STEP-03 & SEC04-STEP-03-R1 (Entitlement Mutation Authority Boundary):
  /// - Elevating to [SubscriptionTier.premium] strictly requires a valid [EntitlementMutationToken]
  ///   matching the specified [source].
  /// - An ordinary public enum value such as [EntitlementSource.verifiedBilling] cannot elevate
  ///   privileges without a valid, unforgeable capability token.
  /// - [EntitlementSource.developmentQa] tokens are strictly disabled in release mode ([kReleaseMode]).
  /// - System transitions ([EntitlementSource.system]) can demote to free or expired without a token.
  /// - Fails closed and returns `false` if unauthorized or if storage write fails.
  ///
  /// Uses [_enqueueWrite] to guarantee that write transactions for the same user
  /// execute sequentially and are never overwritten by older in-flight transactions.
  Future<bool> setSubscription({
    required SubscriptionTier tier,
    String? planName,
    DateTime? renewalDate,
    EntitlementSource source = EntitlementSource.unverified,
    EntitlementMutationToken? authorityToken,
  }) async {
    if (_activeUserId == null || _activeUserId!.isEmpty) {
      AppLogger.warning(
        '[SubscriptionController] Cannot set subscription without an active authenticated user.',
      );
      _tier = SubscriptionTier.free;
      _status = SubscriptionStatus.inPreview;
      notifyListeners();
      return false;
    }

    // SEC04-STEP-03-R1: Entitlement Mutation Authority Boundary
    if (tier == SubscriptionTier.premium) {
      if (authorityToken == null) {
        AppLogger.warning(
          '[SubscriptionController] Unauthorized mutation rejected: Premium elevation requires an EntitlementMutationToken. Source $source alone cannot authorize elevation.',
        );
        return false;
      }

      if (authorityToken.source != source) {
        AppLogger.warning(
          '[SubscriptionController] Unauthorized mutation rejected: Token source (${authorityToken.source}) does not match requested source ($source).',
        );
        return false;
      }

      if (source == EntitlementSource.unverified ||
          source == EntitlementSource.system) {
        AppLogger.warning(
          '[SubscriptionController] Unauthorized mutation rejected: Caller source $source cannot grant premium entitlement.',
        );
        return false;
      }

      if (source == EntitlementSource.developmentQa && _isReleaseMode()) {
        AppLogger.error(
          '[SubscriptionController] Unauthorized mutation rejected: Development QA authority is strictly prohibited in release builds.',
        );
        return false;
      }

      if (source == EntitlementSource.verifiedBilling) {
        AppLogger.error(
          '[SubscriptionController] Unauthorized mutation rejected: Production billing verification engine is not connected. verifiedBilling cannot grant premium.',
        );
        return false;
      }
    }

    _loadGeneration++;
    final currentGen = _loadGeneration;
    final userId = _activeUserId!;
    final now = _clock();
    final effectiveRenewal = renewalDate ??
        (tier == SubscriptionTier.premium
            ? now.add(const Duration(days: 365))
            : null);

    final bool isExplicitlyExpired = tier == SubscriptionTier.expired ||
        (effectiveRenewal != null && !now.isBefore(effectiveRenewal));

    final effectiveTier = isExplicitlyExpired ? SubscriptionTier.expired : tier;
    final effectiveStatus = (effectiveTier == SubscriptionTier.premium)
        ? SubscriptionStatus.active
        : SubscriptionStatus.inPreview;

    final entitlement = UserEntitlement(
      userId: userId,
      tier: effectiveTier,
      status: effectiveStatus,
      planName: planName,
      renewalDate: effectiveRenewal,
      updatedAt: now,
    );

    bool persistedSuccessfully = false;

    await _enqueueWrite(userId, () async {
      // Pre-driver check: ensure this mutation was not superseded while waiting in queue
      if (_loadGeneration != currentGen || _activeUserId != userId) {
        AppLogger.info(
          '[SubscriptionController] Skipped stale setSubscription in queue for $userId: generation $currentGen superseded by $_loadGeneration',
        );
        return;
      }

      try {
        await _secureStorage.writeEntitlement(userId, entitlement);
        if (_loadGeneration != currentGen || _activeUserId != userId) {
          AppLogger.info(
            '[SubscriptionController] Discarded setSubscription in-memory update for $userId: superseded by generation $_loadGeneration',
          );
          return;
        }
        _tier = effectiveTier;
        _activePlanName = planName;
        _renewalDate = effectiveRenewal;
        _status = effectiveStatus;
        persistedSuccessfully = true;
      } catch (e) {
        AppLogger.error(
          '[SubscriptionController] Failed to persist subscription entitlement for $userId',
          e,
        );
        // Fail closed: Revert in-memory state to free on storage failure only if this mutation is still current
        if (_loadGeneration == currentGen && _activeUserId == userId) {
          _tier = SubscriptionTier.free;
          _status = SubscriptionStatus.inPreview;
          _activePlanName = null;
          _renewalDate = null;
        }
      } finally {
        if (_loadGeneration == currentGen && _activeUserId == userId) {
          notifyListeners();
        }
      }
    });

    return persistedSuccessfully;
  }

  /// Restores existing purchases for the active authenticated account.
  ///
  /// In the MVP preview release, performs an honest check against secure storage
  /// and reports status. Evaluates expiration against the active clock.
  Future<bool> restorePurchases() async {
    _status = SubscriptionStatus.verifying;
    notifyListeners();

    final currentGen = _loadGeneration;
    final userId = _activeUserId;

    await Future.delayed(const Duration(milliseconds: 600));

    if (_loadGeneration != currentGen || _activeUserId != userId) {
      AppLogger.info(
        '[SubscriptionController] Discarded restorePurchases: superseded by generation $_loadGeneration',
      );
      return false;
    }

    if (userId == null || userId.isEmpty) {
      _status = SubscriptionStatus.failed;
      _tier = SubscriptionTier.free;
      notifyListeners();
      return false;
    }

    try {
      final entitlement = await _secureStorage.readEntitlement(userId);
      if (_loadGeneration != currentGen || _activeUserId != userId) {
        AppLogger.info(
          '[SubscriptionController] Discarded restorePurchases read: superseded by generation $_loadGeneration',
        );
        return false;
      }

      final now = _clock();
      if (entitlement != null &&
          entitlement.tier == SubscriptionTier.premium &&
          !entitlement.isExpired(now)) {
        _tier = SubscriptionTier.premium;
        _status = SubscriptionStatus.active;
        _activePlanName = entitlement.planName;
        _renewalDate = entitlement.renewalDate;
        notifyListeners();
        return true;
      } else if (entitlement != null && entitlement.isExpired(now)) {
        _tier = SubscriptionTier.expired;
        _status = SubscriptionStatus.inPreview;
        _activePlanName = entitlement.planName;
        _renewalDate = entitlement.renewalDate;
        await _persistExpiredEntitlement(
          userId,
          entitlement,
          currentGen,
        );
        if (_loadGeneration == currentGen && _activeUserId == userId) {
          notifyListeners();
        }
        return false;
      } else {
        _tier = SubscriptionTier.free;
        _status = SubscriptionStatus.inPreview;
        _activePlanName = null;
        _renewalDate = null;
        notifyListeners();
        return false;
      }
    } catch (e) {
      if (_loadGeneration == currentGen && _activeUserId == userId) {
        _status = SubscriptionStatus.failed;
        notifyListeners();
      }
      return false;
    }
  }

  /// Resets subscription state to free for the active user.
  Future<void> resetToFree() async {
    if (_activeUserId != null && _activeUserId!.isNotEmpty) {
      await setSubscription(
        tier: SubscriptionTier.free,
        source: EntitlementSource.system,
      );
    } else {
      onUserLoggedOut();
    }
  }
}
