import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../../app/app_router.dart';
import '../../diet/controllers/diet_controller.dart';
import '../../home/controllers/home_controller.dart';
import '../../premium/controllers/subscription_controller.dart';
import '../../profile/controllers/profile_controller.dart';
import '../../records/controllers/records_controller.dart';
import '../../routine/controllers/routine_controller.dart';
import '../../visits/controllers/visits_controller.dart';
import '../../../core/errors/failures.dart';
import '../../../core/models/user_profile.dart';
import '../../../core/repositories/auth_repository.dart';
import '../../../core/services/storage/secure_temporary_file_coordinator.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/result.dart';
import '../../../core/utils/validators.dart';

/// Controller managing authentication state, input validation, and user session lifecycle.
class AuthController extends ChangeNotifier {
  final AuthRepository _authRepository;
  StreamSubscription<UserProfile?>? _authSubscription;

  UserProfile? _currentUser;
  bool _isLoading = false;
  String? _errorMessage;
  bool _acknowledgedTerms = false;
  int _signupStep = 0;

  // Text Controllers for Authentication Fields
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController =
      TextEditingController();
  final TextEditingController nameController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController dobController = TextEditingController();
  String selectedGender = 'Male';

  // Navigation PageControllers
  final PageController pageController = PageController();
  final PageController headerPageController = PageController();

  // Visibility States
  bool _isPasswordVisible = false;
  bool _isConfirmPasswordVisible = false;
  bool _showPasswordError = false;

  // Session-level in-memory timestamp for password reset cooldown across widget rebuilds/screens
  static DateTime? _sessionPasswordResetCooldownUntil;

  /// Default cooldown duration applied upon successful password reset submission (60 seconds).
  static const Duration defaultCooldownDuration = Duration(seconds: 60);

  /// Maximum allowed cooldown to prevent unbounded lockout from corrupted upstream headers.
  static const Duration maxCooldownDuration = Duration(hours: 24);

  // Progressive sign-in backoff constants and in-memory structures
  /// Maximum number of account entries kept in memory to prevent memory exhaustion.
  static const int maxAccountLockoutEntries = 20;

  /// Maximum local cooldown duration for progressive backoff (5 minutes).
  static const Duration maxLocalLockoutDuration = Duration(minutes: 5);

  /// Maximum allowed upstream HTTP 429 server lockout duration (24 hours).
  static const Duration maxServerLockoutDuration = Duration(hours: 24);

  /// Rolling time window for global device burst detection (60 seconds).
  static const Duration globalBurstWindow = Duration(seconds: 60);

  /// Threshold of total failures across all accounts to trigger device-wide throttle.
  static const int globalBurstThreshold = 15;

  /// Cooldown duration applied when global device burst threshold is exceeded (30 seconds).
  static const Duration globalBurstCooldownDuration = Duration(seconds: 30);

  /// In-memory map of SHA-256 hashed emails to account lockout states.
  static final Map<String, _AccountLockoutState> _sessionAccountLockouts = {};

  /// In-memory list of timestamps for failed authentication attempts on this device.
  static final List<DateTime> _globalDeviceFailureTimestamps = [];

  /// Active global device throttle expiry timestamp.
  static DateTime? _globalDeviceCooldownUntil;

  final DateTime Function() _nowProvider;
  final Duration defaultPasswordResetCooldown;

  DateTime? _passwordResetCooldownUntil;
  Timer? _cooldownTimer;
  Timer? _signInCooldownTimer;

