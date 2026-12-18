import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../app/app_router.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/services/platform_share_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../family/widgets/family_care_qr_card.dart';

/// Prominently displays the authenticated user's unique NuroVed ID (NV-XXXX-XXXX)
/// with Copy, Share, and QR Code actions.
class NurovedIdCard extends StatelessWidget {
  final String nurovedId;
  final String userName;
  final bool isLoading;

  const NurovedIdCard({
    super.key,
    required this.nurovedId,
    required this.userName,
    this.isLoading = false,
  });

  void _copyId(BuildContext context) {
    if (nurovedId.isEmpty || nurovedId == 'Not assigned') return;
    Clipboard.setData(ClipboardData(text: nurovedId));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(context.l10n.profileIdCopiedFeedback)),
          ],
        ),
        backgroundColor: AppColors.primaryTeal,
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Future<void> _shareId(BuildContext context) async {
    if (nurovedId.isEmpty || nurovedId == 'Not assigned') return;
    final message = context.l10n.profileShareMessage(nurovedId);
    final outcome = await PlatformShareService.shareText(
      text: message,
      subject: 'My NuroVed ID: $nurovedId',
    );

    if (outcome == ShareOutcome.copiedToClipboard && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.profileIdCopiedFeedback),
          backgroundColor: AppColors.primaryTeal,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  void _showQrModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        decoration: const BoxDecoration(
          color: AppColors.kMainBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FamilyCareQrCard(
                userName: userName,
                nurovedId: nurovedId,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.pushNamed(
                      context,
                      AppRouter.familyProfiles,
                      arguments: 2, // Connect tab
                    );
                  },
                  icon: const Icon(Icons.people_alt_outlined, color: AppColors.primaryTeal),
                  label: Text(
                    context.l10n.familyConnectionsHeader,
                    style: const TextStyle(
                      color: AppColors.primaryTeal,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.primaryTeal, width: 1.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

  @override
  Widget build(BuildContext context) {
    final displayId = isLoading
        ? '...'
        : (nurovedId.isNotEmpty ? nurovedId : context.l10n.profileUnassignedId);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F1ED),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFBFE3D5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primaryTeal.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.badge_outlined,
                      color: AppColors.primaryTeal,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      context.l10n.profileMyNurovedId,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2C4E4E),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              Tooltip(
                message: 'Verified Public Identifier',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFD1E6DF)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 13, color: AppColors.primaryTeal),
                      SizedBox(width: 4),
                      Text(
                        'PUBLIC ID',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primaryTeal,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Prominent ID display container
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFD1E6DF), width: 1.5),
            ),
            child: Center(
              child: SelectableText(
                displayId,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1E4D4D),
                  letterSpacing: 1.8,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Action Buttons: Copy ID, Share ID, QR Code
          Row(
            children: [
              Expanded(
                child: _buildActionButton(
                  context,
                  icon: Icons.copy_rounded,
                  label: context.l10n.profileCopyId,
                  onTap: () => _copyId(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  context,
                  icon: Icons.share_rounded,
                  label: context.l10n.profileShareId,
                  onTap: () => _shareId(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  context,
                  icon: Icons.qr_code_2_rounded,
                  label: context.l10n.profileQrShortcut,
                  onTap: () => _showQrModal(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Explanatory Copy
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFD1E6DF)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  color: Color(0xFF2C4E4E),
                  size: 16,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.l10n.profileIdExplanation,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF3B5B5B),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFD1E6DF)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: const Color(0xFF2C4E4E)),
              const SizedBox(height: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
