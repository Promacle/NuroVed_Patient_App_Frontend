import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/app_config.dart';
import '../../utils/app_logger.dart';
import 'secure_auth_storage.dart';

/// Platform-backed encrypted storage driver for patient and family diet plans.
///
/// Encrypts sensitive nutritional schedules and calorie targets using
/// Android Keystore / EncryptedSharedPreferences and iOS Keychain.
///
/// Strictly isolates diet plans by both authenticated [userId] and active [subjectId]:
/// `nuroved_diet_<userId>_<subjectId>`.
///
/// Maintains a per-user encrypted index of subjects with stored plans:
/// `nuroved_diet_index_<userId>`.
class SecureDietStorage {
  static const String planKeyPrefix = 'nuroved_diet_';
  static const String indexKeyPrefix = 'nuroved_diet_index_';

  final ISecureStorageDriver _driver;
  final SharedPreferences? _prefsOverride;

  /// Per-user asynchronous lock queue ensuring index operations are strictly serialized.
  final Map<String, Future<void>> _userIndexQueues = {};

  SecureDietStorage({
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

  /// Builds a deterministic, user-and-subject scoped secure storage key.
  static String planKey(String userId, String subjectId) {
    final cleanUser = userId.trim().toLowerCase();
    final cleanSubject = subjectId.trim().toLowerCase();
    if (cleanUser.isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'User ID must be non-empty.');
    }
    if (cleanSubject.isEmpty) {
      throw ArgumentError.value(subjectId, 'subjectId', 'Subject ID must be non-empty.');
    }
    return '$planKeyPrefix${cleanUser}_$cleanSubject';
  }

  /// Builds a deterministic, user-scoped index key.
  static String indexKey(String userId) {
    final cleanUser = userId.trim().toLowerCase();
    if (cleanUser.isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'User ID must be non-empty.');
    }
    return '$indexKeyPrefix$cleanUser';
  }

  /// Serializes index operations per user to prevent concurrent read-modify-write races.
  Future<T> _synchronizedIndex<T>(
    String cleanUser,
    Future<T> Function() computation,
  ) {
    final previous = _userIndexQueues[cleanUser] ?? Future.value();
    final completer = Completer<T>();

    _userIndexQueues[cleanUser] = previous.whenComplete(() {}).then((_) async {
      try {
        final result = await computation();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });

    return completer.future;
  }

  /// Securely writes a diet plan with read-back verification and updates the subject index.
  ///
  /// Fails closed on storage failure, rolling back corrupted writes and throwing [SecureStorageException].
  Future<void> savePlan(
    String userId,
    String subjectId,
    Map<String, dynamic> plan,
  ) async {
    final cleanUser = userId.trim().toLowerCase();
    final cleanSubject = subjectId.trim().toLowerCase();
    if (cleanUser.isEmpty || cleanSubject.isEmpty) {
      throw ArgumentError('User ID and Subject ID must both be non-empty.');
    }

    final key = planKey(cleanUser, cleanSubject);
    final jsonStr = jsonEncode(plan);

    try {
      await _driver.write(key: key, value: jsonStr);

      // Read-back verification
      final verified = await _driver.read(key: key);
      if (verified != jsonStr) {
        AppLogger.error(
          'Secure diet read-back verification failed for user: $cleanUser, subject: $cleanSubject',
        );
        try {
          await _driver.delete(key: key);
        } catch (_) {}
        throw const SecureStorageException(
          'Read-back verification failed for secure diet storage.',
        );
      }

      // Maintain subject index under serialized queue
      await _addToIndex(cleanUser, cleanSubject);
      AppLogger.info('Securely saved diet plan for subject: $cleanSubject');
    } catch (e) {
      if (e is SecureStorageException) rethrow;
      AppLogger.error('Failed to write secure diet plan for subject: $cleanSubject', e);
      throw SecureStorageException('Failed to securely store diet plan.', cause: e);
    }
  }

  /// Securely retrieves and deserializes a diet plan for the given [userId] and [subjectId].
  Future<Map<String, dynamic>?> getPlan(String userId, String subjectId) async {
    final cleanUser = userId.trim().toLowerCase();
    final cleanSubject = subjectId.trim().toLowerCase();
    if (cleanUser.isEmpty || cleanSubject.isEmpty) return null;

    final key = planKey(cleanUser, cleanSubject);

    try {
      final raw = await _driver.read(key: key);
      if (raw == null || raw.trim().isEmpty) {
        return null;
      }

      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        AppLogger.warning('Corrupted secure diet payload for subject: $cleanSubject');
        return null;
      }

      return decoded;
    } catch (e) {
      AppLogger.error('Failed to read secure diet plan for subject: $cleanSubject', e);
      return null;
    }
  }