  AuthController({
    required AuthRepository authRepository,
    DateTime Function()? nowProvider,
    Duration? defaultPasswordResetCooldown,
  })  : _authRepository = authRepository,
        _nowProvider = nowProvider ?? DateTime.now,
        defaultPasswordResetCooldown =
            defaultPasswordResetCooldown ?? defaultCooldownDuration {
    _currentUser = _authRepository.currentUser;
    if (_currentUser != null &&
        _currentUser!.id.isNotEmpty &&
        _currentUser!.id != 'Not provided') {
      SubscriptionController.instance.onUserAuthenticated(_currentUser!.id);
    } else {
      SubscriptionController.instance.onUserLoggedOut();
    }
    _authSubscription = _authRepository.authStateChanges.listen((user) {
      _currentUser = user;
      if (user != null &&
          user.id.isNotEmpty &&
          user.id != 'Not provided') {
        SubscriptionController.instance.onUserAuthenticated(user.id);
      } else {
        SubscriptionController.instance.onUserLoggedOut();
      }
      notifyListeners();
    });

    // Restore any active session cooldown from current app session
    if (_sessionPasswordResetCooldownUntil != null) {
      final now = _nowProvider();
      if (_sessionPasswordResetCooldownUntil!.isAfter(now)) {
        _passwordResetCooldownUntil = _sessionPasswordResetCooldownUntil;
        _startTimerIfNeeded();
      } else {
        _sessionPasswordResetCooldownUntil = null;
      }
    }

    // Restore any active sign-in cooldown or global burst
    if (_globalDeviceCooldownUntil != null || _sessionAccountLockouts.isNotEmpty) {
      final now = _nowProvider();
      if (_globalDeviceCooldownUntil != null &&
          !_globalDeviceCooldownUntil!.isAfter(now)) {
        _globalDeviceCooldownUntil = null;
      }
      _startSignInTimerIfNeeded();
    }
  }

  // Getters
  UserProfile? get currentUser => _currentUser;
  bool get isAuthenticated => _currentUser != null;
  AuthSessionStatus get sessionStatus => _authRepository.sessionStatus;
  bool get isServerVerified => _authRepository.isServerVerified;
  bool get isOfflineSession =>
      _authRepository.sessionStatus == AuthSessionStatus.offlineUnverified;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get acknowledgedTerms => _acknowledgedTerms;
  int get signupStep => _signupStep;
  bool get isPasswordVisible => _isPasswordVisible;
  bool get isConfirmPasswordVisible => _isConfirmPasswordVisible;
  bool get showPasswordError => _showPasswordError;

  /// Returns whether a password reset cooldown is currently active.
  bool get isPasswordResetCooldownActive {
    if (_passwordResetCooldownUntil == null) return false;
    final now = _nowProvider();
    if (!now.isBefore(_passwordResetCooldownUntil!)) {
      _cooldownTimer?.cancel();
      _cooldownTimer = null;
      _passwordResetCooldownUntil = null;
      _sessionPasswordResetCooldownUntil = null;
      return false;
    }
    return true;
  }

