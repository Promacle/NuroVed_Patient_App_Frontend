import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../app/app_router.dart';
import '../../../core/localization/app_localizations_extension.dart';
import '../controllers/auth_controller.dart';
import 'custom_text_field.dart';

class AuthForm extends StatelessWidget {
  final bool isSignUp;

  const AuthForm({super.key, this.isSignUp = false});

  @override
  Widget build(BuildContext context) {
    final authController = Provider.of<AuthController>(context);

    return Column(
      children: [
        // 1. Email Field
        CustomTextField(
          label: context.l10n.loginEmailLabel,
          hint: isSignUp ? context.l10n.loginEmailHint : 'name@example.com',
          prefixIcon: Icons.email_outlined,
          controller: authController.emailController,
          onChanged: (_) => authController.onFieldChanged(),
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 20),

        // 2. Password Field
        CustomTextField(
          label: context.l10n.loginPasswordLabel,
          hint: '*******************',
          prefixIcon: Icons.lock_outline,
          isPassword: !authController.isPasswordVisible,
          controller: authController.passwordController,
          onChanged: (_) => authController.validatePasswords(),
          suffixIcon: IconButton(
            tooltip: authController.isPasswordVisible
                ? context.l10n.semanticsHidePassword
                : context.l10n.semanticsShowPassword,
            icon: Icon(
              authController.isPasswordVisible
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              color: Colors.grey.withValues(alpha: 0.6),
            ),
            onPressed: authController.togglePasswordVisibility,
          ),
        ),

        // 3. Forget Password Link (Only for Login Screen)
        if (!isSignUp) ...[
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () =>
                  Navigator.pushNamed(context, AppRouter.forgotPassword),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.only(top: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                context.l10n.loginForgotPassword,
                style: const TextStyle(
                  color: Color(0xFFE11D48),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        ],

        // 4. Password Confirmation (Only for Sign Up Screen)
        if (isSignUp) ...[
          const SizedBox(height: 20),
          CustomTextField(
            label: context.l10n.signupConfirmPasswordLabel,
            hint: '*******************',
            prefixIcon: Icons.lock_outline,
            isPassword: !authController.isConfirmPasswordVisible,
            controller: authController.confirmPasswordController,
            onChanged: (_) => authController.validatePasswords(),
            borderColor: authController.showPasswordError
                ? const Color(0xFFFDA4AF)
                : null,
            suffixIcon: IconButton(
              tooltip: authController.isConfirmPasswordVisible
                  ? context.l10n.semanticsHidePassword
                  : context.l10n.semanticsShowPassword,
              icon: Icon(
                authController.isConfirmPasswordVisible
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                color: Colors.grey.withValues(alpha: 0.6),
              ),
              onPressed: authController.toggleConfirmPasswordVisibility,
            ),
          ),
          if (authController.showPasswordError) ...[
            const SizedBox(height: 12),
            _buildErrorBox(context.l10n.validationPasswordMismatch),
          ],
        ],

        if (authController.errorMessage != null) ...[
          const SizedBox(height: 16),
          _buildErrorBox(authController.errorMessage!),
        ],

        const SizedBox(height: 30),

        // 5. Action Button (Sign In or Continue)
        Builder(
          builder: (context) {
            final isThrottled =
                !isSignUp && authController.isSignInCooldownActive;
            return SizedBox(
              width: double.infinity,
              height: 58,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF004445), // Deep teal
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  elevation: 0,
                ),
                onPressed: (authController.showPasswordError ||
                        authController.isLoading ||
                        isThrottled)
                    ? null
                    : () {
                        if (isSignUp) {
                          authController.nextStep();
                        } else {
                          authController.signIn(context);
                        }
                      },
                child: authController.isLoading
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2.5,
                        ),
                      )
                    : isThrottled
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.timer_outlined,
                                color: Colors.white,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Retry in ${authController.signInCooldownRemaining.inSeconds}s',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                isSignUp
                                    ? context.l10n.commonContinue
                                    : context.l10n.loginSignInButton,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Icon(
                                Icons.arrow_right_alt,
                                color: Colors.white,
                                size: 28,
                              ),
                            ],
                          ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildErrorBox(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFECDD3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error, color: Color(0xFFE11D48), size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: Colors.black87,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
