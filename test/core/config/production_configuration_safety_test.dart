import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:nuroved_patient/app/app_binding.dart';
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/config/app_config.dart';
import 'package:nuroved_patient/core/repositories/auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/repositories/profile_repository.dart';
import 'package:nuroved_patient/core/repositories/supabase/supabase_auth_repository.dart';
import 'package:nuroved_patient/core/widgets/configuration_error_screen.dart';

void main() {
  setUp(() {
    AppConfig.resetForTesting();
  });

  tearDown(() {
    AppConfig.resetForTesting();
  });

  group('SEC-07: Production Configuration Safety & Fail-Closed Behavior', () {
    testWidgets(
      '1. Release + valid configuration selects real Supabase repositories',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: 'https://xyz123.supabase.co',
          supabaseAnonKey: 'valid_publishable_anon_key_for_testing_123',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                final authRepo = Provider.of<AuthRepository>(context, listen: false);
                final profileRepo = Provider.of<ProfileRepository>(context, listen: false);
                return MaterialApp(
                  home: Scaffold(
                    body: Text(
                      'Auth: ${authRepo.runtimeType}, Profile: ${profileRepo.runtimeType}',
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsNothing);
        expect(AppRouter.authRepository, isA<SupabaseAuthRepository>());
        expect(find.text('Auth: SupabaseAuthRepository, Profile: SupabaseProfileRepository'), findsOneWidget);
      },
    );

    testWidgets(
      '2. Release + missing URL fails closed and displays error screen',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: '',
          supabaseAnonKey: 'valid_publishable_anon_key_for_testing_123',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Protected Content'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Service Unavailable'), findsOneWidget);
        expect(
          find.textContaining('The application cannot securely connect to the healthcare service'),
          findsOneWidget,
        );
        expect(find.text('Protected Content'), findsNothing);
        expect(AppRouter.authRepository, isNot(isA<FakeAuthRepository>()));
      },
    );

    testWidgets(
      '3. Release + missing anon/publishable key fails closed',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: 'https://xyz123.supabase.co',
          supabaseAnonKey: '',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Protected Content'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Protected Content'), findsNothing);
      },
    );

    testWidgets(
      '4. Release + malformed URL fails closed',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: 'not_a_valid_url_at_all',
          supabaseAnonKey: 'valid_publishable_anon_key_for_testing_123',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Protected Content'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Protected Content'), findsNothing);
      },
    );

    testWidgets(
      '5. Release + HTTP URL fails closed',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: 'http://insecure.supabase.co',
          supabaseAnonKey: 'valid_publishable_anon_key_for_testing_123',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Protected Content'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Protected Content'), findsNothing);
      },
    );

    testWidgets(
      '6. Release + placeholder/local development URL fails closed',
      (WidgetTester tester) async {
        final dangerousUrls = [
          'https://localhost:8000',
          'https://127.0.0.1:54321',
          'https://0.0.0.0:8080',
          'https://device.local',
          'https://example.com',
          'https://your-project.supabase.co',
          'https://xyz.supabase.co',
        ];

        for (final dangerousUrl in dangerousUrls) {
          AppConfig.setTestOverrides(
            isReleaseMode: true,
            supabaseUrl: dangerousUrl,
            supabaseAnonKey: 'valid_publishable_anon_key_for_testing_123',
            appEnv: 'production',
          );

          await tester.pumpWidget(
            const AppBinding(
              child: MaterialApp(home: Scaffold(body: Text('Should Not Render'))),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byType(ConfigurationErrorScreen),
            findsOneWidget,
            reason: 'URL $dangerousUrl must fail closed in release mode',
          );
          expect(find.text('Should Not Render'), findsNothing);
        }
      },
    );

    testWidgets(
      '7. Debug + valid configuration selects real repositories',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          supabaseUrl: 'https://dev-project.supabase.co',
          supabaseAnonKey: 'valid_dev_publishable_key_123',
          appEnv: 'development',
        );

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                final authRepo = Provider.of<AuthRepository>(context, listen: false);
                return MaterialApp(
                  home: Scaffold(body: Text('Auth: ${authRepo.runtimeType}')),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsNothing);
        expect(find.text('Auth: SupabaseAuthRepository'), findsOneWidget);
        expect(AppRouter.authRepository, isA<SupabaseAuthRepository>());
      },
    );

    testWidgets(
      '8. Debug + invalid configuration + explicit mock flag selects fake repositories',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          supabaseUrl: '',
          supabaseAnonKey: '',
          enableDevMocks: true,
        );

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                final authRepo = Provider.of<AuthRepository>(context, listen: false);
                final profileRepo = Provider.of<ProfileRepository>(context, listen: false);
                return MaterialApp(
                  home: Scaffold(
                    body: Text(
                      'Auth: ${authRepo.runtimeType}, Profile: ${profileRepo.runtimeType}',
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsNothing);
        expect(find.text('Auth: FakeAuthRepository, Profile: FakeProfileRepository'), findsOneWidget);
        expect(AppRouter.authRepository, isA<FakeAuthRepository>());
      },
    );

    testWidgets(
      '9. Debug + invalid configuration without explicit mock flag fails closed',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: false,
          supabaseUrl: '',
          supabaseAnonKey: '',
          enableDevMocks: false,
        );

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Content'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Configuration Required'), findsOneWidget);
        expect(find.text('Development Guidance'), findsOneWidget);
        expect(find.text('Content'), findsNothing);
      },
    );

    testWidgets(
      '10. Explicit test dependency injection works in test mode',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(isReleaseMode: false);
        final injectedAuth = FakeAuthRepository();
        final injectedProfile = FakeProfileRepository();

        await tester.pumpWidget(
          AppBinding(
            authRepository: injectedAuth,
            profileRepository: injectedProfile,
            child: Builder(
              builder: (context) {
                final authRepo = Provider.of<AuthRepository>(context, listen: false);
                final profileRepo = Provider.of<ProfileRepository>(context, listen: false);
                return MaterialApp(
                  home: Scaffold(
                    body: Text('Auth: ${authRepo == injectedAuth}, Profile: ${profileRepo == injectedProfile}'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsNothing);
        expect(find.text('Auth: true, Profile: true'), findsOneWidget);
        expect(AppRouter.authRepository, equals(injectedAuth));
        injectedAuth.dispose();
      },
    );

    testWidgets(
      '11. Release mode rejects injected fake repositories',
      (WidgetTester tester) async {
        // Create fake repos outside release mode first
        AppConfig.setTestOverrides(isReleaseMode: false);
        final fakeAuth = FakeAuthRepository();
        final fakeProfile = FakeProfileRepository();

        // Now activate release mode with valid credentials
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: 'https://valid-prod.supabase.co',
          supabaseAnonKey: 'valid_key_12345678901234567890',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          AppBinding(
            authRepository: fakeAuth,
            profileRepository: fakeProfile,
            child: const MaterialApp(home: Scaffold(body: Text('Must Not Appear'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Must Not Appear'), findsNothing);
        fakeAuth.dispose();
      },
    );

    test(
      '11b. FakeAuthRepository and FakeProfileRepository constructors throw StateError in release mode',
      () {
        AppConfig.setTestOverrides(isReleaseMode: true);

        expect(
          () => FakeAuthRepository(),
          throwsA(isA<StateError>().having((e) => e.message, 'message', contains('prohibited in release mode'))),
        );

        expect(
          () => FakeProfileRepository(),
          throwsA(isA<StateError>().having((e) => e.message, 'message', contains('prohibited in release mode'))),
        );
      },
    );

    testWidgets(
      '12. Release mode cannot enable mocks even when ENABLE_DEV_MOCKS=true',
      (WidgetTester tester) async {
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          enableDevMocks: true,
          supabaseUrl: '',
          supabaseAnonKey: '',
          appEnv: 'production',
        );

        expect(AppConfig.isDevMocksEnabled, isFalse);

        await tester.pumpWidget(
          const AppBinding(
            child: MaterialApp(home: Scaffold(body: Text('Protected'))),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.text('Protected'), findsNothing);
      },
    );

    testWidgets(
      '13. Retry revalidates configuration and does not reuse stale initialization state',
      (WidgetTester tester) async {
        // Start unconfigured in release mode
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: '',
          supabaseAnonKey: '',
          appEnv: 'production',
        );

        await tester.pumpWidget(
          AppBinding(
            child: Builder(
              builder: (context) {
                final authRepo = Provider.of<AuthRepository>(context, listen: false);
                return MaterialApp(
                  home: Scaffold(body: Text('Active Auth: ${authRepo.runtimeType}')),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsOneWidget);
        expect(find.textContaining('Active Auth'), findsNothing);

        // Fix configuration dynamically
        AppConfig.setTestOverrides(
          isReleaseMode: true,
          supabaseUrl: 'https://healed-prod.supabase.co',
          supabaseAnonKey: 'valid_publishable_key_healed_12345',
          appEnv: 'production',
        );

        // Tap Retry
        await tester.tap(find.byType(ElevatedButton));
        await tester.pumpAndSettle();

        expect(find.byType(ConfigurationErrorScreen), findsNothing);
        expect(find.text('Active Auth: SupabaseAuthRepository'), findsOneWidget);
        expect(AppRouter.authRepository, isA<SupabaseAuthRepository>());
      },
    );
  });
}
