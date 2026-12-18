import 'package:flutter/foundation.dart';

/// Represents a local wall-clock time (hour and minute) decoupled from any single date or UTC offset.
///
/// This model is essential for healthcare adherence schedules because medications scheduled at
/// 08:00 AM must reliably fire at 08:00 AM local time even across Daylight Saving Time transitions.
@immutable
class WallClockTime implements Comparable<WallClockTime> {
  final int hour;
  final int minute;

  const WallClockTime({
    required this.hour,
    required this.minute,
  })  : assert(hour >= 0 && hour <= 23, 'Hour must be between 0 and 23'),
        assert(minute >= 0 && minute <= 59, 'Minute must be between 0 and 59');

  /// Creates a [WallClockTime] from a 24-hour string (e.g. "08:30" or "8:30").
  factory WallClockTime.parse(String timeStr) {
    final parts = timeStr.trim().split(':');
    if (parts.length != 2) {
      throw FormatException('Invalid time format, expected HH:mm: $timeStr');
    }
    final h = int.parse(parts[0]);
    final m = int.parse(parts[1]);
    return WallClockTime(hour: h, minute: m);
  }

  /// Formatted 24-hour string: "08:00".
  String to24HourString() {
    return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
  }

  /// Formatted 12-hour string: "8:00 AM" or "08:00 PM".
  String to12HourString({bool padHour = false}) {
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
    final hStr = padHour ? displayHour.toString().padLeft(2, '0') : displayHour.toString();
    final mStr = minute.toString().padLeft(2, '0');
    return '$hStr:$mStr $period';
  }

  Map<String, dynamic> toMap() {
    return {
      'hour': hour,
      'minute': minute,
    };
  }

  factory WallClockTime.fromMap(Map<String, dynamic> map) {
    return WallClockTime(
      hour: (map['hour'] as num).toInt(),
      minute: (map['minute'] as num).toInt(),
    );
  }

  @override
  int compareTo(WallClockTime other) {
    if (hour != other.hour) return hour.compareTo(other.hour);
    return minute.compareTo(other.minute);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WallClockTime &&
          runtimeType == other.runtimeType &&
          hour == other.hour &&
          minute == other.minute;

  @override
  int get hashCode => hour.hashCode ^ minute.hashCode;

  @override
  String toString() => to24HourString();
}
