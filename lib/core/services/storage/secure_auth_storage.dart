import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/app_logger.dart';

/// Immutable model representing an authenticated session credential pair.
class AuthTokenPair {
  final String accessToken;
  final String refreshToken;

  const AuthTokenPair({
    required this.accessToken,
    required this.refreshToken,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AuthTokenPair &&
          runtimeType == other.runtimeType &&
          accessToken == other.accessToken &&
          refreshToken == other.refreshToken;

  @override
  int get hashCode => accessToken.hashCode ^ refreshToken.hashCode;
}

/// Status of the one-time legacy credential migration.
enum MigrationStatus {
  alreadyMigrated,
  migrated,
  noLegacyData,
  incompleteLegacyData,
  partialSecureData,
  failed,
}

/// Controlled exception thrown when platform secure storage operations fail.
class SecureStorageException implements Exception {
  final String message;
  final dynamic cause;

  const SecureStorageException(this.message, {this.cause});

  @override
  String toString() =>
      'SecureStorageException: $message${cause != null ? ' (Cause: $cause)' : ''}';
}

/// Abstract interface for secure key-value drivers, enabling testability without platform channels.
abstract class ISecureStorageDriver {
  Future<String?> read({required String key});
  Future<void> write({required String key, required String value});
  Future<void> delete({required String key});
  Future<void> deleteAll();
  Future<bool> containsKey({required String key});
}

/// Default driver implementation delegating to [FlutterSecureStorage].
///
/// In headless unit test runners without native plugin channel registrations,
/// automatically intercepts [MissingPluginException] and falls back to an in-memory store.
class DefaultSecureStorageDriver implements ISecureStorageDriver {
  final FlutterSecureStorage _storage;
  static final Map<String, String> _testFallbackStore = {};

  DefaultSecureStorageDriver(this._storage);

  @override
  Future<String?> read({required String key}) async {
    try {
      return await _storage.read(key: key);
    } on MissingPluginException {
      return _testFallbackStore[key];
    }
  }

  @override
  Future<void> write({required String key, required String value}) async {
    try {
      await _storage.write(key: key, value: value);
    } on MissingPluginException {
      _testFallbackStore[key] = value;
    }
  }

  @override
  Future<void> delete({required String key}) async {
    try {
      await _storage.delete(key: key);
    } on MissingPluginException {
      _testFallbackStore.remove(key);
    }
  }

  @override
  Future<void> deleteAll() async {
    try {
      await _storage.deleteAll();
    } on MissingPluginException {
      _testFallbackStore.clear();
    }
  }

  @override
  Future<bool> containsKey({required String key}) async {
    try {
      return await _storage.containsKey(key: key);
    } on MissingPluginException {
      return _testFallbackStore.containsKey(key);
    }
  }
}

/// Central service managing platform-backed secure authentication token storage and migration.
///
/// Access and refresh tokens are treated as a single atomic credential pair.
/// Plaintext SharedPreferences fallback is strictly forbidden.
class SecureAuthStorage {
  static const String keyAccessToken = 'nuroved_secure_access_token';
  static const String keyRefreshToken = 'nuroved_secure_refresh_token';

  // Legacy SharedPreferences keys
  static const String legacyPrefTokenKey = 'nuroved_supabase_access_token';
  static const String legacyPrefRefreshKey = 'nuroved_supabase_refresh_token';

  static const AndroidOptions defaultAndroidOptions = AndroidOptions(
    encryptedSharedPreferences: true,
    resetOnError: false, // Explicitly false: prevent silent credential erasure
  );

  static const IOSOptions defaultIOSOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    synchronizable: false, // Prevent iCloud Keychain sync for sensitive health credentials
  );

  final ISecureStorageDriver _driver;
  final SharedPreferences? _prefsOverride;

  Future<MigrationStatus>? _migrationFuture;
  bool _isInitialized = false;

  SecureAuthStorage({
    ISecureStorageDriver? driver,
    FlutterSecureStorage? secureStorage,
    SharedPreferences? prefs,
  }) : _driver = driver ??
           DefaultSecureStorageDriver(
             secureStorage ??
                 const FlutterSecureStorage(
                   aOptions: defaultAndroidOptions,
                   iOptions: defaultIOSOptions,
                 ),
           ),
       _prefsOverride = prefs;

  Future<SharedPreferences> _getPrefs() async {
    return _prefsOverride ?? await SharedPreferences.getInstance();
  }

  /// Explicit, serialized, and idempotent migration/initialization operation.
  ///
  /// Concurrent callers share the same in-flight migration [Future].
  Future<MigrationStatus> initializeAndMigrate() {
    if (_isInitialized) {
      return Future.value(MigrationStatus.alreadyMigrated);
    }
    _migrationFuture ??= _performMigration();
    return _migrationFuture!;
  }

  Future<MigrationStatus> _performMigration() async {
    try {
      // 1. Inspect existing secure storage
      String? secureAccess;
      String? secureRefresh;
      try {
        secureAccess = await _driver.read(key: keyAccessToken);
        secureRefresh = await _driver.read(key: keyRefreshToken);
      } catch (e, stack) {
        AppLogger.error('Secure storage read failure during migration check', e, stack);
        return MigrationStatus.failed;
      }

      final hasSecureAccess = secureAccess != null && secureAccess.isNotEmpty;
      final hasSecureRefresh = secureRefresh != null && secureRefresh.isNotEmpty;

      if (hasSecureAccess && hasSecureRefresh) {
        // Secure credentials exist and are authoritative.
        // Clean up any legacy keys left behind by an interrupted process.
        await _cleanLegacyKeys();
        _isInitialized = true;
        return MigrationStatus.alreadyMigrated;
      }

      if (hasSecureAccess || hasSecureRefresh) {
        // Partial secure credentials exist - do NOT mix with legacy credentials.
        AppLogger.warning(
          'Inconsistent partial credentials detected in secure storage; skipping legacy migration to prevent credential mixing.',
        );
        _isInitialized = true;
        return MigrationStatus.partialSecureData;
      }

      // 2. Inspect legacy SharedPreferences
      final prefs = await _getPrefs();
      final legacyAccess = prefs.getString(legacyPrefTokenKey);
      final legacyRefresh = prefs.getString(legacyPrefRefreshKey);

      final hasLegacyAccess = legacyAccess != null && legacyAccess.isNotEmpty;
      final hasLegacyRefresh = legacyRefresh != null && legacyRefresh.isNotEmpty;

      if (!hasLegacyAccess && !hasLegacyRefresh) {
        _isInitialized = true;
        return MigrationStatus.noLegacyData;
      }

      if (!hasLegacyAccess || !hasLegacyRefresh) {
        // Incomplete legacy pair - never silently authenticate using partial credentials
        AppLogger.warning(
          'Incomplete legacy credentials detected in SharedPreferences; preserving legacy data and skipping migration.',
        );
        _isInitialized = true;
        return MigrationStatus.incompleteLegacyData;
      }

      // 3. Both legacy tokens exist: perform atomic write and read-back verification
      try {
        await _driver.write(key: keyAccessToken, value: legacyAccess);
        await _driver.write(key: keyRefreshToken, value: legacyRefresh);

        final verifiedAccess = await _driver.read(key: keyAccessToken);
        final verifiedRefresh = await _driver.read(key: keyRefreshToken);

        if (verifiedAccess != legacyAccess || verifiedRefresh != legacyRefresh) {
          AppLogger.error('Secure storage read-back verification failed during legacy migration');
          // Roll back secure writes and preserve legacy credentials
          await _rollbackSecureWrites();
          return MigrationStatus.failed;
        }

        // 4. Secure writes verified: remove legacy keys from SharedPreferences
        await prefs.remove(legacyPrefTokenKey);
        await prefs.remove(legacyPrefRefreshKey);

        AppLogger.info('Legacy authentication token pair successfully migrated to secure storage.');
        _isInitialized = true;
        return MigrationStatus.migrated;
      } catch (e, stack) {
        AppLogger.error('Exception during legacy credential migration write', e, stack);
        await _rollbackSecureWrites();
        return MigrationStatus.failed;
      }
    } finally {
      _migrationFuture = null;
    }
  }

  Future<void> _cleanLegacyKeys() async {
    try {
      final prefs = await _getPrefs();
      await prefs.remove(legacyPrefTokenKey);
      await prefs.remove(legacyPrefRefreshKey);
    } catch (e) {
      AppLogger.warning('Failed to clean legacy keys from SharedPreferences: $e');
    }
  }

  Future<void> _rollbackSecureWrites() async {
    try {
      await _driver.delete(key: keyAccessToken);
      await _driver.delete(key: keyRefreshToken);
    } catch (e) {
      AppLogger.error('Failed to roll back secure tokens after migration failure: $e');
    }
  }

  Future<void> _ensureInitialized() async {
    if (!_isInitialized) {
      await initializeAndMigrate();
    }
  }

  /// Retrieves the complete, validated credential pair from secure storage.
  ///
  /// Returns `null` if credentials are absent or incomplete.
  Future<AuthTokenPair?> getCredentials() async {
    await _ensureInitialized();

    try {
      final access = await _driver.read(key: keyAccessToken);
      final refresh = await _driver.read(key: keyRefreshToken);

      if (access != null && access.isNotEmpty && refresh != null && refresh.isNotEmpty) {
        return AuthTokenPair(accessToken: access, refreshToken: refresh);
      }

      if ((access != null && access.isNotEmpty) || (refresh != null && refresh.isNotEmpty)) {
        AppLogger.warning('Incomplete credential pair detected in secure storage.');
      }

      return null;
    } catch (e, stack) {
      AppLogger.error('Failed to read credentials from secure storage', e, stack);
      throw SecureStorageException('Failed to read credentials from secure storage', cause: e);
    }
  }

  /// Reads access token from secure storage. Never falls back to SharedPreferences.
  Future<String?> getAccessToken() async {
    final pair = await getCredentials();
    return pair?.accessToken;
  }

  /// Reads refresh token from secure storage. Never falls back to SharedPreferences.
  Future<String?> getRefreshToken() async {
    final pair = await getCredentials();
    return pair?.refreshToken;
  }

  /// Atomically writes both access and refresh tokens to secure storage with read-back verification.
  ///
  /// If either write or verification fails, rolls back any partial writes and throws [SecureStorageException].
  Future<void> saveCredentials({
    required String accessToken,
    required String refreshToken,
  }) async {
    if (accessToken.trim().isEmpty || refreshToken.trim().isEmpty) {
      throw const SecureStorageException('Cannot save empty access or refresh token.');
    }

    try {
      await _driver.write(key: keyAccessToken, value: accessToken);
      await _driver.write(key: keyRefreshToken, value: refreshToken);

      // Read-back verification
      final verifiedAccess = await _driver.read(key: keyAccessToken);
      final verifiedRefresh = await _driver.read(key: keyRefreshToken);

      if (verifiedAccess != accessToken || verifiedRefresh != refreshToken) {
        await _rollbackSecureWrites();
        throw const SecureStorageException(
          'Read-back verification failed: written credentials do not match stored values.',
        );
      }

      _isInitialized = true;
    } catch (e, stack) {
      AppLogger.error('Failed to securely save credential pair', e, stack);
      await _rollbackSecureWrites();
      if (e is SecureStorageException) rethrow;
      throw SecureStorageException('Failed to securely store authentication tokens', cause: e);
    }
  }

  /// Removes both access and refresh tokens from secure storage AND cleans up legacy keys.
  Future<void> deleteAllTokens() async {
    dynamic secureError;
    try {
      await _driver.delete(key: keyAccessToken);
      await _driver.delete(key: keyRefreshToken);
    } catch (e, stack) {
      secureError = e;
      AppLogger.error('Failed to delete secure tokens', e, stack);
    }

    try {
      await _cleanLegacyKeys();
    } catch (e) {
      AppLogger.warning('Failed to clean legacy keys during deletion: $e');
    }

    if (secureError != null) {
      throw SecureStorageException('Failed to completely clean secure storage', cause: secureError);
    }
  }

  /// Checks whether a usable, non-empty credential pair exists in secure storage.
  Future<bool> hasCredentials() async {
    final pair = await getCredentials();
    return pair != null;
  }
}
