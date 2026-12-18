import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/meal_routine.dart';
import 'package:nuroved_patient/core/models/reminder/notification_schedule_status.dart';
import 'package:nuroved_patient/core/models/reminder/recurrence_rule.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_definition.dart';
import 'package:nuroved_patient/core/models/reminder/wall_clock_time.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/reminder/fake_reminder_repository.dart';
import 'package:nuroved_patient/core/services/notification_scheduler.dart';
import 'package:nuroved_patient/core/services/notifications/fake_notification_service.dart';
import 'package:nuroved_patient/core/services/production_notification_scheduler.dart';
import 'package:nuroved_patient/core/services/reminder/recurrence_engine.dart';
import 'package:nuroved_patient/core/services/reminder/reminder_scheduling_coordinator.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/routine/controllers/routine_controller.dart';

import 'package:timezone/data/latest_all.dart' as tz_data;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    tz_data.initializeTimeZones();
  });

  group('NTF-05: Production Meal & Health Routine Notification Integration Tests', () {
    late FakeReminderRepository repository;
    late FakeNotificationService notificationService;
    late FakeNotificationPermissionManager permissionManager;
    late ReminderSchedulingCoordinator coordinator;
    late ProductionNotificationScheduler scheduler;
    late RoutineController controller;

    final List<Map<String, dynamic>> scheduledNativeCalls = [];
    final List<int> cancelledNativeIds = [];

    setUp(() async {
      scheduledNativeCalls.clear();
      cancelledNativeIds.clear();

      repository = FakeReminderRepository();
      permissionManager = FakeNotificationPermissionManager();
      notificationService = FakeNotificationService(
        permissionManager: permissionManager,
        initialTimeZone: 'UTC',
        initiallyInitialized: true,
      );

      coordinator = ReminderSchedulingCoordinator(
        repository: repository,
        notificationService: notificationService,
        recurrenceEngine: const RecurrenceEngine(),
        nativeScheduler: (reminder, occurrence, exact) async {
          scheduledNativeCalls.add({
            'reminderId': reminder.id,
            'occurrenceId': occurrence.id,
            'notificationId': occurrence.notificationId,
            'scheduledDateTime': occurrence.scheduledDateTime,
            'exact': exact,
            'type': reminder.type,
            'title': reminder.title,
            'body': reminder.body,
          });
        },
        nativeCanceller: (notificationId) async {
          cancelledNativeIds.add(notificationId);
        },
      );

      scheduler = ProductionNotificationScheduler(
        coordinator: coordinator,
        notificationService: notificationService,
        repository: repository,
      );

      ProfileController.resetForTesting(
        initialProfile: const UserProfile(
          id: 'subject-patient-001',
          name: 'Primary Patient',
          email: 'patient@example.com',
          phone: '+919876543210',
          dateOfBirth: '1985-01-01',
          gender: 'Male',
          height: '178',
          weight: '72',
          bloodGroup: 'O+',
          allergies: [],
          chronicConditions: [],
        ),
        initialFamily: [
          const FamilyMember(
            id: 'subject-family-001',
            name: 'Family Mother',
            relation: 'Mother',
          ),
        ],
      );

      RoutineController.resetForTesting(
        scheduler: scheduler,
        coordinator: coordinator,
      );
      controller = RoutineController();
      controller.setCoordinator(coordinator);
      controller.setScheduler(scheduler);
    });

    test('1. Breakfast, lunch, and dinner scheduling creates ReminderType.meal reminders on routine channel', () async {
      controller.addMeal({
        'id': 'meal-breakfast-01',
        'title': 'Breakfast',
        'mealType': 'breakfast',
        'time': '08:00 AM',
        'mealName': 'Oatmeal & Almond Milk',
        'calories': '350 Calories',
      });
      controller.addMeal({
        'id': 'meal-lunch-01',
        'title': 'Lunch',
        'mealType': 'lunch',
        'time': '01:00 PM',
        'mealName': 'Grilled Chicken & Quinoa',
        'calories': '450 Calories',
      });
      controller.addMeal({
        'id': 'meal-dinner-01',
        'title': 'Dinner',
        'mealType': 'dinner',
        'time': '08:00 PM',
        'mealName': 'Steamed Salmon with Asparagus',
        'calories': '500 Calories',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final breakfast = await repository.getReminderById('meal-breakfast-01');
      expect(breakfast, isNotNull);
      expect(breakfast!.type, ReminderType.meal);
      expect(breakfast.title, 'Meal Reminder: Breakfast');
      expect(breakfast.body, 'Time for Breakfast: Oatmeal & Almond Milk');
      expect(breakfast.recurrence.timesOfDay.first, const WallClockTime(hour: 8, minute: 0));

      final lunch = await repository.getReminderById('meal-lunch-01');
      expect(lunch, isNotNull);
      expect(lunch!.type, ReminderType.meal);
      expect(lunch.title, 'Meal Reminder: Lunch');
      expect(lunch.body, 'Time for Lunch: Grilled Chicken & Quinoa');
      expect(lunch.recurrence.timesOfDay.first, const WallClockTime(hour: 13, minute: 0));

      final dinner = await repository.getReminderById('meal-dinner-01');
      expect(dinner, isNotNull);
      expect(dinner!.type, ReminderType.meal);
      expect(dinner.title, 'Meal Reminder: Dinner');
      expect(dinner.body, 'Time for Dinner: Steamed Salmon with Asparagus');
      expect(dinner.recurrence.timesOfDay.first, const WallClockTime(hour: 20, minute: 0));

      // Verify native calls
      expect(scheduledNativeCalls.any((c) => c['reminderId'] == 'meal-breakfast-01'), isTrue);
      expect(scheduledNativeCalls.any((c) => c['reminderId'] == 'meal-lunch-01'), isTrue);
      expect(scheduledNativeCalls.any((c) => c['reminderId'] == 'meal-dinner-01'), isTrue);
    });

    test('2. Custom meal routines schedule cleanly with custom labels and meal names', () async {
      controller.addMeal({
        'id': 'meal-custom-snack',
        'title': 'Evening Snack',
        'mealType': 'custom',
        'time': '04:30 PM',
        'mealName': 'Roasted Almonds & Green Tea',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final reminder = await repository.getReminderById('meal-custom-snack');
      expect(reminder, isNotNull);
      expect(reminder!.type, ReminderType.meal);
      expect(reminder.title, 'Meal Reminder: Evening Snack');
      expect(reminder.body, 'Time for Evening Snack: Roasted Almonds & Green Tea');
      expect(reminder.recurrence.timesOfDay.first, const WallClockTime(hour: 16, minute: 30));
    });

    test('3. Multiple daily meal times schedule distinct occurrences', () async {
      final times = [
        const WallClockTime(hour: 10, minute: 30),
        const WallClockTime(hour: 16, minute: 0),
      ];

      controller.addMeal({
        'id': 'meal-multitime-01',
        'title': 'Hydration & Fruit',
        'doseTimes': times,
        'mealName': 'Fresh Seasonal Fruits',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('meal-multitime-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.length, greaterThanOrEqualTo(2));

      final notificationIds = schedule.activeOccurrences.map((o) => o.notificationId).toSet();
      expect(notificationIds.length, schedule.activeOccurrences.length);
    });

    test('4. Selected weekdays schedule occurrences strictly on designated days', () async {
      final now = DateTime.now();
      final targetDays = [DateTime.tuesday, DateTime.thursday];

      controller.addMeal({
        'id': 'meal-selecteddays-01',
        'title': 'Post-Workout Protein',
        'frequency': 'selectedDays',
        'daysOfWeek': targetDays,
        'time': '07:00 AM',
        'startDate': now,
        'mealName': 'Whey Protein Shake',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('meal-selecteddays-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.isNotEmpty, isTrue);

      for (final occ in schedule.activeOccurrences) {
        expect(targetDays.contains(occ.scheduledDateTime.weekday), isTrue,
            reason: 'Occurrence on weekday ${occ.scheduledDateTime.weekday} must be in $targetDays');
      }
    });

    test('5. Start and end dates constrain meal routine occurrences within the window', () async {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day + 1);
      final end = DateTime(now.year, now.month, now.day + 5, 23, 59, 59);

      controller.addMeal({
        'id': 'meal-windowed-01',
        'title': 'Detox Juice Plan',
        'startDate': start,
        'endDate': end,
        'time': '09:00 AM',
        'mealName': 'Green Celery & Spinach Juice',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('meal-windowed-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.isNotEmpty, isTrue);

      for (final occ in schedule.activeOccurrences) {
        expect(occ.scheduledDateTime.isBefore(start), isFalse);
        expect(occ.scheduledDateTime.isAfter(end), isFalse);
      }
    });

    test('6. Editing a meal reschedules and cancels obsolete notification occurrences', () async {
      controller.addMeal({
        'id': 'meal-edit-01',
        'title': 'Breakfast',
        'time': '08:00 AM',
        'mealName': 'Pancakes',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final initialSchedule = await repository.getSchedule('meal-edit-01');
      expect(initialSchedule, isNotNull);
      final initialNotifIds = initialSchedule!.activeOccurrences.map((o) => o.notificationId).toSet();

      // Edit meal to 08:30 AM with new meal name
      controller.updateMeal(
        'meal-edit-01',
        'Avocado Toast with Poached Eggs',
        ['avocado', 'sourdough bread', 'eggs'],
        {'time': '08:30 AM'},
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Obsolete notifications should have been cancelled
      expect(cancelledNativeIds.any((id) => initialNotifIds.contains(id)), isTrue);

      // Updated reminder should be persisted with new time and body
      final updated = await repository.getReminderById('meal-edit-01');
      expect(updated, isNotNull);
      expect(updated!.body, 'Time for Breakfast: Avocado Toast with Poached Eggs');
      expect(updated.recurrence.timesOfDay.first, const WallClockTime(hour: 8, minute: 30));
    });

    test('7. Disabling cancels future alarms and preserves definition; re-enabling replenishes', () async {
      controller.addMeal({
        'id': 'meal-toggle-01',
        'title': 'Late Night Snack',
        'time': '10:30 PM',
        'mealName': 'Warm Chamomile Tea',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final initialSchedule = await repository.getSchedule('meal-toggle-01');
      expect(initialSchedule, isNotNull);
      final activeIds = initialSchedule!.activeOccurrences.map((o) => o.notificationId).toList();

      // Disable meal reminder
      final index = controller.meals.indexWhere((m) => m['id'] == 'meal-toggle-01');
      controller.updateMealMap(index, {'isEnabled': false});
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Native alarms cancelled
      for (final id in activeIds) {
        expect(cancelledNativeIds.contains(id), isTrue);
      }

      // Definition is still in repository
      final disabledReminder = await repository.getReminderById('meal-toggle-01');
      expect(disabledReminder, isNotNull);

      // Re-enable reminder via scheduler
      await scheduler.enableReminder('meal-toggle-01');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final reEnabledReminder = await repository.getReminderById('meal-toggle-01');
      expect(reEnabledReminder, isNotNull);
      expect(reEnabledReminder!.isEnabled, isTrue);

      final newSchedule = await repository.getSchedule('meal-toggle-01');
      expect(newSchedule, isNotNull);
      expect(newSchedule!.activeOccurrences.isNotEmpty, isTrue);
    });

    test('8. Deleting a meal cancels native alarms and deletes from repository', () async {
      controller.addMeal({
        'id': 'meal-delete-01',
        'title': 'Brunch',
        'time': '11:00 AM',
        'mealName': 'Fruit Bowl',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('meal-delete-01');
      expect(schedule, isNotNull);
      final notifIds = schedule!.activeOccurrences.map((o) => o.notificationId).toList();

      controller.deleteMealById('meal-delete-01');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Native notifications cancelled
      for (final id in notifIds) {
        expect(cancelledNativeIds.contains(id), isTrue);
      }

      // Repository purged
      expect(await repository.getReminderById('meal-delete-01'), isNull);
      expect(await repository.getSchedule('meal-delete-01'), isNull);
    });

    test('9. Permission denial saves meal routine to storage without throwing or blocking UI', () async {
      permissionManager.permissionStatus = NotificationPermissionStatus.denied;

      controller.addMeal({
        'id': 'meal-denied-01',
        'title': 'Afternoon Tea',
        'time': '04:00 PM',
        'mealName': 'Herbal Infusion',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Saved in controller
      expect(controller.meals.any((m) => m['id'] == 'meal-denied-01'), isTrue);

      // Saved in repository
      final reminder = await repository.getReminderById('meal-denied-01');
      expect(reminder, isNotNull);

      // Status recorded as permissionDenied
      final schedule = await repository.getSchedule('meal-denied-01');
      expect(schedule, isNotNull);
      for (final occ in schedule!.activeOccurrences) {
        expect(occ.status, NotificationScheduleStatus.permissionDenied);
      }

      // No native notifications scheduled
      expect(scheduledNativeCalls.any((c) => c['reminderId'] == 'meal-denied-01'), isFalse);
    });

    test('10. Repeated saves do not generate duplicate definitions or orphan IDs', () async {
      controller.addMeal({
        'id': 'meal-idempotent-01',
        'title': 'Morning Smoothie',
        'time': '07:30 AM',
        'mealName': 'Berry Spinach Smoothie',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Resave same ID
      controller.addMeal({
        'id': 'meal-idempotent-01',
        'title': 'Morning Smoothie',
        'time': '07:30 AM',
        'mealName': 'Berry Spinach Smoothie',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final all = await repository.getAllReminders();
      final matches = all.where((r) => r.id == 'meal-idempotent-01').toList();
      expect(matches.length, 1);
    });

    test('11. Family profile isolation: meal routines and reminders are strictly separated by subjectId', () async {
      // Add meal for primary patient
      controller.addMeal({
        'id': 'meal-patient-01',
        'title': 'Breakfast',
        'time': '08:00 AM',
        'mealName': 'Diabetic Oatmeal',
      });

      // Switch to family member
      ProfileController.instance.switchSubject('subject-family-001');
      expect(controller.meals.any((m) => m['id'] == 'meal-patient-01'), isFalse);

      // Add meal for family member
      controller.addMeal({
        'id': 'meal-mother-01',
        'title': 'Lunch',
        'time': '01:00 PM',
        'mealName': 'Lentil Soup with Rice',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(controller.meals.length, 1);
      expect(controller.meals.first['mealName'], 'Lentil Soup with Rice');

      // Verify repository subject isolation
      final patientMeals = await repository.getAllReminders(subjectId: 'subject-patient-001');
      expect(patientMeals.any((r) => r.id == 'meal-patient-01'), isTrue);
      expect(patientMeals.any((r) => r.id == 'meal-mother-01'), isFalse);

      final motherMeals = await repository.getAllReminders(subjectId: 'subject-family-001');
      expect(motherMeals.any((r) => r.id == 'meal-mother-01'), isTrue);
      expect(motherMeals.any((r) => r.id == 'meal-patient-01'), isFalse);
    });

    test('12. Clinical truthfulness: notifications NEVER automatically mark meal as eaten (isCompleted)', () async {
      controller.addMeal({
        'id': 'meal-safety-01',
        'title': 'Dinner',
        'time': '08:00 PM',
        'mealName': 'Grilled Tofu & Vegetables',
        'isCompleted': false,
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final mealIndex = controller.meals.indexWhere((m) => m['id'] == 'meal-safety-01');
      expect(controller.meals[mealIndex]['isCompleted'], isFalse);

      // Simulate native notification firing / background delivery / replenish
      await coordinator.replenishRollingHorizon();

      // Meal intake status MUST remain false
      expect(controller.meals[mealIndex]['isCompleted'], isFalse);

      // Only explicit user intake marks completed
      controller.intakeMeal('meal-safety-01');
      expect(controller.meals[mealIndex]['isCompleted'], isTrue);
    });

    test('13. ProductionNotificationScheduler.scheduleMealReminder creates proper ReminderType.meal definition', () async {
      final result = await scheduler.scheduleMealReminder(
        id: 'scheduler-meal-01',
        title: 'Post-Workout',
        mealName: 'Protein Shake & Banana',
        subjectId: 'subject-patient-001',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 17, minute: 0)],
          startDate: DateTime.now(),
        ),
        mealType: 'custom',
      );

      expect(result.isSuccess, isTrue);

      final reminder = await repository.getReminderById('scheduler-meal-01');
      expect(reminder, isNotNull);
      expect(reminder!.type, ReminderType.meal);
      expect(reminder.title, 'Meal Reminder: Post-Workout');
      expect(reminder.body, 'Time for Post-Workout: Protein Shake & Banana');
      expect(reminder.metadata['meal_type'], 'custom');
      expect(reminder.metadata['meal_name'], 'Protein Shake & Banana');
    });

    test('14. Privacy: notification body never includes calories, macros, or diagnostics', () async {
      controller.addMeal({
        'id': 'meal-privacy-01',
        'title': 'Lunch',
        'time': '01:00 PM',
        'mealName': 'Greek Salad',
        'calories': '320 Calories',
        'protein': '12g',
        'diagnostics': 'Elevated HbA1c',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final reminder = await repository.getReminderById('meal-privacy-01');
      expect(reminder, isNotNull);
      expect(reminder!.body, isNot(contains('320 Calories')));
      expect(reminder.body, isNot(contains('12g')));
      expect(reminder.body, isNot(contains('HbA1c')));
      expect(reminder.body, isNot(contains('Elevated')));
      expect(reminder.body, 'Time for Lunch: Greek Salad');
    });

    test('15. MealRoutine.toReminderDefinition generates correct ReminderDefinition model', () {
      final routine = MealRoutine(
        id: 'meal-model-01',
        subjectId: 'subject-patient-001',
        title: 'Lunch',
        mealType: 'lunch',
        mealName: 'Quinoa Bowl',
        calories: '420 Calories',
        doseTimes: const [WallClockTime(hour: 13, minute: 0)],
        frequency: RecurrenceFrequency.daily,
      );

      final definition = routine.toReminderDefinition(timeZone: 'Asia/Kolkata');
      expect(definition.id, 'meal-model-01');
      expect(definition.type, ReminderType.meal);
      expect(definition.subjectId, 'subject-patient-001');
      expect(definition.title, 'Meal Reminder: Lunch');
      expect(definition.body, 'Time for Lunch: Quinoa Bowl');
      expect(definition.timeZone, 'Asia/Kolkata');
      expect(definition.recurrence.timesOfDay.first, const WallClockTime(hour: 13, minute: 0));
      expect(definition.isEnabled, isTrue);
      expect(definition.metadata['meal_type'], 'lunch');
      expect(definition.metadata['meal_name'], 'Quinoa Bowl');
    });
  });
}
