import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/user_profile.dart';
import '../../utils/app_logger.dart';
import 'secure_auth_storage.dart';

/// Dedicated platform-backed secure storage service for patient profile data.
///
/// Encrypts sensitive health and identity information using hardware-backed
/// Android Keystore / EncryptedSharedPreferences and iOS Keychain.
///
/// Strictly isolates profile data by authenticated user ID (`nuroved_profile_<userId>`).
/// Never stores clinical data in plaintext [SharedPreferences].
class SecureProfileStorage {
  static const String keyPrefix = 'nuroved_profile_';

  /// Legacy plaintext keys previously stored in [SharedPreferences].
  static const List<String> legacyPlaintextKeys = [
    'cached_profile_id',
    'cached_profile_name',
    'cached_profile_email',
    'cached_profile_phone',
    'cached_profile_dob',
    'cached_profile_gender',
    'cached_profile_blood',
    'cached_profile_allergies',
    'cached_profile_chronic',
    'cached_profile_height',
    'cached_profile_weight',
    'nuroved_supabase_user_cache',
  ];

  final ISecureStorageDriver _driver;
  final SharedPreferences? _prefsOverride;

  SecureProfileStorage({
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
  static String profileKey(String userId) {
    final clean = userId.trim();
    if (clean.isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'User ID must be non-empty.');
    }
    return '$keyPrefix$clean';
  }

  /// Securely writes a user profile with read-back verification.
  ///
  /// Fails closed on storage failure. Never logs patient health information.
  Future<void> saveProfile(String userId, UserProfile profile) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) {
      throw ArgumentError.value(userId, 'userId', 'Cannot save profile without a valid user ID.');
    }

    final key = profileKey(cleanId);
    final jsonStr = jsonEncode(profile.toMap());

    try {
      await _driver.write(key: key, value: jsonStr);

      // Read-back verification
      final verified = await _driver.read(key: key);
      if (verified != jsonStr) {
        AppLogger.error('Secure profile read-back verification failed for user ID: $cleanId');
        try {
          await _driver.delete(key: key);
        } catch (_) {}
        throw const SecureStorageException(
          'Read-back verification failed for secure profile storage.',
        );
      }

      AppLogger.info('Securely saved profile for user: $cleanId');
    } catch (e) {
      if (e is SecureStorageException) rethrow;
      AppLogger.error('Failed to write secure profile for user: $cleanId', e);
      throw SecureStorageException('Failed to securely store user profile.', cause: e);
    }
  }

  /// Securely retrieves and deserializes a patient profile for the given [userId].
  ///
  /// Guarantees cross-account isolation: if the stored profile ID does not match
  /// the requested authenticated [userId], the data is discarded and returns null.
  Future<UserProfile?> getProfile(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) return null;

    final key = profileKey(cleanId);

    try {
      final raw = await _driver.read(key: key);
      if (raw == null || raw.trim().isEmpty) {
        return null;
      }

      final dynamic decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        AppLogger.warning('Corrupted secure profile payload encountered for user: $cleanId');
        return null;
      }

      final profile = UserProfile.fromMap(decoded);

      // Verify ownership
      if (profile.id.trim() != cleanId) {
        AppLogger.error(
          'Security violation: Profile ownership mismatch detected. Expected $cleanId, found ${profile.id}.',
        );
        return null;
      }

      return profile;
    } catch (e) {
      AppLogger.error('Failed to read secure profile for user: $cleanId', e);
      return null;
    }
  }

  static const String sessionUserKey = 'nuroved_session_user_id';

  /// Securely stores the authenticated user ID of the active verified session.
  Future<void> saveAuthenticatedUserId(String userId) async {
    final clean = userId.trim();
    if (clean.isEmpty) return;
    try {
      await _driver.write(key: sessionUserKey, value: clean);
      AppLogger.info('Saved trusted session user ID');
    } catch (e) {
      AppLogger.error('Failed to save session user ID', e);
      throw SecureStorageException('Failed to securely store session user ID.', cause: e);
    }
  }

  /// Retrieves the trusted authenticated user ID of the active verified session.
  Future<String?> getAuthenticatedUserId() async {
    try {
      final raw = await _driver.read(key: sessionUserKey);
      if (raw == null || raw.trim().isEmpty) return null;
      return raw.trim();
    } catch (e) {
      AppLogger.error('Failed to read session user ID', e);
      return null;
    }
  }

  /// Clears the active session user identity upon sign-out.
  Future<void> clearAuthenticatedUserId() async {
    try {
      await _driver.delete(key: sessionUserKey);
    } catch (e) {
      AppLogger.warning('Failed to clear session user ID: $e');
    }
  }

  /// Deletes the secure profile associated with [userId].
  Future<void> deleteProfile(String userId) async {
    final cleanId = userId.trim();
    if (cleanId.isEmpty) return;

    final key = profileKey(cleanId);
    try {
      await _driver.delete(key: key);
      final currentSessionUser = await getAuthenticatedUserId();
      if (currentSessionUser == cleanId) {
        await clearAuthenticatedUserId();
      }
      AppLogger.info('Deleted secure profile for user: $cleanId');
    } catch (e) {
      AppLogger.error('Failed to delete secure profile for user: $cleanId', e);
      throw SecureStorageException('Failed to delete secure profile.', cause: e);
    }
  }

  /// Wipes all secure profile storage data across all accounts.
  Future<void> deleteAllProfiles() async {
    try {
      await _driver.deleteAll();
      AppLogger.info('Purged all secure profile entries.');
    } catch (e) {
      AppLogger.error('Failed to purge all secure profiles', e);
      throw SecureStorageException('Failed to purge secure profiles.', cause: e);
    }
  }

  /// Idempotently removes legacy plaintext profile keys from [SharedPreferences].
  ///
  /// Safe to call multiple times without crashing or losing authenticated data.
  Future<void> cleanupLegacyCache({SharedPreferences? preferences}) async {
    try {
      final prefs = preferences ?? _prefsOverride ?? await SharedPreferences.getInstance();
      for (final legacyKey in legacyPlaintextKeys) {
        if (prefs.containsKey(legacyKey)) {
          await prefs.remove(legacyKey);
        }
      }
      AppLogger.info('Legacy plaintext profile cache cleanup executed successfully.');
    } catch (e) {
      AppLogger.warning('Legacy profile cache cleanup warning: $e');
    }
  }
}
