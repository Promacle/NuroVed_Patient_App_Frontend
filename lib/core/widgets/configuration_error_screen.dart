import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Displayed when the application configuration is missing, malformed,
/// or insecure, preventing normal application startup.
///
/// In release mode, this displays a clean, user-friendly error screen without
/// exposing internal secrets, URLs, keys, or stack traces.
/// In debug mode, it additionally provides actionable guidance for developers.
class ConfigurationErrorScreen extends StatelessWidget {
  final bool isRelease;
  final VoidCallback? onRetry;

  const ConfigurationErrorScreen({
    super.key,
    required this.isRelease,
    this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceWarm,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      color: AppColors.primaryTeal.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.cloud_off_rounded,
                      size: 48,
                      color: AppColors.primaryTeal,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    isRelease ? 'Service Unavailable' : 'Configuration Required',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                      letterSpacing: -0.3,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Service Unavailable. The application cannot securely connect to the healthcare service. Please contact technical support or ensure you have installed the official application release.',
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: AppColors.textSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (!isRelease) ...[
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Row(
                            children: [
                              Icon(
                                Icons.developer_mode_rounded,
                                size: 18,
                                color: Color(0xFF92400E),
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Development Guidance',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                  color: Color(0xFF92400E),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 8),
                          Text(
                            '• Configure Supabase credentials via:\n'
                            '  --dart-define=SUPABASE_URL=...\n'
                            '  --dart-define=SUPABASE_ANON_KEY=...\n\n'
                            '• Or explicitly enable mock data in development:\n'
                            '  --dart-define=ENABLE_DEV_MOCKS=true',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              fontFamily: 'monospace',
                              color: Color(0xFF78350F),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 32),
                  if (onRetry != null)
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: onRetry,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryTeal,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                        label: const Text(
                          'Retry Connection',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
