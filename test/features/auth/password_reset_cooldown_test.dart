import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/auth/screens/forgot_password_screen.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAuthRepository fakeAuth;

  setUp(() {
    AuthController.resetSessionCooldownForTesting();
    fakeAuth = FakeAuthRepository();
  });

  tearDown(() {
    AuthController.resetSessionCooldownForTesting();
    fakeAuth.dispose();
  });

  group('SEC09-STEP-03: Password Reset Cooldown - Controller Logic', () {
    test('successful reset request starts 60-second cooldown', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      expect(controller.isPasswordResetCooldownActive, isFalse);
      expect(controller.passwordResetCooldownRemaining, Duration.zero);
      expect(controller.passwordResetCooldownUntil, isNull);

      final result = await controller.sendPasswordReset('patient@example.com');

      expect(result.isSuccess, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 60),
      );
      expect(
        controller.passwordResetCooldownUntil,
        mockTime.add(const Duration(seconds: 60)),
      );
      expect(fakeAuth.resetPasswordCallCount, equals(1));

      controller.dispose();
    });

    test('repeated request during cooldown is blocked without network call', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      await controller.sendPasswordReset('patient@example.com');
      expect(fakeAuth.resetPasswordCallCount, equals(1));

      // Advance by 15 seconds
      mockTime = mockTime.add(const Duration(seconds: 15));
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 45),
      );

      // Attempt repeated submission while cooldown is active
      final blockedResult =
          await controller.sendPasswordReset('patient@example.com');

      expect(blockedResult.isFailure, isTrue);
      expect(blockedResult.failureOrNull, isA<RateLimitFailure>());
      final failure = blockedResult.failureOrNull as RateLimitFailure;
      expect(failure.message, contains('Please wait 45 seconds'));
      expect(failure.retryAfter, const Duration(seconds: 45));
      expect(failure.resetAt, DateTime(2026, 11, 9, 10, 1, 0));

      // Assert zero additional network / repository calls occurred
      expect(fakeAuth.resetPasswordCallCount, equals(1));

      controller.dispose();
    });

    test('cooldown expires and permits another request', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      await controller.sendPasswordReset('patient@example.com');
      expect(fakeAuth.resetPasswordCallCount, equals(1));

      // Advance past the 60s cooldown (61s)
      mockTime = mockTime.add(const Duration(seconds: 61));

      expect(controller.isPasswordResetCooldownActive, isFalse);
      expect(controller.passwordResetCooldownRemaining, Duration.zero);

      // Subsequent attempt after expiration succeeds and issues a new repository call
      final nextResult =
          await controller.sendPasswordReset('patient@example.com');

      expect(nextResult.isSuccess, isTrue);
      expect(fakeAuth.resetPasswordCallCount, equals(2));
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 60),
      );

      controller.dispose();
    });

    test('HTTP 429 with Retry-After is respected and configures cooldown', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = RateLimitFailure(
        message: 'Upstream rate limit reached. Please wait 180 seconds.',
        code: 'HTTP_429',
        retryAfter: const Duration(seconds: 180),
        resetAt: mockTime.add(const Duration(seconds: 180)),
      );

      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      final result = await controller.sendPasswordReset('patient@example.com');

      expect(result.isFailure, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 180),
      );
      expect(
        controller.passwordResetCooldownUntil,
        mockTime.add(const Duration(seconds: 180)),
      );
      expect(
        controller.errorMessage,
        'Upstream rate limit reached. Please wait 180 seconds.',
      );

      controller.dispose();
    });

    test('HTTP 429 with resetAt timestamp in future is respected', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = RateLimitFailure(
        message: 'Rate limit hit.',
        code: 'HTTP_429',
        retryAfter: null, // missing retryAfter
        resetAt: mockTime.add(const Duration(seconds: 90)), // valid future resetAt
      );

      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      final result = await controller.sendPasswordReset('patient@example.com');

      expect(result.isFailure, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 90),
      );
      expect(
        controller.passwordResetCooldownUntil,
        mockTime.add(const Duration(seconds: 90)),
      );

      controller.dispose();
    });

    test('HTTP 429 without valid retry metadata uses safe fallback cooldown', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);

      // Case A: missing metadata (null retryAfter, null resetAt)
      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const RateLimitFailure(
        message: 'Too many requests.',
        code: 'HTTP_429',
        retryAfter: null,
        resetAt: null,
      );

      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      final resA = await controller.sendPasswordReset('patient@example.com');
      expect(resA.isFailure, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 60),
      );

      // Expire Case A
      mockTime = mockTime.add(const Duration(seconds: 61));
      expect(controller.isPasswordResetCooldownActive, isFalse);

      // Case B: non-positive / negative retryAfter
      fakeAuth.customFailure = const RateLimitFailure(
        message: 'Too many requests.',
        code: 'HTTP_429',
        retryAfter: Duration(seconds: -15),
        resetAt: null,
      );

      final resB = await controller.sendPasswordReset('patient@example.com');
      expect(resB.isFailure, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 60),
      );

      // Expire Case B
      mockTime = mockTime.add(const Duration(seconds: 61));
      expect(controller.isPasswordResetCooldownActive, isFalse);

      // Case C: resetAt timestamp in the past
      fakeAuth.customFailure = RateLimitFailure(
        message: 'Too many requests.',
        code: 'HTTP_429',
        retryAfter: null,
        resetAt: mockTime.subtract(const Duration(seconds: 30)),
      );

      final resC = await controller.sendPasswordReset('patient@example.com');
      expect(resC.isFailure, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(
        controller.passwordResetCooldownRemaining,
        const Duration(seconds: 60),
      );

      controller.dispose();
    });

    test('failed non-rate-limit request does not start cooldown', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const NetworkFailure(
        message: 'Network connection failed.',
      );

      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      final result = await controller.sendPasswordReset('patient@example.com');

      expect(result.isFailure, isTrue);
      expect(result.failureOrNull, isA<NetworkFailure>());
      expect(controller.isPasswordResetCooldownActive, isFalse);
      expect(controller.passwordResetCooldownRemaining, Duration.zero);
      expect(controller.passwordResetCooldownUntil, isNull);
      expect(controller.errorMessage, 'Network connection failed.');

      // Subsequent attempt after network recovery succeeds immediately without cooldown block
      fakeAuth.shouldFail = false;
      fakeAuth.customFailure = null;

      final retryResult =
          await controller.sendPasswordReset('patient@example.com');
      expect(retryResult.isSuccess, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(fakeAuth.resetPasswordCallCount, equals(2));

      controller.dispose();
    });

    test('rejects invalid or empty email before checking cooldown or making network calls', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      final emptyResult = await controller.sendPasswordReset('');
      expect(emptyResult.isFailure, isTrue);
      expect(emptyResult.failureOrNull, isA<ValidationFailure>());
      expect(fakeAuth.resetPasswordCallCount, equals(0));

      final invalidResult = await controller.sendPasswordReset('not-an-email');
      expect(invalidResult.isFailure, isTrue);
      expect(invalidResult.failureOrNull, isA<ValidationFailure>());
      expect(fakeAuth.resetPasswordCallCount, equals(0));

      controller.dispose();
    });

    test('does not expose account existence and preserves generic success semantics', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      final controller = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      // Unregistered email returns success and activates cooldown generically
      final result =
          await controller.sendPasswordReset('unregistered_user@example.com');
      expect(result.isSuccess, isTrue);
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(controller.errorMessage, isNull);

      controller.dispose();
    });

    test('new AuthController instance within same session inherits active cooldown', () async {
      var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
      final controller1 = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      await controller1.sendPasswordReset('patient@example.com');
      expect(controller1.isPasswordResetCooldownActive, isTrue);

      // Advance clock by 25 seconds
      mockTime = mockTime.add(const Duration(seconds: 25));

      // Construct a fresh AuthController in the same app session
      final controller2 = AuthController(
        authRepository: fakeAuth,
        nowProvider: () => mockTime,
      );

      expect(controller2.isPasswordResetCooldownActive, isTrue);
      expect(
        controller2.passwordResetCooldownRemaining,
        const Duration(seconds: 35),
      );

      // Repeated submission via second controller is blocked without network call
      final blocked =
          await controller2.sendPasswordReset('patient@example.com');
      expect(blocked.isFailure, isTrue);
      expect(blocked.failureOrNull, isA<RateLimitFailure>());
      expect(fakeAuth.resetPasswordCallCount, equals(1));

      controller1.dispose();
      controller2.dispose();
    });
  });

  group('SEC09-STEP-03: Widget Lifecycle & Cooldown UI Persistence', () {
    testWidgets(
      'controller state survives screen disposal and recreation within the same session',
      (tester) async {
        var mockTime = DateTime(2026, 11, 9, 10, 0, 0);
        final controller = AuthController(
          authRepository: fakeAuth,
          nowProvider: () => mockTime,
        );

        final navigatorKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          ChangeNotifierProvider<AuthController>.value(
            value: controller,
            child: MaterialApp(
              navigatorKey: navigatorKey,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () {
                      Navigator.of(ctx).push(
                        MaterialPageRoute(
                          builder: (_) => const ForgotPasswordScreen(),
                        ),
                      );
                    },
                    child: const Text('Open Forgot Password'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Navigate to ForgotPasswordScreen
        await tester.tap(find.text('Open Forgot Password'));
        await tester.pumpAndSettle();
        expect(find.byType(ForgotPasswordScreen), findsOneWidget);
        expect(find.text('Send Reset Link'), findsOneWidget);

        // 2. Submit password reset request
        await tester.enterText(
          find.byType(TextField).first,
          'patient@example.com',
        );
        await tester.tap(find.text('Send Reset Link'));
        await tester.pumpAndSettle();

        // Success dialog sheet appears
        expect(find.text('Email sent successfully'), findsOneWidget);
        expect(controller.isPasswordResetCooldownActive, isTrue);

        // 3. Close the modal sheet and pop ForgotPasswordScreen back to root (disposing screen widget)
        await tester.tap(find.widgetWithText(ElevatedButton, 'Back to Login'));
        await tester.pumpAndSettle();

        // Verify we are back on root and ForgotPasswordScreen is disposed
        expect(find.byType(ForgotPasswordScreen), findsNothing);

        // 4. Advance time by 20 seconds during the session
        mockTime = mockTime.add(const Duration(seconds: 20));

        // 5. Reopen ForgotPasswordScreen (new instance of screen in same session)
        await tester.tap(find.text('Open Forgot Password'));
        await tester.pumpAndSettle();
        expect(find.byType(ForgotPasswordScreen), findsOneWidget);

        // 6. Verify button shows active cooldown countdown and is disabled
        expect(find.text('Resend in 40s'), findsOneWidget);

        final button = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
        expect(button.onPressed, isNull); // Button is disabled

        // 7. Verify tapping disabled button does not trigger any network call
        await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(fakeAuth.resetPasswordCallCount, equals(1));

        controller.dispose();
      },
    );
  });
}
