import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/config/app_config.dart';
import '../core/repositories/auth_repository.dart';
import '../core/repositories/fake/fake_auth_repository.dart';
import '../core/repositories/fake/fake_profile_repository.dart';
import '../core/repositories/fake/fake_records_repository.dart';
import '../core/repositories/fake/fake_visits_repository.dart';
import '../core/repositories/profile_repository.dart';
import '../core/repositories/records_repository.dart';
import '../core/repositories/supabase/supabase_auth_repository.dart';
import '../core/repositories/supabase/supabase_profile_repository.dart';
import '../core/repositories/visits_repository.dart';
import '../core/services/storage/secure_auth_storage.dart';
import '../core/services/storage/secure_profile_storage.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/app_logger.dart';
import '../core/widgets/configuration_error_screen.dart';
import '../features/auth/controllers/auth_controller.dart';
import '../features/profile/controllers/profile_controller.dart';
import '../features/records/controllers/records_controller.dart';
import '../features/visits/controllers/visits_controller.dart';
import 'app_router.dart';

/// Root dependency injection binding widget.
///
/// Registers [AuthRepository] and [AuthController] as ancestors of MaterialApp.
/// Enforces fail-closed configuration verification in release builds.
class AppBinding extends StatefulWidget {
  final Widget child;
  final AuthRepository? authRepository;
  final ProfileRepository? profileRepository;

  const AppBinding({
    super.key,
    required this.child,
    this.authRepository,
    this.profileRepository,
  });

  @override
  State<AppBinding> createState() => _AppBindingState();
}

class _AppBindingState extends State<AppBinding> {
  void _retry() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isRelease = AppConfig.isReleaseMode;

    if (isRelease) {
      // 1. Validate Supabase configuration before normal application initialization
      final validation = AppConfig.validateConfiguration();
      if (!validation.isValid) {
        AppLogger.error(
          'Production configuration validation failed: ${validation.diagnosticReason ?? validation.status.name}',
        );
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ConfigurationErrorScreen(
            isRelease: true,
            onRetry: _retry,
          ),
        );
      }

