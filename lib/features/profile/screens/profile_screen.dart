import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../../app/app_router.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/theme/app_colors.dart';
import '../../auth/controllers/auth_controller.dart';
import '../../settings/controllers/app_settings_controller.dart';
import '../controllers/profile_controller.dart';
import '../widgets/allergy_card.dart';
import '../widgets/metric_card.dart';
import '../widgets/nuroved_id_card.dart';
import '../widgets/profile_header.dart';
import '../widgets/profile_widgets.dart';
import 'emergency_card_screen.dart';

/// Redesigned Profile Screen featuring authenticated NuroVed ID card,
/// organized healthcare sections, and emergency identity integration.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final ProfileController _controller = ProfileController.instance;
  final AppSettingsController _settingsController = AppSettingsController();
  bool isProfileSelected = true;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final bottomClearance = 84.0 + MediaQuery.of(context).padding.bottom;

        return Scaffold(
          backgroundColor: AppColors.kMainBg,
          body: SingleChildScrollView(
            child: Column(
              children: [
                // Redesigned Header with user info, avatar/initials, and settings
                ProfileHeader(
                  onEdit: () => _controller.navigateToEdit(context, () {
                    if (mounted) setState(() {});
                  }),
                ),
                const SizedBox(height: 16),

                // Prominent My NuroVed ID Card
                NurovedIdCard(
                  nurovedId: _controller.profile.nurovedId,
                  userName: _controller.profile.name,
                  isLoading: _controller.isLoading,
                ),
                const SizedBox(height: 16),

                // Personal Profile vs Emergency Card Toggle
                ProfileToggle(
                  isProfileSelected: isProfileSelected,
                  onToggle: (val) => setState(() => isProfileSelected = val),
                ),
                const SizedBox(height: 20),

                // Animated content switching between Personal and Emergency Card
                _buildAnimatedContent(context),
                SizedBox(height: bottomClearance),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAnimatedContent(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: isProfileSelected
          ? _buildPersonalSections(context)
          : EmergencyCardView(
              key: const ValueKey('emergency'),
              data: _controller.userData,
            ),
    );
  }

  Widget _buildPersonalSections(BuildContext context) {
    final data = _controller.userData;
    final l10n = context.l10n;

    return Padding(
      key: const ValueKey('profile'),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section 1: Personal Information
          ProfileSectionTitle(
            title: l10n.profileSectionPersonal,
            icon: Icons.person_outline_rounded,
          ),
          _buildMetricsRow(data),
          const SizedBox(height: 12),
          AllergyCard(allergies: List<String>.from(data['allergies'] ?? [])),
          const SizedBox(height: 20),

          // Section 2: Family & Care
          ProfileSectionTitle(
            title: l10n.profileSectionFamilyCare,
            icon: Icons.people_outline_rounded,
          ),
          ProfileMenuTile(
            title: l10n.profileFamilyConnectionsTile,
            subtitle: l10n.profileFamilyConnectionsSubtitle(
              _controller.familyMembersList.length,
            ),
            icon: Icons.people_alt_outlined,
            trailingBadge: _controller.pendingIncomingRequestsCount > 0
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${_controller.pendingIncomingRequestsCount}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  )
                : null,
            onTap: () => Navigator.pushNamed(context, AppRouter.familyProfiles),
          ),
          ProfileMenuTile(
            title: l10n.profileCareAccessTile,
            subtitle: l10n.profileCareAccessSubtitle,
            icon: Icons.lock_person_outlined,
            onTap: () => Navigator.pushNamed(context, AppRouter.access),
          ),
          ProfileMenuTile(
            title: l10n.profileEmergencyCardTile,
            subtitle: l10n.profileEmergencyCardSubtitle,
            icon: Icons.emergency_outlined,
            iconColor: AppColors.errorRed,
            iconBgColor: AppColors.errorRed.withValues(alpha: 0.12),
            onTap: () => setState(() => isProfileSelected = false),
          ),
          const SizedBox(height: 20),

          // Section 3: Account & Support
          ProfileSectionTitle(
            title: l10n.profileSectionAccountSupport,
            icon: Icons.help_outline_rounded,
          ),
          ProfileMenuTile(
            title: l10n.profileCustomerSupportTile,
            subtitle: l10n.profileCustomerSupportSubtitle,
            icon: Icons.support_agent_rounded,
            onTap: () =>
                Navigator.pushNamed(context, AppRouter.customerSupport),
          ),
          ProfileMenuTile(
            title: l10n.profileReportProblemTile,
            subtitle: l10n.profileReportProblemSubtitle,
            icon: Icons.bug_report_outlined,
            onTap: () => Navigator.pushNamed(context, AppRouter.reportProblem),
          ),
          ProfileMenuTile(
            title: l10n.profilePrivacyPolicyTile,
            icon: Icons.policy_outlined,
            onTap: () => _showPrivacyPolicy(context),
          ),
          ProfileMenuTile(
            title: l10n.profileTermsTile,
            icon: Icons.gavel_outlined,
            onTap: () => _showTermsOfService(context),
          ),
          const SizedBox(height: 16),

          // Logout Action with confirmation dialog
          LogoutButton(
            onLogout: () => _confirmLogout(context),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsRow(Map<String, dynamic> data) {
    return ListenableBuilder(
      listenable: _settingsController,
      builder: (context, _) {
        return Row(
          children: [
            Expanded(
              child: MetricCard(
                icon: Icons.water_drop_outlined,
                value: data['blood'],
                label: context.l10n.profileMetricBlood,
                color: AppColors.errorRed,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricCard(
                icon: Icons.straighten_rounded,
                value:
                    "${_settingsController.formatHeight(data['height'])} ${_settingsController.heightUnit}",
                label: context.l10n.profileMetricHeight,
                color: Colors.blueAccent,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MetricCard(
                icon: Icons.scale_outlined,
                value:
                    "${_settingsController.formatWeight(data['weight'])} ${_settingsController.weightUnit}",
                label: context.l10n.profileMetricWeight,
                color: AppColors.primaryTeal,
              ),
            ),
          ],
        );
      },
    );
  }

  void _confirmLogout(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => LogoutConfirmDialog(
        onConfirm: () async {
          final authCtrl = context.read<AuthController>();
          await _controller.logout();
          if (mounted) {
            await authCtrl.logout(this.context);
          }
        },
      ),
    );
  }

  void _showPrivacyPolicy(BuildContext context) {
    final l10n = context.l10n;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(l10n.privacyPolicyTitle),
        content: const SingleChildScrollView(
          child: Text(
            'NuroVed Privacy & Data Protection\n\n'
            '1. Patient Data Sovereignty: You own and control your health records, glucose logs, and medical history.\n\n'
            '2. Access Control: Patient data is protected by Row Level Security (RLS) policies. Only you and explicitly authorized caregivers can view or edit your records.\n\n'
            '3. Medical Records Security: Uploaded clinical documents are stored in private cloud storage and accessed solely through short-lived signed URLs.\n\n'
            '4. No Data Monetization: NuroVed does not sell, rent, or share personal health information with third parties or advertisers.\n\n'
            '5. Account Erasure: You may delete your account and all associated health data at any time from App Settings.',
            style: TextStyle(fontSize: 13, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonClose),
          ),
        ],
      ),
    );
  }

  void _showTermsOfService(BuildContext context) {
    final l10n = context.l10n;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(l10n.termsOfServiceTitle),
        content: const SingleChildScrollView(
          child: Text(
            'NuroVed Terms of Service\n\n'
            '1. Continuity of Care Companion: NuroVed is designed as a patient tracking and continuity-of-care tool. It does not replace professional medical advice, diagnosis, or clinical judgment.\n\n'
            '2. Medication & Routine Tracking: Medicine reminders and schedule entries are patient-entered tools. Always follow your prescribing clinician\'s instructions and verified prescription labels.\n\n'
            '3. Emergency Situations: If you experience a medical emergency, acute hypoglycaemia, or any severe symptoms, contact emergency medical services or visit the nearest emergency facility immediately.\n\n'
            '4. Caregiver Authorization: Delegated access grants permit appointed caregivers to view or manage records on your behalf. You retain full authority to revoke delegated access at any time.',
            style: TextStyle(fontSize: 13, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.commonClose),
          ),
        ],
      ),
    );
  }
}
