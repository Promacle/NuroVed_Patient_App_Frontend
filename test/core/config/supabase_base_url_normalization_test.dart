import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_profile_repository.dart';

void main() {
  setUp(() {
    AppConfig.resetForTesting();
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC08-F05: Base URL Normalization Unit Tests', () {
    test('normalizeBaseUrl trims surrounding whitespace', () {
      expect(
        AppConfig.normalizeBaseUrl('  https://xyz123.supabase.co  '),
        equals('https://xyz123.supabase.co'),
      );
    });

    test('normalizeBaseUrl strips single and multiple trailing slashes', () {
      expect(
        AppConfig.normalizeBaseUrl('https://xyz123.supabase.co/'),
        equals('https://xyz123.supabase.co'),
      );
      expect(
        AppConfig.normalizeBaseUrl('https://xyz123.supabase.co///'),
        equals('https://xyz123.supabase.co'),
      );
      expect(
        AppConfig.normalizeBaseUrl('  https://xyz123.supabase.co//  '),
        equals('https://xyz123.supabase.co'),
      );
    });

    test('normalizeBaseUrl preserves valid path segments without trailing slash', () {
      expect(
        AppConfig.normalizeBaseUrl('https://custom.hospital.org/supabase/'),
        equals('https://custom.hospital.org/supabase'),
      );
    });

    test('normalizeBaseUrl returns empty string for null, empty, or whitespace-only input', () {
      expect(AppConfig.normalizeBaseUrl(null), equals(''));
      expect(AppConfig.normalizeBaseUrl(''), equals(''));
      expect(AppConfig.normalizeBaseUrl('   '), equals(''));
    });

    test('normalizeBaseUrl preserves protocol indicator if passed alone', () {
      expect(AppConfig.normalizeBaseUrl('https://'), equals('https://'));
    });

    test('supabaseUrl getter automatically normalizes raw configuration', () {
      AppConfig.setTestOverrides(
        supabaseUrl: '  https://valid-project.supabase.co///  ',
      );
      expect(AppConfig.supabaseUrl, equals('https://valid-project.supabase.co'));
      expect(
        AppConfig.rawSupabaseUrl,
        equals('  https://valid-project.supabase.co///  '),
      );
    });
  });

  group('SEC08-F05: Endpoint Construction Without Duplicate Slashes', () {
    test('concatenating rest and auth endpoints produces clean single-slash URIs', () {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://valid-project.supabase.co///',
      );

      final restUrl = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/profiles');
      expect(restUrl.path, equals('/rest/v1/profiles'));
      expect(restUrl.toString(), equals('https://valid-project.supabase.co/rest/v1/profiles'));

      final authUrl = Uri.parse('${AppConfig.supabaseUrl}/auth/v1/token');
      expect(authUrl.path, equals('/auth/v1/token'));
      expect(authUrl.toString(), equals('https://valid-project.supabase.co/auth/v1/token'));
    });

    test('custom domain with path prefix produces clean paths', () {
      AppConfig.setTestOverrides(
        supabaseUrl: 'https://custom.health.org/api/supabase/',
      );

      final url = Uri.parse('${AppConfig.supabaseUrl}/rest/v1/family_members');
      expect(url.path, equals('/api/supabase/rest/v1/family_members'));
      expect(url.toString(), equals('https://custom.health.org/api/supabase/rest/v1/family_members'));
    });
  });

  group('SEC08-F05: Configuration Validation Rules', () {
    const validAnonKey = 'valid_anon_key_for_testing_1234567890';

    test('accepts valid HTTPS Supabase project URL', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://valid-project.supabase.co',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isTrue);
      expect(result.status, equals(ConfigValidationStatus.valid));
      expect(AppConfig.isBackendConfigured, isTrue);
    });

    test('accepts valid custom domain in production', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://api.hospital-care.org',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isTrue);
      expect(result.status, equals(ConfigValidationStatus.valid));
    });

    test('rejects missing scheme or host', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'valid-project.supabase.co',
        supabaseAnonKey: validAnonKey,
      );
      final r1 = AppConfig.validateConfiguration();
      expect(r1.isValid, isFalse);
      expect(r1.status, equals(ConfigValidationStatus.malformedUrl));

      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://',
        supabaseAnonKey: validAnonKey,
      );
      final r2 = AppConfig.validateConfiguration();
      expect(r2.isValid, isFalse);
      expect(r2.status, equals(ConfigValidationStatus.malformedUrl));
    });

    test('rejects embedded credentials in base URL', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://admin:secret123@valid-project.supabase.co',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isFalse);
      expect(result.status, equals(ConfigValidationStatus.invalidCredentials));
      expect(result.userMessage, contains('Embedded credentials'));
      expect(AppConfig.isBackendConfigured, isFalse);
    });

    test('rejects query strings in base URL', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://valid-project.supabase.co?token=evil_token',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isFalse);
      expect(result.status, equals(ConfigValidationStatus.invalidQueryOrFragment));
      expect(result.userMessage, contains('Query strings'));
      expect(AppConfig.isBackendConfigured, isFalse);
    });

    test('rejects fragments in base URL', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://valid-project.supabase.co#anchor',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isFalse);
      expect(result.status, equals(ConfigValidationStatus.invalidQueryOrFragment));
      expect(result.userMessage, contains('Fragments'));
      expect(AppConfig.isBackendConfigured, isFalse);
    });

    test('enforces HTTPS in production mode and rejects HTTP', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'http://valid-project.supabase.co',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isFalse);
      expect(result.status, equals(ConfigValidationStatus.invalidScheme));
      expect(result.userMessage, contains('HTTPS'));
      expect(AppConfig.isBackendConfigured, isFalse);
    });

    test('allows HTTP in development mode for local development', () {
      AppConfig.setTestOverrides(
        isReleaseMode: false,
        appEnv: 'development',
        supabaseUrl: 'http://127.0.0.1:54321',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isTrue);
      expect(result.status, equals(ConfigValidationStatus.valid));
    });

    test('port validation: permits standard port 443 in production', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://valid-project.supabase.co:443',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isTrue);
      expect(result.status, equals(ConfigValidationStatus.valid));
    });

    test('port validation: rejects non-standard ports in production', () {
      // Port 8080
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://valid-project.supabase.co:8080',
        supabaseAnonKey: validAnonKey,
      );
      final r1 = AppConfig.validateConfiguration();
      expect(r1.isValid, isFalse);
      expect(r1.status, equals(ConfigValidationStatus.invalidPort));
      expect(r1.userMessage, contains('Non-standard ports'));

      // Port 22 (SSH)
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://valid-project.supabase.co:22',
        supabaseAnonKey: validAnonKey,
      );
      final r2 = AppConfig.validateConfiguration();
      expect(r2.isValid, isFalse);
      expect(r2.status, equals(ConfigValidationStatus.invalidPort));
    });

    test('port validation: permits local CLI port 54321 in development', () {
      AppConfig.setTestOverrides(
        isReleaseMode: false,
        appEnv: 'development',
        supabaseUrl: 'http://127.0.0.1:54321',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isTrue);
      expect(result.status, equals(ConfigValidationStatus.valid));
    });

    test('rejects completely malformed URL strings', () {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'not_a_valid_url_at_all',
        supabaseAnonKey: validAnonKey,
      );

      final result = AppConfig.validateConfiguration();
      expect(result.isValid, isFalse);
      expect(result.status, equals(ConfigValidationStatus.malformedUrl));
    });
  });

  group('SEC08-F05: Repositories Fail Closed on Invalid Base URL', () {
    test('SupabaseAuthRepository signInWithEmail returns ConfigFailure when base URL is invalid', () async {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://user:pass@invalid.supabase.co', // Embedded credentials
        supabaseAnonKey: 'some_key',
      );

      final authRepo = SupabaseAuthRepository();
      final result = await authRepo.signIn(
        email: 'patient@example.com',
        password: 'Password123!',
      );

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ConfigFailure>());
      expect(result.failureOrNull?.message, contains('Backend is not configured'));
    });

    test('SupabaseProfileRepository getProfile returns ConfigFailure when base URL is invalid', () async {
      AppConfig.setTestOverrides(
        isReleaseMode: true,
        appEnv: 'production',
        supabaseUrl: 'https://invalid.supabase.co?token=evil', // Query string
        supabaseAnonKey: 'some_key',
      );

      final profileRepo = SupabaseProfileRepository();
      final result = await profileRepo.getProfile();

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<ConfigFailure>());
      expect(result.failureOrNull?.message, contains('Backend is not configured'));
    });
  });
}
