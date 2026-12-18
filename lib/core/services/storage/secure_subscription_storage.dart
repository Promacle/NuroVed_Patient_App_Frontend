import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/app_logger.dart';
import 'secure_auth_storage.dart';

/// Available subscription tiers in NuroVed.
enum SubscriptionTier {
  free,
  premium,
  expired,
}

/// Verification lifecycle states for subscription entitlement.
enum SubscriptionStatus {
  inPreview,
  active,
  verifying,
  failed,
}

/// Strongly-typed immutable domain model for an authenticated user's entitlement.
@immutable
class UserEntitlement {
  final String userId;
  final SubscriptionTier tier;
  final SubscriptionStatus status;
  final String? planName;
  final DateTime? renewalDate;
  final DateTime updatedAt;

  const UserEntitlement({
    required this.userId,
    required this.tier,
    required this.status,
    this.planName,
    this.renewalDate,
    required this.updatedAt,
  });

  bool get isPremium => tier == SubscriptionTier.premium;

  /// Evaluates whether this entitlement has expired relative to [now].
  ///
  /// - If [tier] is [SubscriptionTier.expired], returns `true`.
  /// - If [renewalDate] is in the past or exactly matches [now], returns `true`.
  /// - If [renewalDate] is in the future, returns `false`.
  /// - If [renewalDate] is missing (`null`), returns `false` according to the
  ///   existing product model (does not invent a synthetic duration).
  bool isExpired(DateTime now) {
    if (tier == SubscriptionTier.expired) return true;
    if (renewalDate == null) return false;
    return !now.isBefore(renewalDate!); // now >= renewalDate
  }

