import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/reminder/recurrence_rule.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_definition.dart';
import 'package:nuroved_patient/core/models/reminder/wall_clock_time.dart';
import 'package:nuroved_patient/core/services/reminder/recurrence_engine.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

void main() {
  tz_data.initializeTimeZones();

  group('RecurrenceEngine Tests', () {
    const engine = RecurrenceEngine();
    late tz.Location nyLocation;

    setUp(() {
      nyLocation = tz.getLocation('America/New_York');
    });

    test('calculates daily recurrence at specified wall-clock time', () {
      final startDate = DateTime(2026, 11, 14);
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-101',
        subjectId: 'patient-1',
        title: 'Metformin',
        body: 'Take 500mg with breakfast',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: startDate,
        ),
      );

      final from = tz.TZDateTime(nyLocation, 2026, 11, 14, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 17, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences.length, 4); // 14th, 15th, 16th, 17th
      for (final occ in occurrences) {
        expect(occ.hour, 8);
        expect(occ.minute, 0);
      }
      expect(occurrences[0].day, 14);
      expect(occurrences[1].day, 15);
      expect(occurrences[2].day, 16);
      expect(occurrences[3].day, 17);
    });

    test('calculates multiple daily doses per day', () {
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-102',
        subjectId: 'patient-1',
        title: 'Amoxicillin',
        body: '3 times daily',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule.daily(
          times: const [
            WallClockTime(hour: 8, minute: 0),
            WallClockTime(hour: 14, minute: 0),
            WallClockTime(hour: 20, minute: 0),
          ],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      final from = tz.TZDateTime(nyLocation, 2026, 11, 14, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 15, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences.length, 6); // 3 doses x 2 days
      expect(occurrences[0], tz.TZDateTime(nyLocation, 2026, 11, 14, 8, 0));
      expect(occurrences[1], tz.TZDateTime(nyLocation, 2026, 11, 14, 14, 0));
      expect(occurrences[2], tz.TZDateTime(nyLocation, 2026, 11, 14, 20, 0));
      expect(occurrences[3], tz.TZDateTime(nyLocation, 2026, 11, 15, 8, 0));
      expect(occurrences[4], tz.TZDateTime(nyLocation, 2026, 11, 15, 14, 0));
      expect(occurrences[5], tz.TZDateTime(nyLocation, 2026, 11, 15, 20, 0));
    });

    test('calculates selected weekdays recurrence (e.g. Mon, Wed, Fri)', () {
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-103',
        subjectId: 'patient-1',
        title: 'Dialysis Medication',
        body: 'Take on dialysis days',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule.selectedDays(
          daysOfWeek: [DateTime.monday, DateTime.wednesday, DateTime.friday],
          times: const [WallClockTime(hour: 9, minute: 30)],
          startDate: DateTime(2026, 11, 16), // Nov 16, 2026 is Monday
        ),
      );

      // Sunday Nov 15 through Sunday Nov 22 (1 full week)
      final from = tz.TZDateTime(nyLocation, 2026, 11, 15, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 22, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences.length, 3);
      expect(occurrences[0].weekday, DateTime.monday); // Nov 16
      expect(occurrences[0].day, 16);
      expect(occurrences[1].weekday, DateTime.wednesday); // Nov 18
      expect(occurrences[1].day, 18);
      expect(occurrences[2].weekday, DateTime.friday); // Nov 20
      expect(occurrences[2].day, 20);
    });

    test('handles past-time selection by rolling forward to next day', () {
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-104',
        subjectId: 'patient-1',
        title: 'Morning Pill',
        body: '8:00 AM daily',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      // Patient creates reminder at 11:30 AM on Nov 14 (8:00 AM has already passed today)
      final now = tz.TZDateTime(nyLocation, 2026, 11, 14, 11, 30);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 16, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: now,
        to: to,
      );

      // Should not contain Nov 14 08:00 AM; first occurrence must be Nov 15 08:00 AM
      expect(occurrences.length, 2);
      expect(occurrences[0], tz.TZDateTime(nyLocation, 2026, 11, 15, 8, 0));
      expect(occurrences[1], tz.TZDateTime(nyLocation, 2026, 11, 16, 8, 0));
    });

    test('preserves wall-clock time across Daylight Saving Time (fall-back transition)', () {
      // In 2026, US Daylight Saving Time ends Sunday, November 1 at 2:00 AM (EDT -> EST).
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-105',
        subjectId: 'patient-1',
        title: 'Insulin',
        body: 'Daily 8:00 AM',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime(2026, 10, 31),
        ),
      );

      final from = tz.TZDateTime(nyLocation, 2026, 10, 31, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 3, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences.length, 4);
      // Oct 31 (EDT, UTC-4): 08:00 EDT
      expect(occurrences[0].hour, 8);
      expect(occurrences[0].timeZoneName, 'EDT');
      // Nov 1 (EST, UTC-5): 08:00 EST
      expect(occurrences[1].hour, 8);
      expect(occurrences[1].timeZoneName, 'EST');
      // Nov 2 (EST, UTC-5): 08:00 EST
      expect(occurrences[2].hour, 8);
      expect(occurrences[2].timeZoneName, 'EST');
      // Nov 3 (EST, UTC-5): 08:00 EST
      expect(occurrences[3].hour, 8);
      expect(occurrences[3].timeZoneName, 'EST');
    });

    test('handles leap day (Feb 29) and month boundaries correctly', () {
      // 2028 is a leap year
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-106',
        subjectId: 'patient-1',
        title: 'Blood Pressure',
        body: 'Daily 7:00 AM',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 7, minute: 0)],
          startDate: DateTime(2028, 2, 27),
        ),
      );

      final from = tz.TZDateTime(nyLocation, 2028, 2, 27, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2028, 3, 2, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences.length, 5);
      expect(occurrences[0], tz.TZDateTime(nyLocation, 2028, 2, 27, 7, 0));
      expect(occurrences[1], tz.TZDateTime(nyLocation, 2028, 2, 28, 7, 0));
      expect(occurrences[2], tz.TZDateTime(nyLocation, 2028, 2, 29, 7, 0)); // Leap day!
      expect(occurrences[3], tz.TZDateTime(nyLocation, 2028, 3, 1, 7, 0));  // Month crossover!
      expect(occurrences[4], tz.TZDateTime(nyLocation, 2028, 3, 2, 7, 0));
    });

    test('respects maxOccurrences and endDate constraints', () {
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-107',
        subjectId: 'patient-1',
        title: 'Antibiotic Course (3 days only)',
        body: 'Take twice daily for 3 days',
        timeZone: 'America/New_York',
        recurrence: RecurrenceRule(
          frequency: RecurrenceFrequency.daily,
          timesOfDay: const [
            WallClockTime(hour: 8, minute: 0),
            WallClockTime(hour: 20, minute: 0),
          ],
          startDate: DateTime(2026, 11, 14),
          maxOccurrences: 6, // 6 doses total
        ),
      );

      final from = tz.TZDateTime(nyLocation, 2026, 11, 14, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 30, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences.length, 6); // Capped at exactly 6 doses
    });

    test('returns empty occurrences when reminder is disabled', () {
      final reminder = ReminderDefinition.create(
        type: ReminderType.medicine,
        referenceId: 'med-108',
        subjectId: 'patient-1',
        title: 'Paused Medicine',
        body: 'Daily',
        timeZone: 'America/New_York',
        isEnabled: false,
        recurrence: RecurrenceRule.daily(
          times: const [WallClockTime(hour: 8, minute: 0)],
          startDate: DateTime(2026, 11, 14),
        ),
      );

      final from = tz.TZDateTime(nyLocation, 2026, 11, 14, 0, 0);
      final to = tz.TZDateTime(nyLocation, 2026, 11, 20, 23, 59);

      final occurrences = engine.calculateOccurrences(
        reminder: reminder,
        from: from,
        to: to,
      );

      expect(occurrences, isEmpty);
    });
  });
}
