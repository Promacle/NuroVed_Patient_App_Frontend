import '../../models/reminder/reminder_definition.dart';
import '../../models/reminder/reminder_schedule.dart';

/// Abstract storage contract for persisting reminder definitions, active schedules, and occurrences.
abstract class ReminderRepository {
  /// Fetches all reminders, optionally filtered by patient [subjectId] and [enabledOnly].
  Future<List<ReminderDefinition>> getAllReminders({
    String? subjectId,
    bool? enabledOnly,
  });

  /// Fetches a specific reminder definition by [id].
  Future<ReminderDefinition?> getReminderById(String id);

  /// Saves or updates a reminder definition.
  Future<void> saveReminder(ReminderDefinition reminder);

  /// Deletes a reminder definition by [id].
  Future<void> deleteReminder(String id);

  /// Fetches the active schedule and occurrences for a specific reminder.
  Future<ReminderSchedule?> getSchedule(String reminderId);

  /// Saves or updates an active schedule.
  Future<void> saveSchedule(ReminderSchedule schedule);

  /// Deletes an active schedule by [reminderId].
  Future<void> deleteSchedule(String reminderId);

  /// Fetches all stored reminder schedules.
  Future<List<ReminderSchedule>> getAllSchedules();

  /// Clears all stored reminders and schedules (used for reset/testing).
  Future<void> clearAll();
}