  UserEntitlement copyWith({
    String? userId,
    SubscriptionTier? tier,
    SubscriptionStatus? status,
    String? planName,
    DateTime? renewalDate,
    DateTime? updatedAt,
  }) {
    return UserEntitlement(
      userId: userId ?? this.userId,
      tier: tier ?? this.tier,
      status: status ?? this.status,
      planName: planName ?? this.planName,
      renewalDate: renewalDate ?? this.renewalDate,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'userId': userId,
        'tier': tier.name,
        'status': status.name,
        'planName': planName,
        'renewalDateMs': renewalDate?.millisecondsSinceEpoch,
        'updatedAtMs': updatedAt.millisecondsSinceEpoch,
      };

  factory UserEntitlement.fromMap(Map<String, dynamic> map) {
    final rawUserId = map['userId'];
    final userId = rawUserId is String ? rawUserId.trim() : '';

    final tierStr = map['tier'] as String?;
    var tier = SubscriptionTier.values.firstWhere(
      (e) => e.name == tierStr,
      orElse: () => SubscriptionTier.free,
    );

    final statusStr = map['status'] as String?;
    final status = SubscriptionStatus.values.firstWhere(
      (e) => e.name == statusStr,
      orElse: () => SubscriptionStatus.inPreview,
    );

    final planName = map['planName'] as String?;

    final hasInvalidRenewal = map.containsKey('renewalDateMs') &&
        map['renewalDateMs'] != null &&
        (map['renewalDateMs'] is! int || (map['renewalDateMs'] as int) <= 0);

    DateTime? renewalDate;
    if (hasInvalidRenewal) {
      // Malformed or non-positive timestamp: fail-closed to epoch 0 and demote to expired
      renewalDate = DateTime.fromMillisecondsSinceEpoch(0);
      if (tier == SubscriptionTier.premium) {
        tier = SubscriptionTier.expired;
      }
    } else if (map['renewalDateMs'] is int) {
      renewalDate =
          DateTime.fromMillisecondsSinceEpoch(map['renewalDateMs'] as int);
    } else {
      renewalDate = null;
    }

    final updatedAtMs = map['updatedAtMs'];
    final updatedAt = updatedAtMs is int
        ? DateTime.fromMillisecondsSinceEpoch(updatedAtMs)
        : DateTime.now();

    return UserEntitlement(
      userId: userId,
      tier: tier,
      status: status,
      planName: planName,
      renewalDate: renewalDate,
      updatedAt: updatedAt,
    );
  }

  factory UserEntitlement.initialFree(String userId) {
    return UserEntitlement(
      userId: userId.trim(),
      tier: SubscriptionTier.free,
      status: SubscriptionStatus.inPreview,
      updatedAt: DateTime.now(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UserEntitlement &&
          runtimeType == other.runtimeType &&
          userId == other.userId &&
          tier == other.tier &&
          status == other.status &&
          planName == other.planName &&
          renewalDate == other.renewalDate;

  @override
  int get hashCode =>
      userId.hashCode ^
      tier.hashCode ^
      status.hashCode ^
      planName.hashCode ^
      renewalDate.hashCode;

  @override
  String toString() =>
      'UserEntitlement(userId: $userId, tier: $tier, status: $status, planName: $planName, renewalDate: $renewalDate)';
}

/// Platform-backed encrypted storage driver for subscription entitlements.
///
/// Encrypts subscription entitlement states using Android Keystore /
/// EncryptedSharedPreferences and iOS Keychain.
///
/// Strictly isolates entitlement data by authenticated account [userId]:
/// `nuroved_entitlement_<userId>`. Never uses family member subject IDs
/// or unencrypted [SharedPreferences].
class SecureSubscriptionStorage {
  static const String keyPrefix = 'nuroved_entitlement_';

  /// Legacy plaintext keys previously stored in global [SharedPreferences].
  static const String legacyIsPremiumKey = 'nuroved_is_premium_active';
  static const String legacyPlanNameKey = 'nuroved_premium_plan_name';
  static const String legacyRenewalDateKey = 'nuroved_premium_renewal_ms';

  static const List<String> legacyPlaintextKeys = [
    legacyIsPremiumKey,
    legacyPlanNameKey,
    legacyRenewalDateKey,
  ];

  final ISecureStorageDriver _driver;
  final SharedPreferences? _prefsOverride;

  SecureSubscriptionStorage({
    ISecureStorageDriver? driver,
    SharedPreferences? prefsOverride,
  })  : _driver = driver ??
            DefaultSecureStorageDriver(
              const FlutterSecureStorage(
                aOptions: AndroidOptions(
                  encryptedSharedPreferences: true,
                  resetOnError: false,
                ),
                iOptions: IOSOptions(
                  accessibility: KeychainAccessibility.first_unlock_this_device,
                  synchronizable: false,
                ),
              ),
            ),
        _prefsOverride = prefsOverride;

  /// Builds a deterministic, user-scoped secure storage key.
  static String entitlementKey(String userId) {
    final clean = userId.trim();
    if (clean.isEmpty || clean == 'Not provided') {
      throw ArgumentError.value(userId, 'userId', 'Invalid authenticated user ID.');
    }
    return '$keyPrefix$clean';
  }

  /// Securely reads and deserializes an entitlement for the given [userId].
  ///
  /// Returns `null` if no entitlement exists, if [userId] is invalid, or if
  /// storage is unavailable or corrupt (fail-closed).
  Future<UserEntitlement?> readEntitlement(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty || cleanId == 'Not provided') {
      AppLogger.warning(
        '[SecureSubscriptionStorage] Rejected invalid user ID for read: "$userId"',
      );
      return null;
    }

    final key = entitlementKey(cleanId);
    try {
      final raw = await _driver.read(key: key);
      if (raw == null || raw.trim().isEmpty) {
        return null;
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        AppLogger.warning(
          '[SecureSubscriptionStorage] Corrupt entitlement payload for user $cleanId. Failing closed.',
        );
        return null;
      }

      final entitlement = UserEntitlement.fromMap(decoded);

      // Identity binding verification: ensure stored record matches requested user
      if (entitlement.userId.trim() != cleanId) {
        AppLogger.error(
          '[SecureSubscriptionStorage] Identity mismatch: stored userId (${entitlement.userId}) != requested ($cleanId). Deleting corrupted key.',
        );
        try {
          await _driver.delete(key: key);
        } catch (_) {}
        return null;
      }

      return entitlement;
    } catch (e, stack) {
      AppLogger.error(
        '[SecureSubscriptionStorage] Failed to read secure entitlement for $cleanId',
        e,
        stack,
      );
      return null; // Fail-closed
    }
  }

  /// Securely writes an authenticated user's entitlement with read-back verification.
  ///
  /// Fails closed on storage failure.
  Future<void> writeEntitlement(
    String userId,
    UserEntitlement entitlement,
  ) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty || cleanId == 'Not provided') {
      throw ArgumentError.value(
        userId,
        'userId',
        'Cannot write entitlement with invalid user ID.',
      );
    }
    if (entitlement.userId.trim() != cleanId) {
      throw ArgumentError(
        'Entitlement userId (${entitlement.userId}) does not match write target ($cleanId).',
      );
    }

    final key = entitlementKey(cleanId);
    final jsonStr = jsonEncode(entitlement.toMap());

    try {
      await _driver.write(key: key, value: jsonStr);

      // Read-back verification
      final verified = await _driver.read(key: key);
      if (verified != jsonStr) {
        AppLogger.error(
          '[SecureSubscriptionStorage] Read-back verification failed for user $cleanId',
        );
        // Defense-in-depth: do NOT delete if the key contains a genuinely newer valid entitlement for this user.
        // SEC04-FINAL-01: Purged broad `stored.tier == SubscriptionTier.premium` rule.
        // Strictly requires:
        // 1. Same user ID binding.
        // 2. Valid positive integer timestamp metadata (malformed timestamps fail closed).
        // 3. Strictly newer persisted millisecond timestamp than the current transaction.
        // Equal or older timestamps fail closed by deleting the unverified/conflicting key.
        bool shouldDelete = true;
        if (verified != null && verified.trim().isNotEmpty) {
          try {
            final decoded = jsonDecode(verified);
            if (decoded is Map<String, dynamic>) {
              final rawUpdatedAtMs = decoded['updatedAtMs'];
              final hasValidTimestamp =
                  rawUpdatedAtMs is int && rawUpdatedAtMs > 0;

              if (hasValidTimestamp) {
                final stored = UserEntitlement.fromMap(decoded);
                final isSameUser = stored.userId == cleanId;
                final isStrictlyNewer =
                    stored.updatedAt.millisecondsSinceEpoch >
                        entitlement.updatedAt.millisecondsSinceEpoch;

                if (isSameUser && isStrictlyNewer) {
                  shouldDelete = false;
                  AppLogger.warning(
                    '[SecureSubscriptionStorage] Preserved newer entitlement for user $cleanId during read-back mismatch cleanup.',
                  );
                }
              }
            }
          } catch (_) {}
        }
        if (shouldDelete) {
          try {
            await _driver.delete(key: key);
          } catch (_) {}
        }
        throw const SecureStorageException(
          'Read-back verification failed for secure entitlement storage.',
        );
      }
    } catch (e) {
      if (e is SecureStorageException) rethrow;
      AppLogger.error(
        '[SecureSubscriptionStorage] Failed to write secure entitlement for $cleanId',
        e,
      );
      throw SecureStorageException(
        'Failed to securely persist user entitlement.',
        cause: e,
      );
    }
  }

  /// Deletes the cached entitlement for the given [userId].
  Future<void> deleteEntitlement(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty || cleanId == 'Not provided') return;
    try {
      await _driver.delete(key: entitlementKey(cleanId));
    } catch (e) {
      AppLogger.warning(
        '[SecureSubscriptionStorage] Failed to delete entitlement key for $cleanId: $e',
      );
    }
  }

