import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/reminder/notification_schedule_status.dart';
import 'package:nuroved_patient/core/models/reminder/recurrence_rule.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_definition.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_occurrence.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_schedule.dart';
import 'package:nuroved_patient/core/models/reminder/wall_clock_time.dart';
import 'package:nuroved_patient/core/repositories/reminder/fake_reminder_repository.dart';
import 'package:nuroved_patient/core/repositories/reminder/local_reminder_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalReminderRepository Tests', () {
    late LocalReminderRepository repository;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      repository = LocalReminderRepository();
    });

    test('saves and retrieves reminder definitions', () async {
      final reminder = ReminderDefinition.create(
        id: 'rem-001',
        type: ReminderType.medicine,
        referenceId: 'med-atorvastatin',
        subjectId: 'subject-user-1',
        title: 'Atorvastatin 10mg',
        body: 'Take 1 tablet before bed',
        timeZone: 'Asia/Kolkata',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 21, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      await repository.saveReminder(reminder);

      final retrieved = await repository.getReminderById('rem-001');
      expect(retrieved, isNotNull);
      expect(retrieved?.id, 'rem-001');
      expect(retrieved?.title, 'Atorvastatin 10mg');
      expect(retrieved?.timeZone, 'Asia/Kolkata');
      expect(retrieved?.recurrence.timesOfDay.first.hour, 21);
    });

    test('filters reminders by subjectId and enabledOnly', () async {
      final rem1 = ReminderDefinition.create(
        id: 'rem-user-1',
        type: ReminderType.medicine,
        referenceId: 'med-1',
        subjectId: 'user-primary',
        title: 'User Med Active',
        body: 'Dose',
        timeZone: 'UTC',
        isEnabled: true,
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      final rem2 = ReminderDefinition.create(
        id: 'rem-user-2',
        type: ReminderType.routine,
        referenceId: 'rout-1',
        subjectId: 'user-primary',
        title: 'User Routine Disabled',
        body: 'Walk',
        timeZone: 'UTC',
        isEnabled: false,
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 18, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      final rem3 = ReminderDefinition.create(
        id: 'rem-family-1',
        type: ReminderType.medicine,
        referenceId: 'med-2',
        subjectId: 'family-member-2',
        title: 'Family Med',
        body: 'Dose',
        timeZone: 'UTC',
        isEnabled: true,
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 12, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      await repository.saveReminder(rem1);
      await repository.saveReminder(rem2);
      await repository.saveReminder(rem3);

      final all = await repository.getAllReminders();
      expect(all.length, 3);

      final primaryAll = await repository.getAllReminders(subjectId: 'user-primary');
      expect(primaryAll.length, 2);

      final primaryEnabled = await repository.getAllReminders(
        subjectId: 'user-primary',
        enabledOnly: true,
      );
      expect(primaryEnabled.length, 1);
      expect(primaryEnabled.first.id, 'rem-user-1');
    });

    test('deletes reminder and cascading schedule', () async {
      final reminder = ReminderDefinition.create(
        id: 'rem-to-delete',
        type: ReminderType.medicine,
        referenceId: 'med-del',
        subjectId: 'user-1',
        title: 'Delete Me',
        body: 'Dose',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      final schedule = ReminderSchedule(
        reminderId: 'rem-to-delete',
        activeOccurrences: [
          ReminderOccurrence(
            id: 'occ-del-1',
            reminderId: 'rem-to-delete',
            notificationId: 1001,
            scheduledDateTime: DateTime(2026, 11, 14, 8, 0),
            timeZone: 'UTC',
            status: NotificationScheduleStatus.scheduled,
          ),
        ],
      );

      await repository.saveReminder(reminder);
      await repository.saveSchedule(schedule);

      expect(await repository.getReminderById('rem-to-delete'), isNotNull);
      expect(await repository.getSchedule('rem-to-delete'), isNotNull);

      await repository.deleteReminder('rem-to-delete');

      expect(await repository.getReminderById('rem-to-delete'), isNull);
      expect(await repository.getSchedule('rem-to-delete'), isNull);
    });

    test('persists and restores definitions across simulated app restarts', () async {
      final reminder = ReminderDefinition.create(
        id: 'rem-restart',
        type: ReminderType.medicine,
        referenceId: 'med-restart',
        subjectId: 'user-1',
        title: 'Restart Survivor',
        body: 'Survives app kill',
        timeZone: 'Asia/Kolkata',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 10, minute: 15)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      await repository.saveReminder(reminder);

      // Simulate app restart by instantiating a fresh repository instance
      final freshRepo = LocalReminderRepository();
      final loaded = await freshRepo.getReminderById('rem-restart');

      expect(loaded, isNotNull);
      expect(loaded?.title, 'Restart Survivor');
      expect(loaded?.recurrence.timesOfDay.first.minute, 15);
    });

    test('recovers safely from corrupted stored data without crashing', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        LocalReminderRepository.remindersKey,
        '{"schema_version": 1, "reminders": "THIS_IS_CORRUPTED_NON_MAP"}',
      );

      final results = await repository.getAllReminders();
      expect(results, isEmpty); // Recovered cleanly without throwing
    });
  });

  group('FakeReminderRepository Tests', () {
    test('provides complete in-memory CRUD operations', () async {
      final repo = FakeReminderRepository();
      final reminder = ReminderDefinition.create(
        id: 'fake-rem-1',
        type: ReminderType.meal,
        referenceId: 'meal-breakfast',
        subjectId: 'user-1',
        title: 'Breakfast Time',
        body: 'Oatmeal',
        timeZone: 'UTC',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 30)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      await repo.saveReminder(reminder);
      expect(await repo.getReminderById('fake-rem-1'), isNotNull);
      expect((await repo.getAllReminders()).length, 1);

      await repo.deleteReminder('fake-rem-1');
      expect(await repo.getReminderById('fake-rem-1'), isNull);
      expect((await repo.getAllReminders()).isEmpty, isTrue);
    });
  });
}
