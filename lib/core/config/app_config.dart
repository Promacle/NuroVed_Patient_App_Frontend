import 'package:flutter/foundation.dart';

enum ConfigValidationStatus {
  valid,
  missingUrl,
  malformedUrl,
  invalidScheme,
  invalidHost,
  placeholderUrl,
  missingKey,
  placeholderKey,
  invalidEnvironment,
  invalidCredentials,
  invalidQueryOrFragment,
  invalidPort,
}

class ConfigValidationResult {
  final bool isValid;
  final ConfigValidationStatus status;
  final String userMessage;
  final String? diagnosticReason;

  const ConfigValidationResult({
    required this.isValid,
    required this.status,
    required this.userMessage,
    this.diagnosticReason,
  });

  static const ConfigValidationResult valid = ConfigValidationResult(
    isValid: true,
    status: ConfigValidationStatus.valid,
    userMessage: 'Configuration is valid.',
  );
}

/// Central application configuration loaded via `--dart-define` or environment.
///
/// Example usage during execution:
/// ```bash
/// flutter run --dart-define=SUPABASE_URL=https://xyz.supabase.co \
///             --dart-define=SUPABASE_ANON_KEY=ey... \
///             --dart-define=APP_ENV=production
/// ```
class AppConfig {
  AppConfig._();

