import 'package:flutter/foundation.dart';
import 'reminder_occurrence.dart';

/// Tracks the active scheduled state and horizon occurrences for a [ReminderDefinition].
@immutable
class ReminderSchedule {
  final String reminderId;
  final List<ReminderOccurrence> activeOccurrences;
  final DateTime? lastScheduledAt;
  final DateTime? horizonEndDate;

  const ReminderSchedule({
    required this.reminderId,
    this.activeOccurrences = const [],
    this.lastScheduledAt,
    this.horizonEndDate,
  });

  /// The next upcoming occurrence in the schedule.
  ReminderOccurrence? get nextOccurrence {
    if (activeOccurrences.isEmpty) return null;
    final sorted = List<ReminderOccurrence>.from(activeOccurrences)..sort();
    final now = DateTime.now();
    for (final occ in sorted) {
      if (occ.scheduledDateTime.isAfter(now)) {
        return occ;
      }
    }
    return sorted.first;
  }

  ReminderSchedule copyWith({
    String? reminderId,
    List<ReminderOccurrence>? activeOccurrences,
    DateTime? lastScheduledAt,
    DateTime? horizonEndDate,
  }) {
    return ReminderSchedule(
      reminderId: reminderId ?? this.reminderId,
      activeOccurrences: activeOccurrences ?? this.activeOccurrences,
      lastScheduledAt: lastScheduledAt ?? this.lastScheduledAt,
      horizonEndDate: horizonEndDate ?? this.horizonEndDate,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'reminder_id': reminderId,
      'active_occurrences': activeOccurrences.map((o) => o.toMap()).toList(),
      'last_scheduled_at': lastScheduledAt?.toIso8601String(),
      'horizon_end_date': horizonEndDate?.toIso8601String(),
    };
  }

  factory ReminderSchedule.fromMap(Map<String, dynamic> map) {
    final rawOccurrences = map['active_occurrences'] as List<dynamic>? ?? [];
    final occurrences = rawOccurrences
        .map((o) => ReminderOccurrence.fromMap(Map<String, dynamic>.from(o as Map)))
        .toList();

    return ReminderSchedule(
      reminderId: map['reminder_id']?.toString() ?? '',
      activeOccurrences: occurrences,
      lastScheduledAt: map['last_scheduled_at'] != null
          ? DateTime.tryParse(map['last_scheduled_at'].toString())
          : null,
      horizonEndDate: map['horizon_end_date'] != null
          ? DateTime.tryParse(map['horizon_end_date'].toString())
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderSchedule &&
          runtimeType == other.runtimeType &&
          reminderId == other.reminderId &&
          listEquals(activeOccurrences, other.activeOccurrences) &&
          lastScheduledAt == other.lastScheduledAt &&
          horizonEndDate == other.horizonEndDate;

  @override
  int get hashCode =>
      reminderId.hashCode ^
      Object.hashAll(activeOccurrences) ^
      lastScheduledAt.hashCode ^
      horizonEndDate.hashCode;
}
