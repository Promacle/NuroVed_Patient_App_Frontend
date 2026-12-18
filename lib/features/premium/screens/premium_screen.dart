import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:intl/intl.dart';

import '../../../app/app_router.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/localization/app_localizations_extension.dart';
import '../../../core/theme/app_colors.dart';
import '../../home/screens/main_layout.dart';
import '../controllers/subscription_controller.dart';

/// Modern, clinical, and trustworthy Explore Premium screen for NuroVed.
///
/// Communicates the clinical value of NuroVed Premium across Clinical & Records,
/// Intelligence & Nutrition, and Connected Care. Fully supports Free/Preview
/// and Active Subscriber states, transparent plan pricing, expandable clinical
/// FAQs, safe-area bottom navigation clearance, and localization.
class PremiumScreen extends StatefulWidget {
  const PremiumScreen({super.key});

  @override
  State<PremiumScreen> createState() => _PremiumScreenState();
}

class _PremiumScreenState extends State<PremiumScreen> {
  final SubscriptionController _subscriptionController =
      SubscriptionController();

  /// 0 for Monthly (₹89/Month), 1 for Yearly (₹67/Month - ₹804/Year, Most Popular).
  int _selectedPlan = 1;

  bool _isRestoring = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final mediaQuery = MediaQuery.of(context);
    final safeBottom = mediaQuery.padding.bottom;
    final hasBottomNav =
        context.findAncestorWidgetOfExactType<MainLayout>() != null;

    final double bottomPadding = hasBottomNav
        ? (84.0 + safeBottom + 24.0)
        : (safeBottom > 0 ? safeBottom + 24.0 : 24.0);