  /// Safely invalidates and purges legacy global [SharedPreferences] keys.
  ///
  /// As specified in SEC04-STEP-01, legacy global keys are NEVER migrated as
  /// a valid premium entitlement for any user because original ownership cannot
  /// be verified.
  Future<void> cleanLegacySharedPreferences({SharedPreferences? prefs}) async {
    try {
      final p = prefs ?? _prefsOverride ?? await SharedPreferences.getInstance();
      for (final key in legacyPlaintextKeys) {
        if (p.containsKey(key)) {
          await p.remove(key);
          AppLogger.info(
            '[SecureSubscriptionStorage] Safely purged legacy global key: $key',
          );
        }
      }
    } catch (e) {
      AppLogger.warning(
        '[SecureSubscriptionStorage] Failed to purge legacy SharedPreferences keys',
        e,
      );
      // Fail closed: Never grant premium upon migration failure
    }
  }
}

/// In-memory implementation of [ISecureStorageDriver] for isolated test execution
/// without platform channels or hardware keystores.
class InMemorySecureStorageDriver implements ISecureStorageDriver {
  final Map<String, String> _store = {};

  @override
  Future<String?> read({required String key}) async => _store[key];

  @override
  Future<void> write({required String key, required String value}) async {
    _store[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    _store.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _store.clear();
  }

  @override
  Future<bool> containsKey({required String key}) async => _store.containsKey(key);
}