  // Environment definitions passed via --dart-define
  static const String _envSupabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );

  static const String _envSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  static const String _envAppEnv = String.fromEnvironment(
    'APP_ENV',
    defaultValue: 'development',
  );

  static const bool _envEnableDevMocks = bool.fromEnvironment(
    'ENABLE_DEV_MOCKS',
    defaultValue: false,
  );

  // Test-only overrides
  static String? _testSupabaseUrl;
  static String? _testSupabaseAnonKey;
  static String? _testAppEnv;
  static bool? _testEnableDevMocks;
  static bool? _testIsReleaseMode;

  /// Safely normalizes a Supabase base URL:
  /// - Trims leading and trailing whitespace.
  /// - Strips all trailing slashes (e.g. `https://xyz.supabase.co///` -> `https://xyz.supabase.co`).
  /// - Preserves the scheme protocol indicator (`://`).
  /// - Returns an empty string if [raw] is null, empty, or whitespace-only.
  static String normalizeBaseUrl(String? raw) {
    if (raw == null) return '';
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    // Strip trailing slashes safely without damaging the scheme (e.g. 'https://')
    while (trimmed.endsWith('/') && !trimmed.endsWith('://')) {
      trimmed = trimmed.substring(0, trimmed.length - 1).trim();
    }
    return trimmed;
  }

  /// Raw, unnormalized Supabase URL as supplied via `--dart-define` or test overrides.
  static String get rawSupabaseUrl => _testSupabaseUrl ?? _envSupabaseUrl;

  /// Supabase project URL passed via `--dart-define=SUPABASE_URL=...`.
  /// Automatically trimmed and normalized to remove trailing slashes.
  static String get supabaseUrl => normalizeBaseUrl(rawSupabaseUrl);

  /// Supabase anonymous public key passed via `--dart-define=SUPABASE_ANON_KEY=...`
  static String get supabaseAnonKey =>
      _testSupabaseAnonKey ?? _envSupabaseAnonKey;

  /// Application environment: 'development', 'staging', 'production'
  static String get appEnv => _testAppEnv ?? _envAppEnv;

  /// Authoritative release security check.
  /// If [kReleaseMode] is compiled true, release restrictions can NEVER be disabled.
  static bool get isReleaseMode {
    if (kReleaseMode) {
      return true;
    }
    return _testIsReleaseMode ?? false;
  }

  /// Whether development mock mode is explicitly enabled.
  /// Strictly prohibited in release mode.
  static bool get isDevMocksEnabled {
    if (isReleaseMode) {
      return false; // Release mode always overrides mock flags
    }
    return _testEnableDevMocks ?? _envEnableDevMocks;
  }

  /// Returns `true` if valid backend credentials have been injected and validated.
  static bool get isBackendConfigured => validateConfiguration().isValid;

  /// Returns `true` if running in production mode.
  static bool get isProduction =>
      isReleaseMode || appEnv.trim().toLowerCase() == 'production';

  /// Returns `true` if running in development mode.
  static bool get isDevelopment => !isProduction;

  /// Validates the current configuration against security and operational criteria.
  static ConfigValidationResult validateConfiguration() {
    final effectiveIsRelease = isReleaseMode;
    final isProd = effectiveIsRelease || isProduction;

    // 1. Supabase URL presence (validate against raw input)
    final raw = rawSupabaseUrl.trim();
    if (raw.isEmpty) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.missingUrl,
        userMessage: 'Supabase URL is missing.',
        diagnosticReason:
            'SUPABASE_URL environment parameter is not set or empty.',
      );
    }

    // 2. URL parsing & format
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasScheme ||
        !uri.hasAuthority ||
        uri.host.trim().isEmpty) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.malformedUrl,
        userMessage: 'Supabase URL format is malformed.',
        diagnosticReason:
            'SUPABASE_URL could not be parsed as a valid URI with scheme and host.',
      );
    }

    // 3. Reject embedded userinfo / credentials
    if (uri.userInfo.isNotEmpty) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.invalidCredentials,
        userMessage:
            'Embedded credentials are not allowed in the Supabase base URL.',
        diagnosticReason:
            'SUPABASE_URL contains embedded username or password.',
      );
    }

    // 4. Reject query parameters
    if (uri.hasQuery || raw.contains('?')) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.invalidQueryOrFragment,
        userMessage:
            'Query strings are not allowed in the Supabase base URL.',
        diagnosticReason: 'SUPABASE_URL contains query parameters.',
      );
    }

    // 5. Reject URL fragment identifiers
    if (uri.hasFragment || raw.contains('#')) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.invalidQueryOrFragment,
        userMessage: 'Fragments are not allowed in the Supabase base URL.',
        diagnosticReason: 'SUPABASE_URL contains a fragment identifier.',
      );
    }

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();

    // 6. Scheme validation: HTTPS required in release/production mode
    if (isProd && scheme != 'https') {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.invalidScheme,
        userMessage: 'Secure HTTPS connection is required in release mode.',
        diagnosticReason: 'SUPABASE_URL does not use HTTPS in release mode.',
      );
    }

    // In debug/development mode, allow https and http (for local Supabase CLI)
    if (!isProd && scheme != 'https' && scheme != 'http') {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.invalidScheme,
        userMessage: 'Invalid URL scheme. Must be HTTP or HTTPS.',
        diagnosticReason: 'SUPABASE_URL has unsupported scheme.',
      );
    }

    // 7. Port validation
    if (uri.hasPort) {
      if (uri.port <= 0 || uri.port > 65535) {
        return const ConfigValidationResult(
          isValid: false,
          status: ConfigValidationStatus.invalidPort,
          userMessage: 'Port is out of valid range (1-65535).',
          diagnosticReason:
              'SUPABASE_URL specifies an out-of-range port number.',
        );
      }
      if (isProd && uri.port != 443) {
        return ConfigValidationResult(
          isValid: false,
          status: ConfigValidationStatus.invalidPort,
          userMessage: 'Non-standard ports are not supported in production.',
          diagnosticReason:
              'SUPABASE_URL specifies non-standard port ${uri.port} in production (only standard port 443 is allowed).',
        );
      }
    }

    // 4. Reject obvious placeholder URLs
    const placeholderHosts = [
      'placeholder',
      'example.com',
      'your-project.supabase.co',
      'your-project-ref.supabase.co',
      'xyz.supabase.co',
    ];
    if (placeholderHosts.contains(host) || host.contains('placeholder')) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.placeholderUrl,
        userMessage: 'Placeholder Supabase URL cannot be used.',
        diagnosticReason: 'SUPABASE_URL contains a placeholder host.',
      );
    }

    // 5. Reject localhost / loopback in release mode
    if (effectiveIsRelease) {
      if (host == 'localhost' ||
          host == '127.0.0.1' ||
          host == '0.0.0.0' ||
          host.endsWith('.local')) {
        return const ConfigValidationResult(
          isValid: false,
          status: ConfigValidationStatus.invalidHost,
          userMessage:
              'Local development server URL cannot be used in release mode.',
          diagnosticReason:
              'SUPABASE_URL points to localhost or loopback in release mode.',
        );
      }
    }

    // 6. Supabase client key presence
    final key = supabaseAnonKey.trim();
    if (key.isEmpty) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.missingKey,
        userMessage: 'Supabase client key is missing.',
        diagnosticReason:
            'SUPABASE_ANON_KEY environment parameter is not set or empty.',
      );
    }

    // 7. Reject obvious placeholder keys
    const placeholderKeys = [
      'placeholder',
      'your-anon-key',
      'your-anon-key-here',
      'test-key',
      'anon-key',
      'ey...mock',
    ];
    if (placeholderKeys.contains(key.toLowerCase()) ||
        key.toLowerCase().contains('placeholder')) {
      return const ConfigValidationResult(
        isValid: false,
        status: ConfigValidationStatus.placeholderKey,
        userMessage: 'Placeholder Supabase client key cannot be used.',
        diagnosticReason: 'SUPABASE_ANON_KEY is a known placeholder string.',
      );
    }

    // 8. Reject development environment configuration in release mode
    if (effectiveIsRelease) {
      final env = appEnv.trim().toLowerCase();
      if (env == 'development' || env == 'dev' || env == 'test') {
        return const ConfigValidationResult(
          isValid: false,
          status: ConfigValidationStatus.invalidEnvironment,
          userMessage:
              'Development environment flag cannot be active in release mode.',
          diagnosticReason: 'APP_ENV is set to development in release mode.',
        );
      }
    }

    return ConfigValidationResult.valid;
  }

  /// Sets configuration overrides for testing.
  /// Cannot disable [isReleaseMode] if [kReleaseMode] is compiled true.
  @visibleForTesting
  static void setTestOverrides({
    String? supabaseUrl,
    String? supabaseAnonKey,
    String? appEnv,
    bool? enableDevMocks,
    bool? isReleaseMode,
  }) {
    if (supabaseUrl != null) _testSupabaseUrl = supabaseUrl;
    if (supabaseAnonKey != null) _testSupabaseAnonKey = supabaseAnonKey;
    if (appEnv != null) _testAppEnv = appEnv;
    if (enableDevMocks != null) _testEnableDevMocks = enableDevMocks;
    if (isReleaseMode != null) _testIsReleaseMode = isReleaseMode;
  }

  /// Clears all test overrides.
  @visibleForTesting
  static void resetForTesting() {
    _testSupabaseUrl = null;
    _testSupabaseAnonKey = null;
    _testAppEnv = null;
    _testEnableDevMocks = null;
    _testIsReleaseMode = null;
  }
}
