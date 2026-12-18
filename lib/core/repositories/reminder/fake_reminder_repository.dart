import '../../models/reminder/reminder_definition.dart';
import '../../models/reminder/reminder_schedule.dart';
import 'reminder_repository.dart';

/// In-memory fake implementation of [ReminderRepository] for unit tests and simulated environments.
class FakeReminderRepository implements ReminderRepository {
  final Map<String, ReminderDefinition> _reminders = {};
  final Map<String, ReminderSchedule> _schedules = {};

  bool shouldThrowOnSave = false;

  Map<String, ReminderDefinition> get reminders => Map.unmodifiable(_reminders);
  Map<String, ReminderSchedule> get schedules => Map.unmodifiable(_schedules);

  @override
  Future<List<ReminderDefinition>> getAllReminders({
    String? subjectId,
    bool? enabledOnly,
  }) async {
    var list = _reminders.values.toList();
    if (subjectId != null && subjectId.isNotEmpty) {
      list = list.where((r) => r.subjectId == subjectId).toList();
    }
    if (enabledOnly == true) {
      list = list.where((r) => r.isEnabled).toList();
    }
    return list;
  }

  @override
  Future<ReminderDefinition?> getReminderById(String id) async {
    return _reminders[id];
  }

  @override
  Future<void> saveReminder(ReminderDefinition reminder) async {
    if (shouldThrowOnSave) {
      throw StateError('Simulated database save failure.');
    }
    _reminders[reminder.id] = reminder;
  }

  @override
  Future<void> deleteReminder(String id) async {
    _reminders.remove(id);
    _schedules.remove(id);
  }

  @override
  Future<ReminderSchedule?> getSchedule(String reminderId) async {
    return _schedules[reminderId];
  }

  @override
  Future<void> saveSchedule(ReminderSchedule schedule) async {
    if (shouldThrowOnSave) {
      throw StateError('Simulated database schedule save failure.');
    }
    _schedules[schedule.reminderId] = schedule;
  }

  @override
  Future<void> deleteSchedule(String reminderId) async {
    _schedules.remove(reminderId);
  }

  @override
  Future<List<ReminderSchedule>> getAllSchedules() async {
    return _schedules.values.toList();
  }

  @override
  Future<void> clearAll() async {
    _reminders.clear();
    _schedules.clear();
  }
}