    return ListenableBuilder(
      listenable: _subscriptionController,
      builder: (context, _) {
        final isSubscriber = _subscriptionController.isPremiumActive;

        return Scaffold(
          backgroundColor: AppColors.kMainBg,
          body: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.only(bottom: bottomPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(context),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 20,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Section A: Hero Value Proposition / Active Member Card
                      if (isSubscriber)
                        _buildActiveSubscriberCard(context)
                      else
                        _buildFreeHeroCard(context),

                      const SizedBox(height: 24),

                      // Section B: Categorized Clinical Benefits
                      _buildCategorizedBenefits(context),

                      const SizedBox(height: 28),

                      // Section C: Plan Selection & Pricing (for non-subscribers or plan switchers)
                      if (!isSubscriber) ...[
                        _buildPlanSelectionHeader(context),
                        const SizedBox(height: 14),
                        _buildOfferBanner(context),
                        const SizedBox(height: 16),
                        _buildPlanCard(
                          index: 1,
                          title: l10n.premiumYearlyPlan,
                          price: '₹67',
                          period: l10n.premiumPerMonth,
                          subtitle: l10n.premiumYearlyPricePerYear,
                          isMostPopular: true,
                          mostPopularLabel: l10n.premiumMostPopular,
                        ),
                        const SizedBox(height: 14),
                        _buildPlanCard(
                          index: 0,
                          title: l10n.premiumMonthlyPlan,
                          price: '₹89',
                          period: l10n.premiumPerMonth,
                          subtitle: l10n.premiumMonthlyOffer,
                        ),
                        const SizedBox(height: 16),
                        _buildSubscriptionPreviewNotice(context),
                        const SizedBox(height: 20),
                        _buildContinueButton(context),
                        const SizedBox(height: 28),
                      ],

                      // Section D: Trust, Privacy & Cancellation
                      _buildTrustAndTransparencySection(context),

                      const SizedBox(height: 28),

                      // Section E: Frequently Asked Questions
                      _buildFaqSection(context),

                      const SizedBox(height: 24),

                      // Section F: Restore Purchases & Legal Disclaimers
                      _buildRestoreAndLegal(context),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==========================================
  // SECTION 1: HEADER
  // ==========================================

  Widget _buildHeader(BuildContext context) {
    final l10n = context.l10n;
    final topPadding = MediaQuery.of(context).padding.top;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, topPadding + 14, 20, 24),
      decoration: const BoxDecoration(
        color: AppColors.kTopBg,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            label: l10n.commonBack,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: () => Navigator.maybePop(context),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: const BoxDecoration(
                    color: Color(0xFF769E93),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.arrow_back,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.premiumExploreTitle,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.premiumExploreSubtitle,
                  style: const TextStyle(
                    color: AppColors.textGrey,
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // SECTION 2: HERO / ACTIVE STATUS CARD
  // ==========================================

  Widget _buildFreeHeroCard(BuildContext context) {
    final l10n = context.l10n;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F1EE),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.borderTeal.withValues(alpha: 0.6)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primaryTeal.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    l10n.premiumPaidTierLabel.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryTeal,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.premiumUpgradeCardTitle,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1B5E20),
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.premiumUpgradeCardSubtitle,
                  style: const TextStyle(
                    color: Color(0xFF334155),
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: AppColors.surfaceMint,
              shape: BoxShape.circle,
              border: Border.all(
                color: AppColors.primaryTeal.withValues(alpha: 0.25),
                width: 2,
              ),
            ),
            child: const Center(
              child: FaIcon(
                FontAwesomeIcons.crown,
                size: 24,
                color: AppColors.primaryTeal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveSubscriberCard(BuildContext context) {
    final l10n = context.l10n;
    final planName = _subscriptionController.activePlanName ?? l10n.premiumPaidTierLabel;
    final renewalDate = _subscriptionController.renewalDate;
    final formattedRenewal = renewalDate != null
        ? DateFormat('dd MMMM yyyy').format(renewalDate)
        : '';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFE6F4EA),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF34A853).withValues(alpha: 0.4), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: Color(0xFF34A853),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.premiumActiveBadge,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1E4620),
                      ),
                    ),
                    Text(
                      l10n.premiumActiveRenewalInfo(planName),
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF2E7D32),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (formattedRenewal.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_available, size: 16, color: Color(0xFF1E4620)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Renews on $formattedRenewal',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E4620),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => _showManageSubscriptionDialog(context),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFF1E4620)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: Text(
                l10n.premiumManageSubscription,
                style: const TextStyle(
                  color: Color(0xFF1E4620),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // SECTION 3: CATEGORIZED CLINICAL BENEFITS
  // ==========================================

  Widget _buildCategorizedBenefits(BuildContext context) {
    final l10n = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                l10n.premiumSectionEverythingFreePlus,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Divider(color: AppColors.borderSubtle)),
          ],
        ),
        const SizedBox(height: 18),

        // Category 1: Clinical & Records
        _buildCategoryHeader(l10n.premiumCategoryClinical, Icons.folder_shared_outlined),
        const SizedBox(height: 10),
        _buildFeatureCard(
          icon: const Icon(
            Icons.document_scanner_rounded,
            color: AppColors.primaryTeal,
            size: 22,
          ),
          title: l10n.premiumFeatureScannerTitle,
          subtitle: l10n.premiumFeatureScannerSub,
          badgeLabel: l10n.premiumBadgeIncluded,
          isIncluded: true,
        ),
        _buildFeatureCard(
          icon: const Icon(
            Icons.timeline_rounded,
            color: AppColors.primaryTeal,
            size: 22,
          ),
          title: l10n.premiumFeatureTimelineTitle,
          subtitle: l10n.premiumFeatureTimelineSub,
          badgeLabel: l10n.premiumBadgeIncluded,
          isIncluded: true,
        ),

        const SizedBox(height: 18),

        // Category 2: Intelligence & Nutrition
        _buildCategoryHeader(l10n.premiumCategoryIntelligence, Icons.psychology_outlined),
        const SizedBox(height: 10),
        _buildFeatureCard(
          icon: const FaIcon(
            FontAwesomeIcons.brain,
            color: AppColors.primaryTeal,
            size: 20,
          ),
          title: l10n.premiumFeatureAiInsightsTitle,
          subtitle: l10n.premiumFeatureAiInsightsSub,
          badgeLabel: l10n.premiumBadgeIncluded,
          isIncluded: true,
        ),
        _buildFeatureCard(
          icon: const Icon(
            Icons.restaurant_menu_rounded,
            color: AppColors.primaryTeal,
            size: 22,
          ),
          title: l10n.premiumFeatureDietTitle,
          subtitle: l10n.premiumFeatureDietSub,
          badgeLabel: l10n.premiumBadgeIncluded,
          isIncluded: true,
        ),

        const SizedBox(height: 18),

        // Category 3: Connected Care & Family
        _buildCategoryHeader(l10n.premiumCategoryConnected, Icons.diversity_1_outlined),
        const SizedBox(height: 10),
        _buildFeatureCard(
          icon: const Icon(
            Icons.groups_rounded,
            color: AppColors.primaryTeal,
            size: 22,
          ),
          title: l10n.premiumFeatureFamilyTitle,
          subtitle: l10n.premiumFeatureFamilySub,
          badgeLabel: l10n.premiumBadgeIncluded,
          isIncluded: true,
        ),
        _buildFeatureCard(
          icon: const Icon(
            Icons.ios_share_outlined,
            color: AppColors.primaryTeal,
            size: 22,
          ),
          title: l10n.premiumFeatureShareTitle,
          subtitle: l10n.premiumFeatureShareSub,
          badgeLabel: l10n.premiumBadgeComingSoon,
          isIncluded: false,
        ),
      ],
    );
  }

  Widget _buildCategoryHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.primaryTeal),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: Color(0xFF2C4E4E),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeatureCard({
    required Widget icon,
    required String title,
    required String subtitle,
    required String badgeLabel,
    required bool isIncluded,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.surfaceMint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: icon,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: isIncluded
                            ? const Color(0xFFE8F5E9)
                            : const Color(0xFFFFF3E0),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isIncluded
                              ? const Color(0xFFC8E6C9)
                              : const Color(0xFFFFE0B2),
                        ),
                      ),
                      child: Text(
                        badgeLabel,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: isIncluded
                              ? const Color(0xFF2E7D32)
                              : const Color(0xFFE65100),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // SECTION 4: PLAN SELECTION & PRICING
  // ==========================================

  Widget _buildPlanSelectionHeader(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      children: [
        Flexible(
          child: Text(
            l10n.premiumSelectYourPlan,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(child: Divider(color: AppColors.borderSubtle)),
      ],
    );
  }

  Widget _buildOfferBanner(BuildContext context) {
    final l10n = context.l10n;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F1EE),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.borderTeal),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.premiumLimitedOffer,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.premiumYearlyDiscount,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF004D40),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  l10n.premiumTakeControlToday,
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.borderTeal),
              ),
              child: Text(
                l10n.premiumSaveAmount,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF004D40),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlanCard({
    required int index,
    required String title,
    required String price,
    required String period,
    required String subtitle,
    bool isMostPopular = false,
    String? mostPopularLabel,
  }) {
    final isSelected = _selectedPlan == index;

    return GestureDetector(
      key: ValueKey('plan_card_$index'),
      onTap: () => setState(() => _selectedPlan = index),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFFEFF8F5) : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isSelected
                    ? const Color(0xFF2C4E4E)
                    : AppColors.borderSubtle,
                width: isSelected ? 2.0 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isSelected ? 0.06 : 0.02),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            price,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF2C4E4E),
                            ),
                          ),
                          Text(
                            period,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF2C4E4E),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF2C4E4E),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFF2C4E4E)
                          : const Color(0xFFCBD5E1),
                      width: 2,
                    ),
                    color: isSelected
                          ? const Color(0xFF2C4E4E)
                          : Colors.transparent,
                  ),
                  child: isSelected
                      ? const Icon(Icons.check, size: 16, color: Colors.white)
                      : null,
                ),
              ],
            ),
          ),
          if (isMostPopular)
            Positioned(
              top: -10,
              right: 24,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF004D40),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.1),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  mostPopularLabel ?? 'Most Popular',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSubscriptionPreviewNotice(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F2EF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC7E2D9)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, size: 18, color: Color(0xFF2C4E4E)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.premiumPreviewNotice,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2C4E4E),
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // SECTION 5: TRUST & TRANSPARENCY
  // ==========================================

  Widget _buildTrustAndTransparencySection(BuildContext context) {
    final l10n = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.shield_outlined, size: 16, color: AppColors.primaryTeal),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Trust & Privacy',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Column(
            children: [
              _buildTrustItem(
                icon: Icons.lock_outline_rounded,
                title: l10n.premiumTrustPrivacyTitle,
                subtitle: l10n.premiumTrustPrivacySub,
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(color: AppColors.borderSubtle, height: 1),
              ),
              _buildTrustItem(
                icon: Icons.published_with_changes_rounded,
                title: l10n.premiumTrustCancelTitle,
                subtitle: l10n.premiumTrustCancelSub,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTrustItem({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppColors.surfaceMint,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 20, color: AppColors.primaryTeal),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: Color(0xFF2C4E4E),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // SECTION 6: FREQUENTLY ASKED QUESTIONS
  // ==========================================

  Widget _buildFaqSection(BuildContext context) {
    final l10n = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.help_outline_rounded, size: 16, color: AppColors.primaryTeal),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                l10n.premiumFaqSectionTitle,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _buildFaqItem(
          key: const ValueKey('faq_tile_0'),
          question: l10n.premiumFaqQ1,
          answer: l10n.premiumFaqA1,
        ),
        _buildFaqItem(
          key: const ValueKey('faq_tile_1'),
          question: l10n.premiumFaqQ2,
          answer: l10n.premiumFaqA2,
        ),
        _buildFaqItem(
          key: const ValueKey('faq_tile_2'),
          question: l10n.premiumFaqQ3,
          answer: l10n.premiumFaqA3,
        ),
        _buildFaqItem(
          key: const ValueKey('faq_tile_3'),
          question: l10n.premiumFaqQ4,
          answer: l10n.premiumFaqA4,
        ),
      ],
    );
  }

  Widget _buildFaqItem({
    required Key key,
    required String question,
    required String answer,
  }) {
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
          ),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            iconColor: AppColors.primaryTeal,
            collapsedIconColor: AppColors.textGrey,
            title: Text(
              question,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Color(0xFF2C4E4E),
              ),
            ),
            children: [
              Text(
                answer,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF475569),
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================
  // SECTION 7: RESTORE & LEGAL
  // ==========================================

  Widget _buildRestoreAndLegal(BuildContext context) {
    final l10n = context.l10n;

    return Center(
      child: Column(
        children: [
          TextButton(
            key: const ValueKey('restore_purchases_button'),
            onPressed: _isRestoring ? null : () => _handleRestorePurchases(context),
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primaryTeal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            ),
            child: _isRestoring
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.primaryTeal,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(l10n.premiumRestoring),
                    ],
                  )
                : Text(
                    l10n.premiumRestorePurchases,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              '${AppStrings.appName} • ${AppStrings.tagline}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11,
                color: Color(0xFF94A3B8),
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // SECTION 8: IN-CONTENT CONTINUE BUTTON
  // ==========================================

  Widget _buildContinueButton(BuildContext context) {
    final l10n = context.l10n;

    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        key: const ValueKey('continue_to_premium_button'),
        onPressed: () {
          final String planName = _selectedPlan == 1
              ? 'Yearly Premium'
              : 'Monthly Premium';
          final String price = _selectedPlan == 1 ? '₹67' : '₹89';
          final String period = l10n.premiumPerMonth;

          Navigator.pushNamed(
            context,
            AppRouter.purchase,
            arguments: {
              'planName': planName,
              'price': price,
              'period': period,
            },
          );
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF2C4E4E),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 2,
          shadowColor: const Color(0xFF2C4E4E).withValues(alpha: 0.25),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.premiumContinueButton,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ==========================================
  // HANDLERS & DIALOGS
  // ==========================================

  Future<void> _handleRestorePurchases(BuildContext context) async {
    setState(() => _isRestoring = true);
    final l10n = context.l10n;
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    final success = await _subscriptionController.restorePurchases();

    if (!mounted) return;
    setState(() => _isRestoring = false);

    scaffoldMessenger.showSnackBar(
      SnackBar(
        content: Text(
          success ? l10n.premiumRestoreSuccess : l10n.premiumRestoreNoActive,
        ),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showManageSubscriptionDialog(BuildContext context) {
    final l10n = context.l10n;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(l10n.premiumManageSubscription),
        content: const Text(
          'Subscriptions can be managed, upgraded, or cancelled anytime directly in your device App Store or Google Play account settings.',
          style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
