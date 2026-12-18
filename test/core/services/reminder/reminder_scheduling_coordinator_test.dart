import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/reminder/notification_schedule_status.dart';
import 'package:nuroved_patient/core/models/reminder/recurrence_rule.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_definition.dart';
import 'package:nuroved_patient/core/models/reminder/wall_clock_time.dart';
import 'package:nuroved_patient/core/repositories/reminder/fake_reminder_repository.dart';
import 'package:nuroved_patient/core/services/notification_scheduler.dart';
import 'package:nuroved_patient/core/services/notifications/fake_notification_service.dart';
import 'package:nuroved_patient/core/services/reminder/recurrence_engine.dart';
import 'package:nuroved_patient/core/services/reminder/reminder_scheduling_coordinator.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

void main() {
  setUpAll(() {
    tz_data.initializeTimeZones();
  });

  group('ReminderSchedulingCoordinator Tests', () {
    late FakeReminderRepository repository;
    late FakeNotificationService notificationService;
    late FakeNotificationPermissionManager permissionManager;
    late ReminderSchedulingCoordinator coordinator;

    late Set<int> scheduledNativeIds;

    setUp(() {
      repository = FakeReminderRepository();
      permissionManager = FakeNotificationPermissionManager();
      scheduledNativeIds = <int>{};
      notificationService = FakeNotificationService(
        permissionManager: permissionManager,
        initiallyInitialized: true,
      );
      coordinator = ReminderSchedulingCoordinator(
        repository: repository,
        notificationService: notificationService,
        recurrenceEngine: const RecurrenceEngine(),
        nativeScheduler: (rem, occ, exact) async {
          scheduledNativeIds.add(occ.notificationId);
        },
        nativeCanceller: (id) async {
          scheduledNativeIds.remove(id);
        },
        maxNotificationCapacity: 64, // Simulate iOS 64-notification limit
        reservedCapacity: 14,        // 50 slots available for reminders
      );
    });

    test('budgeting calculations adhere to iOS capacity constraints', () {
      expect(coordinator.maxNotificationCapacity, 64);
      expect(coordinator.reservedCapacity, 14);
      expect(coordinator.availableNotificationBudget, 50);
    });

    test('dynamically adjusts scheduling horizon based on daily dose density', () {
      // Scenario A: Low density patient (1 daily dose)
      // 50 slots / 1 dose = 50 -> clamped to 30 days max
      final rem1 = ReminderDefinition.create(
        id: 'rem-low',
        type: ReminderType.medicine,
        referenceId: 'med-1',
        subjectId: 'patient-1',
        title: 'Once Daily',
        body: 'Pill',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );
      expect(coordinator.calculateDynamicHorizonDays([rem1]), 30);

      // Scenario B: Medium density patient (5 daily doses across 2 meds)
      // 50 slots / 5 doses = 10 days horizon
      final rem2 = ReminderDefinition.create(
        id: 'rem-med-2',
        type: ReminderType.medicine,
        referenceId: 'med-2',
        subjectId: 'patient-1',
        title: 'Multiple Doses',
        body: 'Pills',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [
            WallClockTime(hour: 8, minute: 0),
            WallClockTime(hour: 12, minute: 0),
            WallClockTime(hour: 16, minute: 0),
            WallClockTime(hour: 20, minute: 0),
          ],
          startDate: DateTime(2026, 11, 14),
        ),
      );
      expect(coordinator.calculateDynamicHorizonDays([rem1, rem2]), 10);

      // Scenario C: High density multi-morbid patient (15 daily doses)
      // 50 slots / 15 doses = 3 days horizon (never exhausts the 64-notification limit!)
      final remHighList = List.generate(
        15,
        (i) => ReminderDefinition.create(
          id: 'rem-high-$i',
          type: ReminderType.medicine,
          referenceId: 'med-$i',
          subjectId: 'patient-1',
          title: 'Med $i',
          body: 'Dose',
          timeZone: 'UTC',
          recurrence: RecurrenceRule.daily(
            times: [WallClockTime(hour: i % 24, minute: 0)],
            startDate: DateTime(2026, 11, 14),
          ),
        ),
      );
      expect(coordinator.calculateDynamicHorizonDays(remHighList), 3);
    });

    test('onReminderSaved persists definition and populates active schedule occurrences', () async {
      final reminder = ReminderDefinition.create(
        id: 'rem-save-test',
        type: ReminderType.medicine,
        referenceId: 'med-atorvastatin',
        subjectId: 'user-1',
        title: 'Atorvastatin 10mg',
        body: '1 tablet * 09:00 PM',
        timeZone: 'Asia/Kolkata',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 21, minute: 0)],
          startDate: DateTime.now(),
        ),
      );

      await coordinator.onReminderSaved(reminder);

      final stored = await repository.getReminderById('rem-save-test');
      expect(stored, isNotNull);
      expect(stored?.title, 'Atorvastatin 10mg');

      final schedule = await repository.getSchedule('rem-save-test');
      expect(schedule, isNotNull);
      expect(schedule?.activeOccurrences, isNotEmpty);
      expect(
        schedule?.activeOccurrences.every(
          (o) => o.status == NotificationScheduleStatus.scheduled,
        ),
        isTrue,
      );
    });

    test('disabling reminder cancels native notifications and marks schedule cancelled', () async {
      final reminder = ReminderDefinition.create(
        id: 'rem-disable-test',
        type: ReminderType.medicine,
        referenceId: 'med-aspirin',
        subjectId: 'user-1',
        title: 'Aspirin',
        body: 'After lunch',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 13, minute: 0)],
          startDate: DateTime.now(),
        ),
      );

      await coordinator.onReminderSaved(reminder);

      final activeSchedule = await repository.getSchedule('rem-disable-test');
      expect(activeSchedule?.activeOccurrences.first.status, NotificationScheduleStatus.scheduled);

      // Disable reminder
      await coordinator.onReminderDisabled('rem-disable-test');

      final disabledSchedule = await repository.getSchedule('rem-disable-test');
      expect(
        disabledSchedule?.activeOccurrences.every(
          (o) => o.status == NotificationScheduleStatus.cancelled,
        ),
        isTrue,
      );
    });

    test('handles denied notification permissions gracefully without losing reminders', () async {
      permissionManager.permissionStatus = NotificationPermissionStatus.denied;

      final reminder = ReminderDefinition.create(
        id: 'rem-perm-denied',
        type: ReminderType.medicine,
        referenceId: 'med-insulin',
        subjectId: 'user-1',
        title: 'Insulin',
        body: '10 units',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime.now(),
        ),
      );

      // Must succeed cleanly without crashing
      await coordinator.onReminderSaved(reminder);

      final stored = await repository.getReminderById('rem-perm-denied');
      expect(stored, isNotNull);

      final schedule = await repository.getSchedule('rem-perm-denied');
      expect(schedule, isNotNull);
      expect(schedule?.activeOccurrences, isNotEmpty);
      // Status is flagged as permissionDenied so UI knows alerts are unavailable
      expect(
        schedule?.activeOccurrences.every(
          (o) => o.status == NotificationScheduleStatus.permissionDenied,
        ),
        isTrue,
      );
    });

    test('replenishRollingHorizon caps total occurrences strictly to available budget', () async {
      // Create 20 daily reminders (each with 3 times = 60 daily doses)
      final reminders = List.generate(
        20,
        (i) => ReminderDefinition.create(
          id: 'rem-dense-$i',
          type: ReminderType.medicine,
          referenceId: 'med-$i',
          subjectId: 'user-1',
          title: 'Med $i',
          body: 'Dose',
          timeZone: 'UTC',
          recurrence: RecurrenceRule.daily(
            times: const [
              WallClockTime(hour: 8, minute: 0),
              WallClockTime(hour: 14, minute: 0),
              WallClockTime(hour: 20, minute: 0),
            ],
            startDate: DateTime.now(),
          ),
        ),
      );

      for (final rem in reminders) {
        await repository.saveReminder(rem);
      }

      await coordinator.replenishRollingHorizon();

      final allSchedules = await repository.getAllSchedules();
      var totalActiveOccurrences = 0;
      for (final s in allSchedules) {
        totalActiveOccurrences += s.activeOccurrences.length;
      }

      // Total scheduled occurrences must NEVER exceed the available budget (50 slots)
      expect(totalActiveOccurrences <= coordinator.availableNotificationBudget, isTrue);
      expect(totalActiveOccurrences, coordinator.availableNotificationBudget);
    });

    test('reconciles and replenishes after app restart', () async {
      final reminder = ReminderDefinition.create(
        id: 'rem-restart-reconcile',
        type: ReminderType.medicine,
        referenceId: 'med-reconcile',
        subjectId: 'user-1',
        title: 'Reconciliation Med',
        body: 'Dose',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 9, minute: 0)],
          startDate: DateTime.now(),
        ),
      );

      await coordinator.onReminderSaved(reminder);

      // Simulate app restart / foreground resume
      await coordinator.replenishRollingHorizon();

      final schedule = await repository.getSchedule('rem-restart-reconcile');
      expect(schedule, isNotNull);
      expect(schedule?.activeOccurrences, isNotEmpty);
    });
  });
}
