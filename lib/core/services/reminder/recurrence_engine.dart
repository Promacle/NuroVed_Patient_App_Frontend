import 'package:timezone/timezone.dart' as tz;

import '../../models/reminder/recurrence_rule.dart';
import '../../models/reminder/reminder_definition.dart';
import '../../models/reminder/wall_clock_time.dart';

/// Clinical recurrence calculation engine responsible for generating future reminder occurrences
/// with strict IANA timezone and Daylight Saving Time (DST) preservation.
class RecurrenceEngine {
  const RecurrenceEngine();

  /// Calculates upcoming occurrences for a [ReminderDefinition] within the given window [[from], [to]].
  ///
  /// Wall-clock times (hour & minute) are strictly preserved across Daylight Saving Time shifts.
  /// Past occurrences relative to [from] are skipped, advancing safely to the next valid date.
  List<tz.TZDateTime> calculateOccurrences({
    required ReminderDefinition reminder,
    required tz.TZDateTime from,
    required tz.TZDateTime to,
    int? maxCount,
  }) {
    if (!reminder.isEnabled) return const [];

    final location = _resolveLocation(reminder.timeZone);
    final tzFrom = tz.TZDateTime.from(from, location);
    final tzTo = tz.TZDateTime.from(to, location);

    if (tzTo.isBefore(tzFrom)) return const [];

    final rule = reminder.recurrence;

    // Check optional recurrence end date
    tz.TZDateTime? tzEnd;
    if (rule.endDate != null) {
      tzEnd = tz.TZDateTime(
        location,
        rule.endDate!.year,
        rule.endDate!.month,
        rule.endDate!.day,
        rule.endDate!.hour,
        rule.endDate!.minute,
        rule.endDate!.second,
      );
      if (tzFrom.isAfter(tzEnd)) return const [];
    }

    final effectiveEnd = tzEnd != null && tzEnd.isBefore(tzTo) ? tzEnd : tzTo;

    // Start evaluation from whichever is later: reminder start date or calculation 'from' date
    final tzStart = tz.TZDateTime(
      location,
      rule.startDate.year,
      rule.startDate.month,
      rule.startDate.day,
    );
    var evalDate = tz.TZDateTime(
      location,
      tzFrom.year,
      tzFrom.month,
      tzFrom.day,
    );

    if (evalDate.isBefore(tzStart)) {
      evalDate = tzStart;
    }

    final occurrences = <tz.TZDateTime>[];
    final sortedTimes = List<WallClockTime>.from(rule.timesOfDay)..sort();

    // Loop through days until we pass effectiveEnd or reach count limits
    const maxDayIterations = 366 * 2; // Safeguard against infinite loops
    var iterations = 0;

    while (!evalDate.isAfter(effectiveEnd) && iterations < maxDayIterations) {
      iterations++;

      if (_isDayEligible(evalDate, tzStart, rule)) {
        for (final time in sortedTimes) {
          final candidate = tz.TZDateTime(
            location,
            evalDate.year,
            evalDate.month,
            evalDate.day,
            time.hour,
            time.minute,
          );

          // Strictly future/current occurrences within bounds
          if (candidate.isAfter(tzFrom) && !candidate.isAfter(effectiveEnd)) {
            occurrences.add(candidate);

            if (maxCount != null && occurrences.length >= maxCount) {
              return occurrences;
            }
            if (rule.maxOccurrences != null &&
                occurrences.length >= rule.maxOccurrences!) {
              return occurrences;
            }
          }
        }
      }

      // If one-time reminder, do not continue past the start date
      if (rule.frequency == RecurrenceFrequency.none) {
        break;
      }

      // Advance calendar date by 1 day directly to prevent DST 23h/25h day-length traps
      evalDate = tz.TZDateTime(
        location,
        evalDate.year,
        evalDate.month,
        evalDate.day + 1,
      );
    }

    return occurrences;
  }

  bool _isDayEligible(
    tz.TZDateTime currentDay,
    tz.TZDateTime startCalendarDay,
    RecurrenceRule rule,
  ) {
    if (currentDay.isBefore(startCalendarDay)) return false;

    final daysDiff = currentDay.difference(startCalendarDay).inDays;

    switch (rule.frequency) {
      case RecurrenceFrequency.none:
        return currentDay.year == startCalendarDay.year &&
            currentDay.month == startCalendarDay.month &&
            currentDay.day == startCalendarDay.day;

      case RecurrenceFrequency.daily:
        if (rule.interval <= 1) return true;
        return daysDiff % rule.interval == 0;

      case RecurrenceFrequency.weekly:
        if (currentDay.weekday != startCalendarDay.weekday) return false;
        final weeksDiff = (daysDiff / 7).floor();
        return weeksDiff % rule.interval == 0;

      case RecurrenceFrequency.selectedDays:
        if (rule.daysOfWeek.isEmpty) return false;
        return rule.daysOfWeek.contains(currentDay.weekday);

      case RecurrenceFrequency.custom:
        if (rule.interval <= 1) return true;
        return daysDiff % rule.interval == 0;

      case RecurrenceFrequency.intervalHours:
        // Hourly intervals evaluate on any day, filtered by specific time slots
        return true;
    }
  }

  tz.Location _resolveLocation(String timeZoneName) {
    try {
      return tz.getLocation(timeZoneName);
    } catch (_) {
      try {
        return tz.local;
      } catch (_) {
        return tz.getLocation('UTC');
      }
    }
  }
}