  /// Remaining duration of the password reset cooldown. Returns [Duration.zero] if no cooldown is active.
  Duration get passwordResetCooldownRemaining {
    if (!isPasswordResetCooldownActive) return Duration.zero;
    final remaining = _passwordResetCooldownUntil!.difference(_nowProvider());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// Exact timestamp until which the password reset cooldown remains active.
  DateTime? get passwordResetCooldownUntil => _passwordResetCooldownUntil;

  /// Returns whether device-wide global burst throttle is active.
  bool get isGlobalBurstActive {
    if (_globalDeviceCooldownUntil == null) return false;
    final now = _nowProvider();
    if (!now.isBefore(_globalDeviceCooldownUntil!)) {
      _globalDeviceCooldownUntil = null;
      return false;
    }
    return true;
  }

  /// Remaining duration of the global device burst throttle.
  Duration get globalBurstRemaining {
    if (!isGlobalBurstActive) return Duration.zero;
    final remaining = _globalDeviceCooldownUntil!.difference(_nowProvider());
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// Exact timestamp until which global burst throttle remains active.
  DateTime? get globalBurstCooldownUntil => _globalDeviceCooldownUntil;

  /// Count of failure timestamps currently in the rolling global burst window.
  int get globalDeviceFailureCount {
    final cutoff = _nowProvider().subtract(globalBurstWindow);
    return _globalDeviceFailureTimestamps.where((ts) => !ts.isBefore(cutoff)).length;
  }

  /// Returns whether an account-specific cooldown is active for [email].
  bool isAccountCooldownActiveFor(String email) {
    final trimmed = email.trim();
    if (trimmed.isEmpty) return false;
    final hash = hashEmail(trimmed);
    final entry = _sessionAccountLockouts[hash];
    if (entry?.cooldownUntil == null) return false;
    final now = _nowProvider();
    if (!now.isBefore(entry!.cooldownUntil!)) {
      entry.cooldownUntil = null;
      return false;
    }
    return true;
  }

  /// Remaining duration of the account-specific cooldown for [email].
  Duration accountCooldownRemainingFor(String email) {
    final trimmed = email.trim();
    if (trimmed.isEmpty) return Duration.zero;
    final hash = hashEmail(trimmed);
    final entry = _sessionAccountLockouts[hash];
    if (entry?.cooldownUntil == null) return Duration.zero;
    final now = _nowProvider();
    if (!now.isBefore(entry!.cooldownUntil!)) {
      entry.cooldownUntil = null;
      return Duration.zero;
    }
    final remaining = entry.cooldownUntil!.difference(now);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// Timestamp until which account-specific cooldown remains active for [email].
  DateTime? accountCooldownUntilFor(String email) {
    final trimmed = email.trim();
    if (trimmed.isEmpty) return null;
    final hash = hashEmail(trimmed);
    final entry = _sessionAccountLockouts[hash];
    if (entry?.cooldownUntil == null) return null;
    final now = _nowProvider();
    if (!now.isBefore(entry!.cooldownUntil!)) {
      entry.cooldownUntil = null;
      return null;
    }
    return entry.cooldownUntil;
  }

  /// Returns whether a sign-in cooldown is currently active for [email].
  /// Evaluates both account-specific progressive backoff and device-wide burst throttle.
  bool isSignInCooldownActiveFor(String email) {
    return isGlobalBurstActive || isAccountCooldownActiveFor(email);
  }

  /// Remaining duration of the sign-in cooldown for [email].
  /// Returns the maximum of the account-specific cooldown and global burst throttle.
  Duration signInCooldownRemainingFor(String email) {
    final accountRemaining = accountCooldownRemainingFor(email);
    final globalRemaining = globalBurstRemaining;
    return accountRemaining > globalRemaining ? accountRemaining : globalRemaining;
  }

  /// Exact timestamp until which the sign-in cooldown remains active for [email].
  DateTime? signInCooldownUntilFor(String email) {
    final accountUntil = accountCooldownUntilFor(email);
    final globalUntil = isGlobalBurstActive ? _globalDeviceCooldownUntil : null;
    if (accountUntil == null) return globalUntil;
    if (globalUntil == null) return accountUntil;
    return accountUntil.isAfter(globalUntil) ? accountUntil : globalUntil;
  }

  /// Whether a sign-in cooldown is currently active for the email in [emailController].
  bool get isSignInCooldownActive => isSignInCooldownActiveFor(emailController.text);

  /// Remaining duration of sign-in cooldown for [emailController.text].
  Duration get signInCooldownRemaining => signInCooldownRemainingFor(emailController.text);

  /// Timestamp until which sign-in cooldown remains active for [emailController.text].
  DateTime? get signInCooldownUntil => signInCooldownUntilFor(emailController.text);

  /// Returns the consecutive invalid credential failure count for [email].
  int getAccountFailureCount(String email) {
    final trimmed = email.trim();
    if (trimmed.isEmpty) return 0;
    final hash = hashEmail(trimmed);
    return _sessionAccountLockouts[hash]?.consecutiveFailures ?? 0;
  }

  /// Invoked when form fields change in the UI to refresh reactive cooldown and validation states.
  void onFieldChanged() {
    notifyListeners();
  }

  void setAcknowledgedTerms(bool value) {
    _acknowledgedTerms = value;
    if (_errorMessage != null &&
        _errorMessage!.contains('terms and conditions')) {
      _errorMessage = null;
    }
    notifyListeners();
  }

  void setSelectedGender(String gender) {
    selectedGender = gender;
    notifyListeners();
  }

  void togglePasswordVisibility() {
    _isPasswordVisible = !_isPasswordVisible;
    notifyListeners();
  }

  void toggleConfirmPasswordVisibility() {
    _isConfirmPasswordVisible = !_isConfirmPasswordVisible;
    notifyListeners();
  }

  void clearErrorMessage() {
    _errorMessage = null;
    notifyListeners();
  }

  void clearForm() {
    emailController.clear();
    passwordController.clear();
    confirmPasswordController.clear();
    nameController.clear();
    phoneController.clear();
    dobController.clear();
    _acknowledgedTerms = false;
    _errorMessage = null;
    _showPasswordError = false;
    _signupStep = 0;
    notifyListeners();
  }

  void validatePasswords() {
    if (confirmPasswordController.text.isNotEmpty &&
        passwordController.text != confirmPasswordController.text) {
      _showPasswordError = true;
    } else {
      _showPasswordError = false;
    }
    notifyListeners();
  }

  /// Validates Step 1 of Sign Up (Email, Password, Confirm Password).
  bool validateStepOne() {
    _errorMessage = null;

    final emailError = AppValidators.email(emailController.text);
    if (emailError != null) {
      _errorMessage = emailError;
      notifyListeners();
      return false;
    }

    if (passwordController.text.isEmpty) {
      _errorMessage = 'Password is required.';
      notifyListeners();
      return false;
    }

    if (passwordController.text.length < 8) {
      _errorMessage = 'Password must be at least 8 characters.';
      notifyListeners();
      return false;
    }

    if (passwordController.text != confirmPasswordController.text) {
      _showPasswordError = true;
      _errorMessage = 'Passwords do not match.';
      notifyListeners();
      return false;
    }

    _showPasswordError = false;
    notifyListeners();
    return true;
  }

  void nextStep() {
    if (!validateStepOne()) {
      return;
    }

    _signupStep = 1;
    pageController.nextPage(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeInOut,
    );
    headerPageController.nextPage(
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOut,
    );
    notifyListeners();
  }

  void previousStep() {
    _signupStep = 0;
    const duration = Duration(milliseconds: 500);
    const curve = Curves.easeInOut;
    pageController.previousPage(duration: duration, curve: curve);
    headerPageController.previousPage(duration: duration, curve: curve);
    notifyListeners();
  }

  /// Genuine sign in with email and password, protected by progressive backoff and global device burst guard.
  Future<bool> signIn([BuildContext? context]) async {
    // 1. Internal re-entrancy guard preventing concurrent requests
    if (_isLoading) return false;

    _errorMessage = null;

    final emailError = AppValidators.email(emailController.text);
    if (emailError != null) {
      _errorMessage = emailError;
      notifyListeners();
      return false;
    }

    if (passwordController.text.isEmpty) {
      _errorMessage = 'Password is required.';
      notifyListeners();
      return false;
    }

    final email = emailController.text.trim();
    final emailHash = hashEmail(email);

    // 2. Pre-flight check: Global device burst throttle
    if (isGlobalBurstActive) {
      final remaining = globalBurstRemaining;
      final seconds = remaining.inSeconds;
      final failure = RateLimitFailure(
        message:
            'Too many sign-in attempts on this device. Please wait $seconds ${seconds == 1 ? "second" : "seconds"} before trying again.',
        code: 'P0004',
        retryAfter: remaining,
        resetAt: _globalDeviceCooldownUntil,
      );
      _errorMessage = failure.message;
      notifyListeners();
      return false;
    }

    // 3. Pre-flight check: Account-scoped progressive cooldown
    if (isAccountCooldownActiveFor(email)) {
      final remaining = accountCooldownRemainingFor(email);
      final seconds = remaining.inSeconds;
      final failure = RateLimitFailure(
        message:
            'Too many failed sign-in attempts. Please wait $seconds ${seconds == 1 ? "second" : "seconds"} before trying again.',
        code: 'P0004',
        retryAfter: remaining,
        resetAt: signInCooldownUntilFor(email),
      );
      _errorMessage = failure.message;
      notifyListeners();
      return false;
    }

    _isLoading = true;
    notifyListeners();

    AppLogger.info('Attempting genuine sign in');

    final result = await _authRepository.signIn(
      email: email,
      password: passwordController.text,
    );

    _isLoading = false;

    return result.when(
      success: (user) {
        _currentUser = user;
        SubscriptionController.instance.onUserAuthenticated(user.id);
        // Successful authentication immediately resets the account failure counter
        _resetAccountLockout(emailHash);
        clearForm();
        if (context != null && context.mounted) {
          Navigator.of(
            context,
            rootNavigator: true,
          ).pushNamedAndRemoveUntil(AppRouter.home, (route) => false);
        }
        return true;
      },
      failure: (failure) {
        final now = _nowProvider();

        if (failure is RateLimitFailure) {
          // Upstream HTTP 429 - respect retry metadata without incrementing invalid credential count
          final upstreamDuration = _resolveSignInRateLimitDuration(failure);
          _recordAccountFailure(
            emailHash,
            now,
            overrideCooldown: upstreamDuration,
          );
          _startSignInTimerIfNeeded();
          _errorMessage = failure.message;
        } else if (_isInvalidCredentialsFailure(failure)) {
          // Confirmed invalid credential failure - increment counter and evaluate backoff
          _recordAccountFailure(emailHash, now);
          _recordGlobalFailure(now);
          _startSignInTimerIfNeeded();

          if (isSignInCooldownActiveFor(email)) {
            final remaining = signInCooldownRemainingFor(email);
            final seconds = remaining.inSeconds;
            _errorMessage =
                'Too many failed sign-in attempts. Please wait $seconds ${seconds == 1 ? "second" : "seconds"} before trying again.';
          } else {
            _errorMessage = failure.message;
          }
        } else {
          // NetworkFailure, ServerFailure, etc. - do not penalize user
          _errorMessage = failure.message;
        }

        notifyListeners();
        return false;
      },
    );
  }

  /// Genuine account registration with terms acknowledgement and validation.
  Future<bool> completeSignUp([BuildContext? context]) async {
    _errorMessage = null;

    // Validate step 1 again
    if (!validateStepOne()) {
      return false;
    }

    // Validate step 2 fields
    final nameError = AppValidators.requiredField(
      nameController.text,
      'Full name',
    );
    if (nameError != null) {
      _errorMessage = nameError;
      notifyListeners();
      return false;
    }

    if (dobController.text.trim().isNotEmpty) {
      final dobError = AppValidators.dateOfBirth(dobController.text.trim());
      if (dobError != null) {
        _errorMessage = dobError;
        notifyListeners();
        return false;
      }
    }

    if (phoneController.text.trim().isNotEmpty) {
      final phoneError = AppValidators.phone(phoneController.text.trim());
      if (phoneError != null) {
        _errorMessage = phoneError;
        notifyListeners();
        return false;
      }
    }

    if (!_acknowledgedTerms) {
      _errorMessage = 'Please read and acknowledge the terms and conditions.';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    notifyListeners();

    AppLogger.info('Attempting genuine sign up');

    final result = await _authRepository.signUp(
      email: emailController.text.trim(),
      password: passwordController.text,
      name: nameController.text.trim(),
      acknowledgedTerms: _acknowledgedTerms,
      phone: phoneController.text.trim().isEmpty
          ? null
          : phoneController.text.trim(),
      dateOfBirth: dobController.text.trim().isEmpty
          ? null
          : dobController.text.trim(),
      gender: selectedGender,
    );

    _isLoading = false;

    return result.when(
      success: (user) {
        _currentUser = user;
        SubscriptionController.instance.onUserAuthenticated(user.id);
        clearForm();
        if (context != null && context.mounted) {
          Navigator.of(
            context,
            rootNavigator: true,
          ).pushNamedAndRemoveUntil(AppRouter.home, (route) => false);
        }
        return true;
      },
      failure: (failure) {
        _errorMessage = failure.message;
        notifyListeners();
        return false;
      },
    );
  }

  /// Restores active session on app startup.
  Future<bool> restoreSession() async {
    _isLoading = true;
    notifyListeners();

    final result = await _authRepository.restoreSession();

    _isLoading = false;

    return result.when(
      success: (user) {
        _currentUser = user;
        if (user != null &&
            user.id.isNotEmpty &&
            user.id != 'Not provided') {
          SubscriptionController.instance.onUserAuthenticated(user.id);
        } else {
          SubscriptionController.instance.onUserLoggedOut();
        }
        notifyListeners();
        return user != null;
      },
      failure: (failure) {
        _currentUser = null;
        SubscriptionController.instance.onUserLoggedOut();
        _errorMessage = failure.message;
        notifyListeners();
        return false;
      },
    );
  }

  /// Sends a genuine password reset email via auth provider with client-side cooldown enforcement.
  Future<Result<void>> sendPasswordReset(String email) async {
    final emailError = AppValidators.email(email);
    if (emailError != null) {
      return Result.failure(ValidationFailure(message: emailError));
    }

    // Enforce active cooldown before issuing network call
    if (isPasswordResetCooldownActive) {
      final remaining = passwordResetCooldownRemaining;
      final seconds = remaining.inSeconds;
      final failure = RateLimitFailure(
        message:
            'Please wait $seconds ${seconds == 1 ? "second" : "seconds"} before requesting another password reset.',
        code: 'P0004',
        retryAfter: remaining,
        resetAt: _passwordResetCooldownUntil,
      );
      _errorMessage = failure.message;
      notifyListeners();
      return Result.failure(failure);
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final result = await _authRepository.resetPassword(email.trim());

    _isLoading = false;

    if (result.isSuccess) {
      _errorMessage = null;
      _startPasswordResetCooldown(defaultPasswordResetCooldown);
    } else {
      final failure = result.failureOrNull;
      if (failure is RateLimitFailure) {
        final cooldownDuration = _resolveRateLimitDuration(failure);
        _startPasswordResetCooldown(cooldownDuration);
        _errorMessage = failure.message;
      } else {
        _errorMessage = failure?.message;
      }
    }

    notifyListeners();
    return result;
  }

  void _startPasswordResetCooldown(Duration duration) {
    if (duration <= Duration.zero) return;
    final effectiveDuration = duration > maxCooldownDuration
        ? maxCooldownDuration
        : duration;
    final now = _nowProvider();
    _passwordResetCooldownUntil = now.add(effectiveDuration);
    _sessionPasswordResetCooldownUntil = _passwordResetCooldownUntil;
    _startTimerIfNeeded();
  }

  void _startTimerIfNeeded() {
    _cooldownTimer?.cancel();
    if (!isPasswordResetCooldownActive) return;

    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!isPasswordResetCooldownActive) {
        timer.cancel();
        _cooldownTimer = null;
        _passwordResetCooldownUntil = null;
        _sessionPasswordResetCooldownUntil = null;
        notifyListeners();
      } else {
        notifyListeners();
      }
    });
  }

  Duration _resolveRateLimitDuration(RateLimitFailure failure) {
    if (failure.retryAfter != null && failure.retryAfter! > Duration.zero) {
      return failure.retryAfter!;
    }
    if (failure.resetAt != null) {
      final now = _nowProvider();
      final diff = failure.resetAt!.difference(now);
      if (diff > Duration.zero) {
        return diff;
      }
    }
    return defaultPasswordResetCooldown;
  }

  /// Resets session-level cooldown state for testing.
  @visibleForTesting
  static void resetSessionCooldownForTesting() {
    _sessionPasswordResetCooldownUntil = null;
  }

  void _startSignInTimerIfNeeded() {
    _signInCooldownTimer?.cancel();
    if (!isSignInCooldownActive && !isGlobalBurstActive) return;

    _signInCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!isSignInCooldownActive && !isGlobalBurstActive) {
        timer.cancel();
        _signInCooldownTimer = null;
        notifyListeners();
      } else {
        notifyListeners();
      }
    });
  }

  /// Returns a normalized, lowercase, trimmed email address.
  static String normalizeEmail(String email) => email.trim().toLowerCase();

  /// Returns a SHA-256 hash of the normalized email address.
  /// Never stores plaintext email addresses in lockout structures.
  static String hashEmail(String email) {
    final normalized = normalizeEmail(email);
    return sha256.convert(utf8.encode(normalized)).toString();
  }

  /// Calculates progressive cooldown duration based on consecutive invalid credential failures.
  /// 1-4 failures: 0s
  /// 5 failures: 30s
  /// 6 failures: 60s
  /// 7 failures: 120s
  /// 8+ failures: 300s (5 minutes local cap)
  static Duration calculateLocalCooldown(int consecutiveFailures) {
    if (consecutiveFailures < 5) return Duration.zero;
    switch (consecutiveFailures) {
      case 5:
        return const Duration(seconds: 30);
      case 6:
        return const Duration(seconds: 60);
      case 7:
        return const Duration(seconds: 120);
      default:
        return maxLocalLockoutDuration;
    }
  }

  static void _recordAccountFailure(
    String emailHash,
    DateTime now, {
    Duration? overrideCooldown,
  }) {
    var entry = _sessionAccountLockouts[emailHash];
    if (entry == null) {
      if (_sessionAccountLockouts.length >= maxAccountLockoutEntries) {
        String? oldestKey;
        DateTime? oldestTime;
        for (final item in _sessionAccountLockouts.entries) {
          if (oldestTime == null || item.value.lastAttemptAt.isBefore(oldestTime)) {
            oldestTime = item.value.lastAttemptAt;
            oldestKey = item.key;
          }
        }
        if (oldestKey != null) {
          _sessionAccountLockouts.remove(oldestKey);
        }
      }
      entry = _AccountLockoutState(lastAttemptAt: now);
      _sessionAccountLockouts[emailHash] = entry;
    }

    entry.lastAttemptAt = now;
    if (overrideCooldown == null) {
      entry.consecutiveFailures++;
      final cooldown = calculateLocalCooldown(entry.consecutiveFailures);
      if (cooldown > Duration.zero) {
        final targetUntil = now.add(cooldown);
        if (entry.cooldownUntil == null || targetUntil.isAfter(entry.cooldownUntil!)) {
          entry.cooldownUntil = targetUntil;
        }
      }
    } else {
      if (overrideCooldown > Duration.zero) {
        final targetUntil = now.add(overrideCooldown);
        if (entry.cooldownUntil == null || targetUntil.isAfter(entry.cooldownUntil!)) {
          entry.cooldownUntil = targetUntil;
        }
      }
    }
  }

  static void _recordGlobalFailure(DateTime now) {
    final cutoff = now.subtract(globalBurstWindow);
    _globalDeviceFailureTimestamps.removeWhere((ts) => ts.isBefore(cutoff));
    _globalDeviceFailureTimestamps.add(now);

    if (_globalDeviceFailureTimestamps.length > 50) {
      _globalDeviceFailureTimestamps.removeRange(
        0,
        _globalDeviceFailureTimestamps.length - 50,
      );
    }

    if (_globalDeviceFailureTimestamps.length > globalBurstThreshold) {
      final targetUntil = now.add(globalBurstCooldownDuration);
      if (_globalDeviceCooldownUntil == null ||
          targetUntil.isAfter(_globalDeviceCooldownUntil!)) {
        _globalDeviceCooldownUntil = targetUntil;
      }
    }
  }

  static void _resetAccountLockout(String emailHash) {
    _sessionAccountLockouts.remove(emailHash);
  }

  static bool _isInvalidCredentialsFailure(Failure failure) {
    if (failure is! AuthFailure) return false;
    final msg = failure.message.toLowerCase();
    final code = (failure.code ?? '').toLowerCase();

    // Explicit non-credential authentication failures
    if (msg.contains('not confirmed') ||
        msg.contains('unconfirmed') ||
        msg.contains('disabled') ||
        msg.contains('banned') ||
        msg.contains('already exists') ||
        code == 'user_banned' ||
        code == 'email_not_confirmed' ||
        code == 'user_not_found_or_disabled') {
      return false;
    }

    // Credential failure indicators
    if (code == 'invalid_grant' ||
        code == 'invalid_credentials' ||
        code == 'auth_error' ||
        msg.contains('invalid') ||
        msg.contains('credential') ||
        msg.contains('password') ||
        msg.contains('incorrect')) {
      return true;
    }

    return true;
  }

  Duration _resolveSignInRateLimitDuration(RateLimitFailure failure) {
    Duration duration = const Duration(seconds: 60);
    if (failure.retryAfter != null && failure.retryAfter! > Duration.zero) {
      duration = failure.retryAfter!;
    } else if (failure.resetAt != null) {
      final now = _nowProvider();
      final diff = failure.resetAt!.difference(now);
      if (diff > Duration.zero) {
        duration = diff;
      }
    }
    if (duration > maxServerLockoutDuration) {
      duration = maxServerLockoutDuration;
    }
    return duration;
  }

  /// Resets sign-in lockouts and global burst state for testing.
  @visibleForTesting
  static void resetSignInLockoutsForTesting() {
    _sessionAccountLockouts.clear();
    _globalDeviceFailureTimestamps.clear();
    _globalDeviceCooldownUntil = null;
  }

  /// Records a global failure timestamp directly for testing.
  @visibleForTesting
  static void recordGlobalFailureForTesting(DateTime timestamp) {
    _recordGlobalFailure(timestamp);
  }

  /// Resets global burst throttle state for testing.
  @visibleForTesting
  static void resetGlobalBurstForTesting() {
    _globalDeviceFailureTimestamps.clear();
    _globalDeviceCooldownUntil = null;
  }

  /// Changes password requiring re-authentication with current password.
  Future<Result<void>> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (currentPassword.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Current password is required.'),
      );
    }

    if (newPassword.length < 8) {
      return const Result.failure(
        ValidationFailure(
          message: 'New password must be at least 8 characters.',
        ),
      );
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final result = await _authRepository.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );

    _isLoading = false;
    if (result.isFailure) {
      _errorMessage = result.failureOrNull?.message;
    }
    notifyListeners();
    return result;
  }

  /// Updates email requiring password verification.
  Future<Result<void>> changeEmail({
    required String newEmail,
    required String password,
  }) async {
    final emailError = AppValidators.email(newEmail);
    if (emailError != null) {
      return Result.failure(ValidationFailure(message: emailError));
    }

    if (password.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Password is required to verify identity.'),
      );
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final result = await _authRepository.changeEmail(
      newEmail: newEmail.trim(),
      password: password,
    );

    _isLoading = false;
    if (result.isFailure) {
      _errorMessage = result.failureOrNull?.message;
    }
    notifyListeners();
    return result;
  }

  /// Permanently deletes account via server-backed RPC flow after password confirmation.
  Future<Result<void>> deleteAccount({
    required String passwordConfirm,
    BuildContext? context,
  }) async {
    if (passwordConfirm.isEmpty) {
      return const Result.failure(
        ValidationFailure(message: 'Password confirmation is required.'),
      );
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final result = await _authRepository.deleteAccount(
      passwordConfirm: passwordConfirm,
    );

    _isLoading = false;

    if (result.isSuccess) {
      clearForm();
      _currentUser = null;
      try {
        final cleanupResult =
            await SecureTemporaryFileCoordinator.instance.cleanOnLogout();
        if (cleanupResult.hasErrors) {
          AppLogger.warning(
            '[AuthController] Temporary cache cleanup reported errors on deleteAccount: '
            'deleted=${cleanupResult.totalDeleted} (ocr=${cleanupResult.ocrFilesDeleted}, '
            'pdf=${cleanupResult.pdfFilesDeleted}, scanner=${cleanupResult.scannerFilesDeleted}), '
            'errors=${cleanupResult.errorsCount}',
          );
        }
      } catch (e, stack) {
        AppLogger.warning(
          '[AuthController] Unexpected exception during temporary cache cleanup on deleteAccount',
          e,
          stack,
        );
      }
      await ProfileController.instance.logout();
      RecordsController.instance.clear();
      VisitsController.instance.clear();
      RoutineController().clear();
      DietController().clear();
      SubscriptionController.instance.onUserLoggedOut();
      if (context != null && context.mounted) {
        HomeController().setTab(0);
        Navigator.of(
          context,
          rootNavigator: true,
        ).pushNamedAndRemoveUntil(AppRouter.login, (route) => false);
      }
    } else {
      _errorMessage = result.failureOrNull?.message;
    }

    notifyListeners();
    return result;
  }

  /// Logs out the user, clearing all local state and session tokens.
  Future<void> logout([BuildContext? context]) async {
    _isLoading = true;
    notifyListeners();

    await _authRepository.signOut();

    _currentUser = null;
    clearForm();
    try {
      final cleanupResult =
          await SecureTemporaryFileCoordinator.instance.cleanOnLogout();
      if (cleanupResult.hasErrors) {
        AppLogger.warning(
          '[AuthController] Temporary cache cleanup reported errors on logout: '
          'deleted=${cleanupResult.totalDeleted} (ocr=${cleanupResult.ocrFilesDeleted}, '
          'pdf=${cleanupResult.pdfFilesDeleted}, scanner=${cleanupResult.scannerFilesDeleted}), '
          'errors=${cleanupResult.errorsCount}',
        );
      }
    } catch (e, stack) {
      AppLogger.warning(
        '[AuthController] Unexpected exception during temporary cache cleanup on logout',
        e,
        stack,
      );
    }
    await ProfileController.instance.logout();
    RecordsController.instance.clear();
    VisitsController.instance.clear();
    RoutineController().clear();
    DietController().clear();
    SubscriptionController.instance.onUserLoggedOut();

    _isLoading = false;
    notifyListeners();

    if (context != null && context.mounted) {
      HomeController().setTab(0);
      Navigator.of(
        context,
        rootNavigator: true,
      ).pushNamedAndRemoveUntil(AppRouter.login, (route) => false);
    }
  }

  @override
  void dispose() {
    _signInCooldownTimer?.cancel();
    _signInCooldownTimer = null;
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _authSubscription?.cancel();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    nameController.dispose();
    phoneController.dispose();
    dobController.dispose();
    pageController.dispose();
    headerPageController.dispose();
    super.dispose();
  }
}

/// In-memory tracking state for account-scoped progressive sign-in backoff.
class _AccountLockoutState {
  int consecutiveFailures = 0;
  DateTime? cooldownUntil;
  DateTime lastAttemptAt;

  _AccountLockoutState({
    required this.lastAttemptAt,
  });
}
