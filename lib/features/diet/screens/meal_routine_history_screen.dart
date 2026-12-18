import 'package:flutter/material.dart';
import 'package:nuroved_patient/core/localization/app_localizations_extension.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import 'package:nuroved_patient/features/diet/controllers/diet_controller.dart';
import 'package:nuroved_patient/features/routine/screens/routine_detail_screen.dart';

import '../widgets/diet_planner_widgets.dart';

class MealRoutineHistoryScreen extends StatefulWidget {
  const MealRoutineHistoryScreen({super.key});

  @override
  State<MealRoutineHistoryScreen> createState() =>
      _MealRoutineHistoryScreenState();
}

class _MealRoutineHistoryScreenState extends State<MealRoutineHistoryScreen> {
  final DietController _dietController = DietController();
  int _expandedDayIndex = 0;

  @override
  void initState() {
    super.initState();
    if (_dietController.savedDietPlan == null) {
      _dietController.loadPersistedPlan();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (Navigator.canPop(context)) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.kMainBg,
        body: Column(
          children: [
            DietPlannerHeader(
              title: context.l10n.dietMealRoutineHistoryNav,
              subtitle: context.l10n.dietMealRoutineHistorySubtitle,
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: _dietController,
                builder: (context, _) {
                  final plan = _dietController.savedDietPlan;
                  if (plan == null) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 76,
                              height: 76,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE8F2EF),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.calendar_month_outlined,
                                size: 38,
                                color: Color(0xFF2C4E4E),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              context.l10n.dietNoMealRoutineSaved,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF2C4E4E),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              context.l10n.dietNoMealRoutineSavedSubtitle,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFF5A6A6A),
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 24),
                            ElevatedButton(
                              onPressed: () {
                                if (Navigator.canPop(context)) {
                                  Navigator.pop(context);
                                }
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2C4E4E),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: Text(
                                context.l10n.dietBackToOverview,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        _buildWeeklyMealPlanCard(plan),
                        const SizedBox(height: 30),
                        _buildActionButtons(),
                        const SizedBox(height: 150),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWeeklyMealPlanCard(Map<String, dynamic> plan) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F2EF).withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            offset: const Offset(0, 15),
            spreadRadius: -10,
          ),
        ],
      ),
      child: Column(
        children: [
          _buildWeeklyHeader(),
          const SizedBox(height: 15),
          _buildWeeklyList(plan['weeklyPlan'] ?? []),
        ],
      ),
    );
  }

  Widget _buildWeeklyHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Icon(
                Icons.calendar_month_outlined,
                color: Color(0xFF7CB9A8),
                size: 24,
              ),
              const SizedBox(width: 10),
              Text(
                context.l10n.dietWeeklyMealPlan,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C4E4E),
                ),
              ),
            ],
          ),
          IconButton(
            icon: const Icon(Icons.edit_note, color: Color(0xFF2C4E4E)),
            onPressed: () => Navigator.pushNamed(context, '/edit-meal'),
          ),
        ],
      ),
    );
  }

  Widget _buildWeeklyList(List weeklyPlan) {
    return Column(
      children: List.generate(weeklyPlan.length, (index) {
        final dayData = weeklyPlan[index];
        return _buildDayItem(index + 1, dayData['dayName'], dayData['meals']);
      }),
    );
  }

  Widget _buildDayItem(int dayNum, String dayName, List meals) {
    final isExpanded = _expandedDayIndex == dayNum - 1;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => setState(
              () => _expandedDayIndex = isExpanded ? -1 : dayNum - 1,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
              decoration: BoxDecoration(
                color: const Color(0xFF7CB9A8),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 5),
                    spreadRadius: -2,
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    context.l10n.dietDayNumberName(dayNum, dayName),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    color: Colors.white,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 5),
              child: Column(
                children: meals
                    .map(
                      (m) => _buildMealCard(
                        m['header']?.toString() ?? '',
                        m['title']?.toString() ?? '',
                        (m['ingredients'] as List?)
                                ?.map((e) => e.toString())
                                .toList() ??
                            <String>[],
                        rawMeal: m is Map<String, dynamic>
                            ? m
                            : (m is Map ? Map<String, dynamic>.from(m) : null),
                      ),
                    )
                    .toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMealCard(
    String header,
    String title,
    List<String> ingredients, {
    Map<String, dynamic>? rawMeal,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 15),
      decoration: BoxDecoration(
        color: const Color(0xFF7CB9A8).withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(15),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 12,
            offset: const Offset(0, 8),
            spreadRadius: -4,
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: () {
            String category = header;
            String timeStr = '';
            if (header.contains('(') && header.contains(')')) {
              final parts = header.split('(');
              category = parts[0].trim();
              timeStr = parts[1].replaceAll(')', '').trim();
            } else if (header.contains('-')) {
              final parts = header.split('-');
              category = parts[0].trim();
              timeStr = parts[1].trim();
            } else if (header.contains('•')) {
              final parts = header.split('•');
              category = parts[0].trim();
              timeStr = parts[1].trim();
            }
            if (category.isEmpty) category = 'Meal';
            if (timeStr.isEmpty && rawMeal != null && rawMeal['time'] != null) {
              timeStr = rawMeal['time'].toString();
            }

            final calories = rawMeal?['calories']?.toString();
            final protein = rawMeal?['protein']?.toString();
            final carbs = rawMeal?['carbs']?.toString();
            final fat = rawMeal?['fat']?.toString();
            final fiber = rawMeal?['fiber']?.toString();
            final instructions = rawMeal?['instructions']?.toString();
            final isCompleted = rawMeal?['isCompleted'] == true;

            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => RoutineDetailScreen(
                  title: category,
                  time: timeStr,
                  mealName: title,
                  calories: calories,
                  ingredients: ingredients,
                  protein: protein,
                  carbs: carbs,
                  fat: fat,
                  fiber: fiber,
                  instructions: instructions,
                  isCompleted: isCompleted,
                ),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.5),
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    header,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  "${context.l10n.dietIngredientsHeader.toUpperCase()}:",
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                ...ingredients.map(
                  (item) => Padding(
                    padding: const EdgeInsets.only(left: 5, bottom: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          "• ",
                          style: TextStyle(color: Colors.white, fontSize: 10),
                        ),
                        Expanded(
                          child: Text(
                            item,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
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

  Widget _buildActionButtons() {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          height: 55,
          child: ElevatedButton(
            onPressed: null,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2C4E4E),
              disabledBackgroundColor: const Color(
                0xFF2C4E4E,
              ).withValues(alpha: 0.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
            child: Text(
              context.l10n.commonDone,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
        const SizedBox(height: 15),
        GestureDetector(
          onTap: () => _confirmDelete(context),
          child: Container(
            width: double.infinity,
            height: 55,
            decoration: BoxDecoration(
              color: Colors.grey.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Colors.grey.shade400),
            ),
            alignment: Alignment.center,
            child: Text(
              context.l10n.commonDelete,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                color: Color(0xFF5A6A6A),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _confirmDelete(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(dialogCtx.l10n.dietDeleteDialogTitle),
        content: Text(dialogCtx.l10n.dietDeleteDialogMessage),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text(
              dialogCtx.l10n.commonCancel,
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE11D48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              Navigator.pop(dialogCtx);
              _dietController.deleteDietPlan();
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.l10n.dietPlanDeletedSuccess),
                  backgroundColor: AppColors.primaryTeal,
                ),
              );
              if (Navigator.canPop(context)) {
                Navigator.pop(context);
              }
            },
            child: Text(
              dialogCtx.l10n.commonDelete,
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}
