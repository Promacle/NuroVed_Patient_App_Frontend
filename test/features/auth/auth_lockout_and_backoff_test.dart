import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/errors/failures.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/utils/result.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/auth/screens/login_screen.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAuthRepository fakeAuth;
  late AuthController controller;
  late DateTime currentTime;
  bool isDisposed = false;

  DateTime nowProvider() => currentTime;

  setUp(() {
    isDisposed = false;
    currentTime = DateTime(2026, 11, 9, 12, 0, 0);
    AuthController.resetSignInLockoutsForTesting();
    AuthController.resetSessionCooldownForTesting();
    AuthController.resetGlobalBurstForTesting();

    fakeAuth = FakeAuthRepository();
    controller = AuthController(
      authRepository: fakeAuth,
      nowProvider: nowProvider,
    );
  });

  tearDown(() {
    if (!isDisposed) {
      controller.dispose();
    }
    fakeAuth.dispose();
    AuthController.resetSignInLockoutsForTesting();
    AuthController.resetSessionCooldownForTesting();
    AuthController.resetGlobalBurstForTesting();
  });

  group('SEC09-STEP-04B: Progressive Sign-In Backoff Policy', () {
    test('1. Four invalid-credential failures do not trigger cooldown', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      for (int i = 1; i <= 4; i++) {
        final success = await controller.signIn();
        expect(success, isFalse);
        expect(fakeAuth.signInCallCount, equals(i));
        expect(controller.getAccountFailureCount('alice@example.com'), equals(i));
        expect(controller.isSignInCooldownActive, isFalse);
        expect(controller.signInCooldownRemaining, equals(Duration.zero));
        expect(controller.errorMessage, contains('Invalid email or password'));
      }
    });

    test('2. Fifth failure triggers 30-second cooldown and blocks repository call', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      // First 4 failures
      for (int i = 0; i < 4; i++) {
        await controller.signIn();
      }

      // 5th failure
      final success = await controller.signIn();
      expect(success, isFalse);
      expect(fakeAuth.signInCallCount, equals(5));
      expect(controller.getAccountFailureCount('alice@example.com'), equals(5));
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 30)));
      expect(controller.errorMessage, contains('Too many failed sign-in attempts'));

      // Immediate 6th attempt during cooldown is blocked before hitting repository
      final blockedSuccess = await controller.signIn();
      expect(blockedSuccess, isFalse);
      expect(fakeAuth.signInCallCount, equals(5), reason: 'Repository must not be called during cooldown');
      expect(controller.errorMessage, contains('Please wait 30 seconds'));
    });

    test('3. Sixth failure triggers 60-second cooldown', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 30)));

      // Advance clock past the 30-second cooldown
      currentTime = currentTime.add(const Duration(seconds: 30));
      expect(controller.isSignInCooldownActive, isFalse);

      // 6th failure
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(6));
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 60)));
      expect(fakeAuth.signInCallCount, equals(6));
    });

    test('4. Seventh failure triggers 120-second cooldown', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      // Fail 6 times with time advancing past each cooldown
      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      currentTime = currentTime.add(const Duration(seconds: 30));
      await controller.signIn(); // 6th failure (60s)
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 60)));

      // Advance clock past 60s
      currentTime = currentTime.add(const Duration(seconds: 60));
      expect(controller.isSignInCooldownActive, isFalse);

      // 7th failure
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(7));
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 120)));
      expect(fakeAuth.signInCallCount, equals(7));
    });

    test('5. Eighth and later failures trigger maximum 300-second cooldown cap', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      // 1-5 failures
      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      currentTime = currentTime.add(const Duration(seconds: 30));
      // 6th failure
      await controller.signIn();
      currentTime = currentTime.add(const Duration(seconds: 60));
      // 7th failure
      await controller.signIn();
      currentTime = currentTime.add(const Duration(seconds: 120));

      // 8th failure
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(8));
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 300)));

      // Advance clock past 300s
      currentTime = currentTime.add(const Duration(seconds: 300));
      expect(controller.isSignInCooldownActive, isFalse);

      // 9th failure - should still clamp to 300s
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(9));
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 300)));
    });

    test('6. Successful sign-in resets the account failure counter', () async {
      // Register account first
      await fakeAuth.signUp(
        email: 'alice@example.com',
        password: 'ValidPassword123!',
        name: 'Alice',
        acknowledgedTerms: true,
      );
      await fakeAuth.signOut();

      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      // Fail 4 times
      for (int i = 0; i < 4; i++) {
        await controller.signIn();
      }
      expect(controller.getAccountFailureCount('alice@example.com'), equals(4));

      // Now authenticate successfully
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'ValidPassword123!';
      final success = await controller.signIn();

      expect(success, isTrue);
      expect(controller.isAuthenticated, isTrue);
      expect(controller.getAccountFailureCount('alice@example.com'), equals(0));
      expect(controller.isSignInCooldownActive, isFalse);

      // Sign out and verify counter starts from 0 again
      await controller.logout();
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPasswordAgain';
      await controller.signIn();

      expect(controller.getAccountFailureCount('alice@example.com'), equals(1));
      expect(controller.isSignInCooldownActive, isFalse);
    });
  });

  group('SEC09-STEP-04B: HTTP 429 & Retry-After Handling', () {
    test('7. HTTP 429 with Retry-After is respected and does not increment failure count', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'Password123!';

      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const RateLimitFailure(
        message: 'Rate limit reached from upstream.',
        code: 'HTTP_429',
        retryAfter: Duration(seconds: 180),
      );

      final success = await controller.signIn();
      expect(success, isFalse);
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 180)));
      expect(controller.getAccountFailureCount('alice@example.com'), equals(0),
          reason: 'Rate limit responses must not be counted as invalid-credential attempts');
      expect(controller.errorMessage, contains('Rate limit reached from upstream'));
    });

    test('8. HTTP 429 without valid metadata uses safe 60-second fallback', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'Password123!';

      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const RateLimitFailure(
        message: 'Rate limit exceeded.',
        code: 'HTTP_429',
        retryAfter: null,
        resetAt: null,
      );

      final success = await controller.signIn();
      expect(success, isFalse);
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 60)));
      expect(controller.getAccountFailureCount('alice@example.com'), equals(0));
    });

    test('HTTP 429 respects future resetAt timestamp when retryAfter is absent', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'Password123!';

      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = RateLimitFailure(
        message: 'Rate limit exceeded.',
        code: 'HTTP_429',
        resetAt: currentTime.add(const Duration(seconds: 90)),
      );

      final success = await controller.signIn();
      expect(success, isFalse);
      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 90)));
    });

    test('HTTP 429 clamps excessively large upstream cooldown to 24 hours', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'Password123!';

      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const RateLimitFailure(
        message: 'Too many requests.',
        code: 'HTTP_429',
        retryAfter: Duration(days: 30),
      );

      await controller.signIn();
      expect(controller.signInCooldownRemaining, equals(const Duration(hours: 24)));
    });
  });

  group('SEC09-STEP-04B: Failure Classification', () {
    test('9. Network failures do not increment invalid-credential counters', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'Password123!';

      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const NetworkFailure(
        message: 'Network connection aborted.',
      );

      for (int i = 0; i < 5; i++) {
        final success = await controller.signIn();
        expect(success, isFalse);
      }

      expect(controller.getAccountFailureCount('alice@example.com'), equals(0));
      expect(controller.isSignInCooldownActive, isFalse);
      expect(controller.signInCooldownRemaining, equals(Duration.zero));
    });

    test('10. Validation and unrelated server failures do not increment counters', () async {
      // Local validation failure - empty password
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = '';
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(0));

      // Local validation failure - bad email format
      controller.emailController.text = 'not-an-email';
      controller.passwordController.text = 'ValidPassword123!';
      await controller.signIn();
      expect(controller.getAccountFailureCount('not-an-email'), equals(0));

      // Server error
      fakeAuth.shouldFail = true;
      fakeAuth.customFailure = const ServerFailure(
        message: 'Internal database 500 error',
      );
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'ValidPassword123!';
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(0));

      // Non-credential AuthFailure (e.g. unconfirmed email)
      fakeAuth.customFailure = const AuthFailure(
        message: 'Email address not confirmed. Please check your inbox.',
        code: 'email_not_confirmed',
      );
      await controller.signIn();
      expect(controller.getAccountFailureCount('alice@example.com'), equals(0));
      expect(controller.isSignInCooldownActive, isFalse);
    });
  });

  group('SEC09-STEP-04B: Lifecycle, Re-creation & Identity Scoping', () {
    test('11. Controller recreation preserves active cooldown', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      // Trigger 5th failure for 30s cooldown
      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      expect(controller.isSignInCooldownActive, isTrue);

      // Advance clock by 10s (20s remaining)
      currentTime = currentTime.add(const Duration(seconds: 10));

      // Dispose controller 1 and create controller 2
      controller.dispose();
      final controller2 = AuthController(
        authRepository: fakeAuth,
        nowProvider: nowProvider,
      );
      controller = controller2; // Assign so tearDown disposes controller2
      controller.emailController.text = 'alice@example.com';

      expect(controller.isSignInCooldownActive, isTrue);
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 20)));
      expect(controller.getAccountFailureCount('alice@example.com'), equals(5));

      // Attempt login via controller 2 is blocked
      final blocked = await controller.signIn();
      expect(blocked, isFalse);
      expect(fakeAuth.signInCallCount, equals(5), reason: 'Recreated controller must block pre-flight');
    });

    test("12. Alice's failures do not lock out Bob (Account-switching isolation)", () async {
      // Alice fails 5 times and is locked out for 30s
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';
      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      expect(controller.isSignInCooldownActiveFor('alice@example.com'), isTrue);

      // Register Bob and switch account on the same device
      await fakeAuth.signUp(
        email: 'bob@example.com',
        password: 'BobsPassword123!',
        name: 'Bob',
        acknowledgedTerms: true,
      );
      await fakeAuth.signOut();

      controller.emailController.text = 'bob@example.com';
      controller.passwordController.text = 'BobsPassword123!';

      expect(controller.isSignInCooldownActiveFor('bob@example.com'), isFalse);
      expect(controller.isSignInCooldownActive, isFalse);

      final success = await controller.signIn();
      expect(success, isTrue);
      expect(controller.currentUser?.email, equals('bob@example.com'));
    });

    test('Email normalization prevents case and whitespace bypass', () async {
      controller.emailController.text = '  ALICE@example.COM  ';
      controller.passwordController.text = 'WrongPassword';

      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      expect(controller.isSignInCooldownActiveFor('alice@example.com'), isTrue);
      expect(controller.isSignInCooldownActiveFor('ALICE@EXAMPLE.COM'), isTrue);
      expect(controller.isSignInCooldownActiveFor('  alice@example.com '), isTrue);
    });

    test('Bounded LRU eviction evicts oldest account entries beyond 20', () async {
      // Space attempts out to isolate account-level LRU testing from rolling 60s global burst window
      for (int i = 1; i <= 20; i++) {
        final email = 'user$i@example.com';
        controller.emailController.text = email;
        controller.passwordController.text = 'WrongPassword';
        currentTime = currentTime.add(const Duration(seconds: 10));
        await controller.signIn();
      }

      expect(controller.getAccountFailureCount('user1@example.com'), equals(1));

      // Adding 21st account evicts user1 (the oldest by lastAttemptAt)
      currentTime = currentTime.add(const Duration(seconds: 10));
      controller.emailController.text = 'user21@example.com';
      controller.passwordController.text = 'WrongPassword';
      await controller.signIn();

      expect(controller.getAccountFailureCount('user21@example.com'), equals(1));
      expect(controller.getAccountFailureCount('user1@example.com'), equals(0),
          reason: 'user1 must have been evicted by the bounded 20-entry LRU cache');
      expect(controller.getAccountFailureCount('user2@example.com'), equals(1));
    });
  });

  group('SEC09-STEP-04B: Global Device Burst Guard', () {
    test('13. Global burst guard activates after 15 failures across all identities in 60s', () async {
      // Record 16 failures at currentTime
      for (int i = 1; i <= 16; i++) {
        AuthController.recordGlobalFailureForTesting(currentTime);
      }

      expect(controller.isGlobalBurstActive, isTrue);
      expect(controller.globalBurstRemaining, equals(const Duration(seconds: 30)));

      // Even a completely new identity with 0 local failures is protected by the burst throttle
      controller.emailController.text = 'brandnew@example.com';
      controller.passwordController.text = 'Password123!';
      expect(controller.isSignInCooldownActive, isTrue);

      final success = await controller.signIn();
      expect(success, isFalse);
      expect(controller.errorMessage, contains('Too many sign-in attempts on this device'));
      expect(fakeAuth.signInCallCount, equals(0));
    });

    test('14. Global burst guard expires after 30 seconds', () async {
      for (int i = 1; i <= 16; i++) {
        AuthController.recordGlobalFailureForTesting(currentTime);
      }
      expect(controller.isGlobalBurstActive, isTrue);

      // Advance clock past 30 seconds
      currentTime = currentTime.add(const Duration(seconds: 30));
      expect(controller.isGlobalBurstActive, isFalse);

      controller.emailController.text = 'charlie@example.com';
      expect(controller.isSignInCooldownActive, isFalse);
    });

    test('Global burst does not shorten longer active account cooldown', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      // Alice reaches 7th failure (120s cooldown)
      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      currentTime = currentTime.add(const Duration(seconds: 30));
      await controller.signIn(); // 6th failure
      currentTime = currentTime.add(const Duration(seconds: 60));
      await controller.signIn(); // 7th failure: 120s
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 120)));

      // Trigger global burst (30s)
      for (int i = 0; i < 16; i++) {
        AuthController.recordGlobalFailureForTesting(currentTime);
      }
      expect(controller.isGlobalBurstActive, isTrue);
      expect(controller.globalBurstRemaining, equals(const Duration(seconds: 30)));

      // Effective cooldown for Alice MUST remain 120s, NOT shortened to 30s
      expect(controller.signInCooldownRemaining, equals(const Duration(seconds: 120)));
    });
  });

  group('SEC09-STEP-04B: Concurrency, Re-entrancy & Password Reset Independence', () {
    test('15. Concurrent/re-entrant sign-in calls do not dispatch duplicate requests', () async {
      final slowRepo = _SlowFakeAuthRepository();
      final testController = AuthController(
        authRepository: slowRepo,
        nowProvider: nowProvider,
      );

      testController.emailController.text = 'test@example.com';
      testController.passwordController.text = 'Password123!';

      // Fire first sign-in (slow)
      final future1 = testController.signIn();
      // Fire second sign-in while first is in flight
      final future2 = testController.signIn();

      final results = await Future.wait([future1, future2]);

      // One call must have been rejected by the re-entrancy guard
      expect(results.contains(false), isTrue);
      expect(slowRepo.callCount, equals(1), reason: 'Re-entrancy guard must prevent duplicate repository calls');

      testController.dispose();
      slowRepo.dispose();
    });

    test('16. Existing password-reset cooldown remains unaffected and independent', () async {
      final resetResult = await controller.sendPasswordReset('alice@example.com');
      expect(resetResult.isSuccess, isTrue);

      // Password reset cooldown is active
      expect(controller.isPasswordResetCooldownActive, isTrue);
      expect(controller.passwordResetCooldownRemaining.inSeconds, equals(60));

      // Sign-in cooldown is completely independent and inactive
      controller.emailController.text = 'alice@example.com';
      expect(controller.isSignInCooldownActive, isFalse);
      expect(controller.signInCooldownRemaining, equals(Duration.zero));
    });

    test('17. Timer disposal and deterministic expiry work correctly', () async {
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';

      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      expect(controller.isSignInCooldownActive, isTrue);

      // Controller disposal cancels timer without throwing
      expect(() => controller.dispose(), returnsNormally);

      // Create fresh controller after time elapses
      currentTime = currentTime.add(const Duration(seconds: 30));
      final controller2 = AuthController(
        authRepository: fakeAuth,
        nowProvider: nowProvider,
      );
      controller = controller2; // Assign so tearDown disposes controller2
      controller.emailController.text = 'alice@example.com';

      expect(controller.isSignInCooldownActive, isFalse);
    });
  });

  group('SEC09-STEP-04B: UI Widget Behavior', () {
    testWidgets('Disables sign-in button and displays countdown text on LoginScreen during backoff', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChangeNotifierProvider<AuthController>.value(
            value: controller,
            child: const Scaffold(body: LoginScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter credentials
      controller.emailController.text = 'alice@example.com';
      controller.passwordController.text = 'WrongPassword';
      controller.onFieldChanged();
      await tester.pump();

      // Fail 5 times
      for (int i = 0; i < 5; i++) {
        await controller.signIn();
      }
      await tester.pump();

      // Verify sign-in button is disabled
      final buttonFinder = find.byType(ElevatedButton);
      expect(buttonFinder, findsOneWidget);
      final elevatedButton = tester.widget<ElevatedButton>(buttonFinder);
      expect(elevatedButton.onPressed, isNull, reason: 'Sign-in button must be disabled during cooldown');

      // Verify countdown text
      expect(find.text('Retry in 30s'), findsOneWidget);
      expect(find.byIcon(Icons.timer_outlined), findsOneWidget);

      // Advance clock by 10 seconds
      currentTime = currentTime.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));
      controller.onFieldChanged();
      await tester.pump();
      expect(find.text('Retry in 20s'), findsOneWidget);

      // Advance clock past expiration and pump periodic timer to trigger cancellation
      currentTime = currentTime.add(const Duration(seconds: 21));
      await tester.pump(const Duration(seconds: 1));
      controller.onFieldChanged();
      await tester.pumpAndSettle();

      // Button should be re-enabled
      final reEnabledButton = tester.widget<ElevatedButton>(buttonFinder);
      expect(reEnabledButton.onPressed, isNotNull);
      expect(find.text('Sign In'), findsOneWidget);

      controller.dispose();
      isDisposed = true;
    });
  });
}

class _SlowFakeAuthRepository extends FakeAuthRepository {
  int callCount = 0;

  @override
  Future<Result<UserProfile>> signIn({
    required String email,
    required String password,
  }) async {
    callCount++;
    await Future.delayed(const Duration(milliseconds: 50));
    return const Result.failure(AuthFailure(message: 'Invalid credentials'));
  }
}