      // 4. Reject injected fake repositories
      if (widget.authRepository is FakeAuthRepository ||
          widget.profileRepository is FakeProfileRepository) {
        AppLogger.error(
          'Security violation: Attempted to inject mock repository into release build.',
        );
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          home: ConfigurationErrorScreen(
            isRelease: true,
            onRetry: _retry,
          ),
        );
      }

      // 5. Register real Supabase repositories
      final secureStorage = SecureAuthStorage();
      final secureProfileStorage = SecureProfileStorage();
      final effectiveAuthRepo =
          widget.authRepository ??
          SupabaseAuthRepository(
            secureStorage: secureStorage,
            secureProfileStorage: secureProfileStorage,
          );
      AppRouter.authRepository = effectiveAuthRepo;

      final effectiveProfileRepo =
          widget.profileRepository ??
          SupabaseProfileRepository(
            authRepository: effectiveAuthRepo,
            secureStorage: secureStorage,
          );
      final effectiveProfileController = ProfileController(
        repository: effectiveProfileRepo,
        secureStorage: secureProfileStorage,
      );

      return MultiProvider(
        providers: [
          Provider<AuthRepository>.value(value: effectiveAuthRepo),
          ChangeNotifierProvider<AuthController>(
            create: (_) => AuthController(authRepository: effectiveAuthRepo),
          ),
          Provider<ProfileRepository>.value(value: effectiveProfileRepo),
          ChangeNotifierProvider<ProfileController>.value(
            value: effectiveProfileController,
          ),
        ],
        child: widget.child,
      );
    }

    // --- DEBUG / TEST MODE ---

    // 1. Explicitly injected repositories preserved for tests
    if (widget.authRepository != null) {
      final effectiveAuthRepo = widget.authRepository!;
      AppRouter.authRepository = effectiveAuthRepo;

      final secureStorage = SecureAuthStorage();
      final secureProfileStorage = SecureProfileStorage();
      final effectiveProfileRepo =
          widget.profileRepository ??
          (AppConfig.isBackendConfigured
              ? SupabaseProfileRepository(
                  authRepository: effectiveAuthRepo,
                  secureStorage: secureStorage,
                )
              : FakeProfileRepository());
      final effectiveProfileController = ProfileController(
        repository: effectiveProfileRepo,
        secureStorage: secureProfileStorage,
      );

      return MultiProvider(
        providers: [
          Provider<AuthRepository>.value(value: effectiveAuthRepo),
          ChangeNotifierProvider<AuthController>(
            create: (_) => AuthController(authRepository: effectiveAuthRepo),
          ),
          Provider<ProfileRepository>.value(value: effectiveProfileRepo),
          ChangeNotifierProvider<ProfileController>.value(
            value: effectiveProfileController,
          ),
        ],
        child: widget.child,
      );
    }

    // 2. Explicit Development Mock Mode (opt-in via ENABLE_DEV_MOCKS=true)
    // Takes precedence over configured Supabase credentials in non-release mode to prevent accidental real network calls
    if (AppConfig.isDevMocksEnabled) {
      final effectiveAuthRepo = FakeAuthRepository();
      AppRouter.authRepository = effectiveAuthRepo;

      final effectiveProfileRepo =
          widget.profileRepository ??
          FakeProfileRepository(
            authRepository: effectiveAuthRepo,
            initialProfile: FakeProfileRepository.defaultTestProfile,
            initialFamily: FakeProfileRepository.defaultTestFamily,
            initialRequests: FakeProfileRepository.defaultTestRequests,
          );
      final effectiveProfileController = ProfileController(
        repository: effectiveProfileRepo,
        initialProfile: FakeProfileRepository.defaultTestProfile,
        initialFamily: FakeProfileRepository.defaultTestFamily,
      );

      final effectiveRecordsRepo = FakeRecordsRepository(
        initialRecords: FakeRecordsRepository.defaultTestRecords,
      );
      RecordsController(repository: effectiveRecordsRepo);

      final effectiveVisitsRepo = FakeVisitsRepository(
        recordsRepository: effectiveRecordsRepo,
      );
      VisitsController(repository: effectiveVisitsRepo);

      return MultiProvider(
        providers: [
          Provider<AuthRepository>.value(value: effectiveAuthRepo),
          ChangeNotifierProvider<AuthController>(
            create: (_) => AuthController(authRepository: effectiveAuthRepo),
          ),
          Provider<ProfileRepository>.value(value: effectiveProfileRepo),
          ChangeNotifierProvider<ProfileController>.value(
            value: effectiveProfileController,
          ),
          Provider<RecordsRepository>.value(value: effectiveRecordsRepo),
          ChangeNotifierProvider<RecordsController>.value(
            value: RecordsController.instance,
          ),
          Provider<VisitsRepository>.value(value: effectiveVisitsRepo),
          ChangeNotifierProvider<VisitsController>.value(
            value: VisitsController.instance,
          ),
        ],
        child: widget.child,
      );
    }

    // 3. If valid Supabase configuration exists, use real Supabase repositories
    final validation = AppConfig.validateConfiguration();
    if (validation.isValid) {
      final secureStorage = SecureAuthStorage();
      final secureProfileStorage = SecureProfileStorage();
      final effectiveAuthRepo =
          SupabaseAuthRepository(
            secureStorage: secureStorage,
            secureProfileStorage: secureProfileStorage,
          );
      AppRouter.authRepository = effectiveAuthRepo;

      final effectiveProfileRepo =
          widget.profileRepository ??
          SupabaseProfileRepository(
            authRepository: effectiveAuthRepo,
            secureStorage: secureStorage,
          );
      final effectiveProfileController = ProfileController(
        repository: effectiveProfileRepo,
        secureStorage: secureProfileStorage,
      );

      return MultiProvider(
        providers: [
          Provider<AuthRepository>.value(value: effectiveAuthRepo),
          ChangeNotifierProvider<AuthController>(
            create: (_) => AuthController(authRepository: effectiveAuthRepo),
          ),
          Provider<ProfileRepository>.value(value: effectiveProfileRepo),
          ChangeNotifierProvider<ProfileController>.value(
            value: effectiveProfileController,
          ),
        ],
        child: widget.child,
      );
    }

    // 4. Otherwise, show ConfigurationErrorScreen
    AppLogger.error(
      'Debug configuration missing: Backend is unconfigured and ENABLE_DEV_MOCKS is not enabled.',
    );
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: ConfigurationErrorScreen(
        isRelease: false,
        onRetry: _retry,
      ),
    );
  }
}
