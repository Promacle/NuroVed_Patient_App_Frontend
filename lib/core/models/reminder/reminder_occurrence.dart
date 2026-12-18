import 'package:flutter/foundation.dart';
import 'notification_schedule_status.dart';

/// Represents a single scheduled occurrence of a [ReminderDefinition].
@immutable
class ReminderOccurrence implements Comparable<ReminderOccurrence> {
  final String id;
  final String reminderId;
  final int notificationId;
  final DateTime scheduledDateTime;
  final String timeZone;
  final NotificationScheduleStatus status;
  final DateTime? deliveredAt;
  final DateTime? actionTakenAt;

  const ReminderOccurrence({
    required this.id,
    required this.reminderId,
    required this.notificationId,
    required this.scheduledDateTime,
    required this.timeZone,
    this.status = NotificationScheduleStatus.pending,
    this.deliveredAt,
    this.actionTakenAt,
  });

  /// Builds a deterministic occurrence ID from reminder ID and target time.
  static String buildOccurrenceId(String reminderId, DateTime scheduledTime) {
    return '${reminderId}_${scheduledTime.toIso8601String()}';
  }

  /// Derives a stable 31-bit positive integer notification ID (1 .. 899,999) from occurrence string.
  /// Reserves IDs 900,000+ for system diagnostics and appointments.
  static int deriveNotificationId(String occurrenceId) {
    var hash = 0x811c9dc5;
    for (var i = 0; i < occurrenceId.length; i++) {
      hash ^= occurrenceId.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    // Constrain to positive range 1 .. 899,999
    return (hash % 899998) + 1;
  }

  ReminderOccurrence copyWith({
    String? id,
    String? reminderId,
    int? notificationId,
    DateTime? scheduledDateTime,
    String? timeZone,
    NotificationScheduleStatus? status,
    DateTime? deliveredAt,
    DateTime? actionTakenAt,
  }) {
    return ReminderOccurrence(
      id: id ?? this.id,
      reminderId: reminderId ?? this.reminderId,
      notificationId: notificationId ?? this.notificationId,
      scheduledDateTime: scheduledDateTime ?? this.scheduledDateTime,
      timeZone: timeZone ?? this.timeZone,
      status: status ?? this.status,
      deliveredAt: deliveredAt ?? this.deliveredAt,
      actionTakenAt: actionTakenAt ?? this.actionTakenAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'reminder_id': reminderId,
      'notification_id': notificationId,
      'scheduled_date_time': scheduledDateTime.toIso8601String(),
      'timezone': timeZone,
      'status': status.name,
      'delivered_at': deliveredAt?.toIso8601String(),
      'action_taken_at': actionTakenAt?.toIso8601String(),
    };
  }

  factory ReminderOccurrence.fromMap(Map<String, dynamic> map) {
    NotificationScheduleStatus parsedStatus = NotificationScheduleStatus.pending;
    if (map['status'] != null) {
      final name = map['status'].toString().toLowerCase();
      parsedStatus = NotificationScheduleStatus.values.firstWhere(
        (s) => s.name.toLowerCase() == name,
        orElse: () => NotificationScheduleStatus.pending,
      );
    }

    return ReminderOccurrence(
      id: map['id']?.toString() ?? '',
      reminderId: map['reminder_id']?.toString() ?? '',
      notificationId: (map['notification_id'] as num?)?.toInt() ?? 0,
      scheduledDateTime: DateTime.tryParse(map['scheduled_date_time']?.toString() ?? '') ??
          DateTime.now(),
      timeZone: map['timezone']?.toString() ?? 'UTC',
      status: parsedStatus,
      deliveredAt: map['delivered_at'] != null
          ? DateTime.tryParse(map['delivered_at'].toString())
          : null,
      actionTakenAt: map['action_taken_at'] != null
          ? DateTime.tryParse(map['action_taken_at'].toString())
          : null,
    );
  }

  @override
  int compareTo(ReminderOccurrence other) {
    return scheduledDateTime.compareTo(other.scheduledDateTime);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderOccurrence &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          reminderId == other.reminderId &&
          notificationId == other.notificationId &&
          scheduledDateTime == other.scheduledDateTime &&
          status == other.status;

  @override
  int get hashCode =>
      id.hashCode ^
      reminderId.hashCode ^
      notificationId.hashCode ^
      scheduledDateTime.hashCode ^
      status.hashCode;
}
