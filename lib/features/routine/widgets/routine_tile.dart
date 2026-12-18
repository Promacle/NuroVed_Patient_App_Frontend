import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';

/// Redesigned, responsive, production-grade individual meal card widget.
///
/// Features clean white surface with soft borders, distinct meal category icons,
/// structured typography for category, meal name, timing, calories, and completion status.
class RoutineTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool isCompleted;
  final VoidCallback onTap;
  final String? mealName;
  final String? calories;
  final List<String>? ingredients;

  const RoutineTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.isCompleted = false,
    this.mealName,
    this.calories,
    this.ingredients,
  });

  IconData _getCategoryIcon(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('breakfast')) {
      return Icons.wb_sunny_outlined;
    } else if (lower.contains('lunch')) {
      return Icons.lunch_dining_outlined;
    } else if (lower.contains('dinner')) {
      return Icons.dinner_dining_outlined;
    } else if (lower.contains('snack')) {
      return Icons.apple_outlined;
    }
    return Icons.restaurant_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final categoryIcon = _getCategoryIcon(title);
    final hasMealName =
        mealName != null && mealName!.trim().isNotEmpty && mealName != title;
    final primaryTitle = hasMealName ? mealName! : title;
    final categoryLabel = hasMealName ? title : null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: Colors.transparent,
        child: Container(
          decoration: BoxDecoration(
            color: isCompleted ? const Color(0xFFF0FDF4) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isCompleted
                  ? AppColors.primaryTeal.withValues(alpha: 0.35)
                  : const Color(0xFFE2E8F0),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.04),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Row 1: Leading Category Icon + Name & Category + Trailing Action
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isCompleted
                              ? AppColors.primaryTeal.withValues(alpha: 0.14)
                              : const Color(0xFFEDF6F3),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Center(
                          child: Icon(
                            categoryIcon,
                            color: isCompleted
                                ? AppColors.primaryTeal
                                : const Color(0xFF397D71),
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (categoryLabel != null) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(
                                    0xFF318686,
                                  ).withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  categoryLabel.toUpperCase(),
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF004445),
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),
                            ],
                            Text(
                              primaryTitle,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: isCompleted
                                    ? const Color(0xFF475569)
                                    : const Color(0xFF1E293B),
                                height: 1.25,
                              ),
                              softWrap: true,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isCompleted)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primaryTeal.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_circle_rounded,
                                color: AppColors.primaryTeal,
                                size: 16,
                              ),
                              SizedBox(width: 4),
                              Text(
                                "Done",
                                style: TextStyle(
                                  color: AppColors.primaryTeal,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Container(
                          width: 32,
                          height: 32,
                          decoration: const BoxDecoration(
                            color: Color(0xFFF1F5F9),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_forward_ios_rounded,
                            color: Color(0xFF64748B),
                            size: 14,
                          ),
                        ),
                    ],
                  ),

                  // Row 2: Metadata Chips (Time, Calories, Ingredients)
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (subtitle.isNotEmpty)
                        _buildChip(
                          icon: Icons.access_time_rounded,
                          label: subtitle,
                          bgColor: const Color(0xFFF1F5F9),
                          textColor: const Color(0xFF334155),
                          iconColor: const Color(0xFF64748B),
                        ),
                      if (calories != null && calories!.trim().isNotEmpty)
                        _buildChip(
                          icon: Icons.local_fire_department_outlined,
                          label: calories!,
                          bgColor: const Color(0xFFFFF7ED),
                          textColor: const Color(0xFFC2410C),
                          iconColor: const Color(0xFFEA580C),
                        ),
                      if (ingredients != null && ingredients!.isNotEmpty)
                        _buildChip(
                          icon: Icons.restaurant_menu_rounded,
                          label: "${ingredients!.length} items",
                          bgColor: const Color(0xFFF0FDF4),
                          textColor: const Color(0xFF15803D),
                          iconColor: const Color(0xFF16A34A),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildChip({
    required IconData icon,
    required String label,
    required Color bgColor,
    required Color textColor,
    required Color iconColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: iconColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