  /// Deletes a specific subject's diet plan and removes the subject from the user's index.
  Future<void> deletePlan(String userId, String subjectId) async {
    final cleanUser = userId.trim().toLowerCase();
    final cleanSubject = subjectId.trim().toLowerCase();
    if (cleanUser.isEmpty || cleanSubject.isEmpty) return;

    final key = planKey(cleanUser, cleanSubject);
    try {
      await _driver.delete(key: key);
      await _removeFromIndex(cleanUser, cleanSubject);
      AppLogger.info('Deleted secure diet plan for subject: $cleanSubject');
    } catch (e) {
      AppLogger.error('Failed to delete secure diet plan for subject: $cleanSubject', e);
      throw SecureStorageException('Failed to delete secure diet plan.', cause: e);
    }
  }

  /// Retrieves the list of subject IDs with saved diet plans for [userId].
  Future<List<String>> getIndex(String userId) async {
    final cleanUser = userId.trim().toLowerCase();
    if (cleanUser.isEmpty) return const [];

    final key = indexKey(cleanUser);
    try {
      final raw = await _driver.read(key: key);
      if (raw == null || raw.trim().isEmpty) return const [];

      final dynamic decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim().toLowerCase())
            .where((s) => s.isNotEmpty)
            .toList();
      }
      return const [];
    } catch (e) {
      AppLogger.warning('Failed to read diet index for user: $cleanUser: $e');
      return const [];
    }
  }

  Future<void> _addToIndex(String cleanUser, String cleanSubject) {
    return _synchronizedIndex(cleanUser, () async {
      final current = await getIndex(cleanUser);
      if (!current.contains(cleanSubject)) {
        final updated = List<String>.from(current)..add(cleanSubject);
        final jsonStr = jsonEncode(updated);
        final key = indexKey(cleanUser);
        await _driver.write(key: key, value: jsonStr);

        final verified = await _driver.read(key: key);
        if (verified != jsonStr) {
          AppLogger.error('Index read-back verification failed for user: $cleanUser');
          throw const SecureStorageException('Diet index read-back verification failed.');
        }
      }
    });
  }

  Future<void> _removeFromIndex(String cleanUser, String cleanSubject) {
    return _synchronizedIndex(cleanUser, () async {
      final current = await getIndex(cleanUser);
      if (current.contains(cleanSubject)) {
        final updated = current.where((s) => s != cleanSubject).toList();
        final key = indexKey(cleanUser);
        if (updated.isEmpty) {
          await _driver.delete(key: key);
        } else {
          final jsonStr = jsonEncode(updated);
          await _driver.write(key: key, value: jsonStr);
        }
      }
    });
  }

  /// Purges all diet plans associated with [userId] and their tracked subjects.
  ///
  /// Can take [additionalSubjectIds] (e.g. known family members or self) to ensure defensive
  /// cleanup even if the index is corrupted or partially missing.
  Future<void> deleteAllPlansForUser(
    String userId, {
    List<String>? additionalSubjectIds,
  }) {
    final cleanUser = userId.trim().toLowerCase();
    if (cleanUser.isEmpty) return Future.value();

    return _synchronizedIndex(cleanUser, () async {
      try {
        final indexedSubjects = await getIndex(cleanUser);
        final allSubjects = <String>{...indexedSubjects, cleanUser};
        if (additionalSubjectIds != null) {
          for (final id in additionalSubjectIds) {
            final clean = id.trim().toLowerCase();
            if (clean.isNotEmpty) allSubjects.add(clean);
          }
        }

        for (final subject in allSubjects) {
          final key = planKey(cleanUser, subject);
          try {
            await _driver.delete(key: key);
          } catch (_) {}
        }

        final iKey = indexKey(cleanUser);
        try {
          await _driver.delete(key: iKey);
        } catch (_) {}

        AppLogger.info('Purged all secure diet plans for user: $cleanUser');
      } catch (e) {
        AppLogger.error('Failed to purge diet plans for user: $cleanUser', e);
        throw SecureStorageException('Failed to purge diet plans.', cause: e);
      }
    });
  }

  /// Migrates legacy plaintext SharedPreferences diet keys into encrypted secure storage.
  ///
  /// Conservative security rules:
  /// - `nuroved_saved_diet_plan_default` contains NO authenticated user identifier.
  ///   It is migrated ONLY when [trustedHistoricalUserId] matches [currentUserId].
  ///   The current-session user ID must NEVER be passed as [trustedHistoricalUserId];
  ///   if independent pre-login historical ownership cannot be proven, pass null.
  ///   On shared devices where ownership cannot be verified, it is NEVER assigned to [currentUserId].
  /// - `nuroved_saved_diet_plan_<subjectId>` is migrated if [subjectId] explicitly matches [currentUserId]
  ///   OR if [trustedHistoricalUserId] matches [currentUserId] and [subjectId] is in [validSubjectIds].
  /// - Current family membership alone is NEVER treated as historical ownership on unverified devices.
  /// - Ambiguous keys without verified ownership are neither assigned to [currentUserId] nor deleted.
  /// - Plaintext key is deleted ONLY after successful encrypted write and read-back verification.
  /// - Bypassed completely when [AppConfig.isDevMocksEnabled] is true.
  Future<int> migrateLegacyPlans({
    required String currentUserId,
    required List<String> validSubjectIds,
    String? trustedHistoricalUserId,
    SharedPreferences? preferences,
  }) async {
    if (AppConfig.isDevMocksEnabled) return 0;

    final cleanUser = currentUserId.trim().toLowerCase();
    if (cleanUser.isEmpty) return 0;

    final cleanTrustedUser = trustedHistoricalUserId?.trim().toLowerCase();
    final isTrustworthyHistoricalDevice =
        cleanTrustedUser != null && cleanTrustedUser == cleanUser;

    final cleanValidSubjects = validSubjectIds
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet();

    int migratedCount = 0;
    try {
      final prefs = preferences ?? _prefsOverride ?? await SharedPreferences.getInstance();
      final allKeys = prefs.getKeys();
      final legacyKeys = allKeys
          .where((k) => k.startsWith('nuroved_saved_diet_plan_'))
          .toList();

      for (final key in legacyKeys) {
        if (key == 'nuroved_saved_diet_plan_default') {
          // Default key has NO user ID inside the key or payload.
          // Only migrate if trustworthy historical ownership can be established.
          if (isTrustworthyHistoricalDevice) {
            final raw = prefs.getString(key);
            if (raw != null && raw.isNotEmpty) {
              try {
                final decoded = jsonDecode(raw);
                if (decoded is Map<String, dynamic>) {
                  await savePlan(cleanUser, cleanUser, decoded);
                  await prefs.remove(key);
                  migratedCount++;
                  AppLogger.info('Migrated verified legacy default diet plan for user: $cleanUser');
                }
              } catch (e) {
                AppLogger.warning('Failed to parse legacy default diet plan: $e');
              }
            }
          } else {
            // Safe handling policy: Preserve ambiguous data without adoption or premature deletion
            AppLogger.warning(
              'Skipped ambiguous legacy default diet plan: Historical owner cannot be verified for user $cleanUser.',
            );
          }
        } else {
          final subjectPart = key
              .substring('nuroved_saved_diet_plan_'.length)
              .trim()
              .toLowerCase();
          final isSelf = subjectPart == cleanUser;
          final isVerifiedFamily =
              isTrustworthyHistoricalDevice && cleanValidSubjects.contains(subjectPart);

          if (isSelf || isVerifiedFamily) {
            final raw = prefs.getString(key);
            if (raw != null && raw.isNotEmpty) {
              try {
                final decoded = jsonDecode(raw);
                if (decoded is Map<String, dynamic>) {
                  await savePlan(cleanUser, subjectPart, decoded);
                  await prefs.remove(key);
                  migratedCount++;
                  AppLogger.info('Migrated verified legacy diet plan for subject: $subjectPart');
                }
              } catch (e) {
                AppLogger.warning('Failed to parse legacy diet plan for $subjectPart: $e');
              }
            }
          } else {
            AppLogger.warning(
              'Skipped ambiguous legacy diet key without verified ownership: $key',
            );
          }
        }
      }
    } catch (e) {
      AppLogger.warning('Legacy diet plan migration encountered error: $e');
    }
    return migratedCount;
  }
}
