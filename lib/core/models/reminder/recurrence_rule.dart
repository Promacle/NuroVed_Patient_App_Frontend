import 'package:flutter/foundation.dart';
import 'wall_clock_time.dart';

/// Supported recurrence frequencies for routine and clinical reminders.
enum RecurrenceFrequency {
  /// One-time reminder that does not repeat.
  none,

  /// Repeats every day.
  daily,

  /// Repeats weekly on the start day or specified days.
  weekly,

  /// Repeats on specific days of the week (e.g. Mon, Wed, Fri).
  selectedDays,

  /// Repeats at regular hourly intervals (e.g. every 6 hours).
  intervalHours,

  /// Custom recurrence pattern with day interval (e.g. every 3 days).
  custom,
}

/// Specification for how and when a reminder repeats over time.
@immutable
class RecurrenceRule {
  final RecurrenceFrequency frequency;
  final int interval;
  final List<int> daysOfWeek;
  final List<WallClockTime> timesOfDay;
  final DateTime startDate;
  final DateTime? endDate;
  final int? maxOccurrences;

  const RecurrenceRule({
    this.frequency = RecurrenceFrequency.daily,
    this.interval = 1,
    this.daysOfWeek = const [],
    required this.timesOfDay,
    required this.startDate,
    this.endDate,
    this.maxOccurrences,
  })  : assert(interval >= 1, 'Interval must be at least 1'),
        assert(timesOfDay.length > 0, 'Must have at least one time of day');

  /// Convenience factory for a one-time reminder at a specific date and time.
  factory RecurrenceRule.oneTime({
    required DateTime dateTime,
  }) {
    return RecurrenceRule(
      frequency: RecurrenceFrequency.none,
      timesOfDay: [WallClockTime(hour: dateTime.hour, minute: dateTime.minute)],
      startDate: DateTime(dateTime.year, dateTime.month, dateTime.day),
      endDate: DateTime(dateTime.year, dateTime.month, dateTime.day, 23, 59, 59),
      maxOccurrences: 1,
    );
  }

  /// Convenience factory for a daily reminder at one or more times.
  factory RecurrenceRule.daily({
    required List<WallClockTime> times,
    required DateTime startDate,
    DateTime? endDate,
    int? maxOccurrences,
  }) {
    return RecurrenceRule(
      frequency: RecurrenceFrequency.daily,
      interval: 1,
      timesOfDay: times,
      startDate: startDate,
      endDate: endDate,
      maxOccurrences: maxOccurrences,
    );
  }

  /// Convenience factory for a reminder repeating on selected weekdays.
  factory RecurrenceRule.selectedDays({
    required List<int> daysOfWeek,
    required List<WallClockTime> times,
    required DateTime startDate,
    DateTime? endDate,
  }) {
    final sortedDays = List<int>.from(daysOfWeek)..sort();
    return RecurrenceRule(
      frequency: RecurrenceFrequency.selectedDays,
      interval: 1,
      daysOfWeek: sortedDays,
      timesOfDay: times,
      startDate: startDate,
      endDate: endDate,
    );
  }

  RecurrenceRule copyWith({
    RecurrenceFrequency? frequency,
    int? interval,
    List<int>? daysOfWeek,
    List<WallClockTime>? timesOfDay,
    DateTime? startDate,
    DateTime? endDate,
    int? maxOccurrences,
  }) {
    return RecurrenceRule(
      frequency: frequency ?? this.frequency,
      interval: interval ?? this.interval,
      daysOfWeek: daysOfWeek ?? this.daysOfWeek,
      timesOfDay: timesOfDay ?? this.timesOfDay,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      maxOccurrences: maxOccurrences ?? this.maxOccurrences,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'frequency': frequency.name,
      'interval': interval,
      'days_of_week': daysOfWeek,
      'times_of_day': timesOfDay.map((t) => t.toMap()).toList(),
      'start_date': startDate.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'max_occurrences': maxOccurrences,
    };
  }

  factory RecurrenceRule.fromMap(Map<String, dynamic> map) {
    RecurrenceFrequency parsedFreq = RecurrenceFrequency.daily;
    if (map['frequency'] != null) {
      final name = map['frequency'].toString().toLowerCase();
      parsedFreq = RecurrenceFrequency.values.firstWhere(
        (f) => f.name.toLowerCase() == name,
        orElse: () => RecurrenceFrequency.daily,
      );
    }

    final rawDays = map['days_of_week'] as List<dynamic>? ?? [];
    final days = rawDays.map((d) => (d as num).toInt()).toList();

    final rawTimes = map['times_of_day'] as List<dynamic>? ?? [];
    final times = rawTimes
        .map((t) => WallClockTime.fromMap(Map<String, dynamic>.from(t as Map)))
        .toList();

    return RecurrenceRule(
      frequency: parsedFreq,
      interval: (map['interval'] as num?)?.toInt() ?? 1,
      daysOfWeek: days,
      timesOfDay: times.isNotEmpty ? times : const [WallClockTime(hour: 8, minute: 0)],
      startDate: DateTime.tryParse(map['start_date']?.toString() ?? '') ?? DateTime.now(),
      endDate: map['end_date'] != null ? DateTime.tryParse(map['end_date'].toString()) : null,
      maxOccurrences: (map['max_occurrences'] as num?)?.toInt(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RecurrenceRule &&
          runtimeType == other.runtimeType &&
          frequency == other.frequency &&
          interval == other.interval &&
          listEquals(daysOfWeek, other.daysOfWeek) &&
          listEquals(timesOfDay, other.timesOfDay) &&
          startDate == other.startDate &&
          endDate == other.endDate &&
          maxOccurrences == other.maxOccurrences;

  @override
  int get hashCode =>
      frequency.hashCode ^
      interval.hashCode ^
      Object.hashAll(daysOfWeek) ^
      Object.hashAll(timesOfDay) ^
      startDate.hashCode ^
      endDate.hashCode ^
      maxOccurrences.hashCode;
}
