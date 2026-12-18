import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/reminder/reminder_definition.dart';
import '../../models/reminder/reminder_schedule.dart';
import 'reminder_repository.dart';

/// Production persistent implementation of [ReminderRepository] utilizing [SharedPreferences]
/// with schema versioning, corruption safety barriers, and migration hooks.
class LocalReminderRepository implements ReminderRepository {
  static const String remindersKey = 'nuroved_reminders_registry_v1';
  static const String schedulesKey = 'nuroved_reminder_schedules_v1';
  static const int currentSchemaVersion = 1;

  static LocalReminderRepository? _instance;
  static LocalReminderRepository get instance =>
      _instance ??= LocalReminderRepository();

  @visibleForTesting
  static void setMockInstance(LocalReminderRepository? mockInstance) {
    _instance = mockInstance;
  }

  final SharedPreferences? _prefsOverride;

  LocalReminderRepository({SharedPreferences? prefsOverride})
      : _prefsOverride = prefsOverride;

  Future<SharedPreferences> get _prefs async =>
      _prefsOverride ?? await SharedPreferences.getInstance();

  @override
  Future<List<ReminderDefinition>> getAllReminders({
    String? subjectId,
    bool? enabledOnly,
  }) async {
    final map = await _loadRemindersMap();
    var list = map.values.toList();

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
    final map = await _loadRemindersMap();
    return map[id];
  }

  @override
  Future<void> saveReminder(ReminderDefinition reminder) async {
    final map = await _loadRemindersMap();
    map[reminder.id] = reminder;
    await _saveRemindersMap(map);
  }

  @override
  Future<void> deleteReminder(String id) async {
    final map = await _loadRemindersMap();
    if (map.containsKey(id)) {
      map.remove(id);
      await _saveRemindersMap(map);
    }
    // Also delete associated active schedule
    await deleteSchedule(id);
  }

  @override
  Future<ReminderSchedule?> getSchedule(String reminderId) async {
    final map = await _loadSchedulesMap();
    return map[reminderId];
  }

  @override
  Future<void> saveSchedule(ReminderSchedule schedule) async {
    final map = await _loadSchedulesMap();
    map[schedule.reminderId] = schedule;
    await _saveSchedulesMap(map);
  }

  @override
  Future<void> deleteSchedule(String reminderId) async {
    final map = await _loadSchedulesMap();
    if (map.containsKey(reminderId)) {
      map.remove(reminderId);
      await _saveSchedulesMap(map);
    }
  }

  @override
  Future<List<ReminderSchedule>> getAllSchedules() async {
    final map = await _loadSchedulesMap();
    return map.values.toList();
  }

  @override
  Future<void> clearAll() async {
    final prefs = await _prefs;
    await prefs.remove(remindersKey);
    await prefs.remove(schedulesKey);
  }

  // ---------------------------------------------------------------------------
  // Internal Persistence & Migration Helpers
  // ---------------------------------------------------------------------------

  Future<Map<String, ReminderDefinition>> _loadRemindersMap() async {
    try {
      final prefs = await _prefs;
      final raw = prefs.getString(remindersKey);
      if (raw == null || raw.trim().isEmpty) {
        return {};
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        debugPrint('[LocalReminderRepository] Unexpected root format for reminders registry.');
        return {};
      }

      final storedVersion = (decoded['schema_version'] as num?)?.toInt() ?? 0;
      final migratedData = _migrateRemindersIfNeeded(storedVersion, decoded);

      final rawReminders = migratedData['reminders'];
      if (rawReminders is! Map) {
        debugPrint('[LocalReminderRepository] Non-map reminders payload, resetting to empty.');
        return {};
      }
      final rawMap = Map<String, dynamic>.from(rawReminders);
      final resultMap = <String, ReminderDefinition>{};

      for (final entry in rawMap.entries) {
        try {
          if (entry.value is Map) {
            final reminder = ReminderDefinition.fromMap(
              Map<String, dynamic>.from(entry.value as Map),
            );
            resultMap[entry.key] = reminder;
          }
        } catch (itemErr) {
          debugPrint('[LocalReminderRepository] Skipping corrupted reminder "${entry.key}": $itemErr');
        }
      }

      return resultMap;
    } catch (e, st) {
      debugPrint('[LocalReminderRepository] Error loading reminders registry: $e\n$st');
      return {};
    }
  }

  Future<void> _saveRemindersMap(Map<String, ReminderDefinition> map) async {
    final prefs = await _prefs;
    final serializedReminders = <String, dynamic>{};
    for (final entry in map.entries) {
      serializedReminders[entry.key] = entry.value.toMap();
    }

    final envelope = {
      'schema_version': currentSchemaVersion,
      'updated_at': DateTime.now().toIso8601String(),
      'reminders': serializedReminders,
    };

    await prefs.setString(remindersKey, jsonEncode(envelope));
  }

  Future<Map<String, ReminderSchedule>> _loadSchedulesMap() async {
    try {
      final prefs = await _prefs;
      final raw = prefs.getString(schedulesKey);
      if (raw == null || raw.trim().isEmpty) {
        return {};
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return {};
      }

      final rawSchedules = decoded['schedules'];
      if (rawSchedules is! Map) {
        return {};
      }
      final rawMap = Map<String, dynamic>.from(rawSchedules);
      final resultMap = <String, ReminderSchedule>{};

      for (final entry in rawMap.entries) {
        try {
          if (entry.value is Map) {
            final schedule = ReminderSchedule.fromMap(
              Map<String, dynamic>.from(entry.value as Map),
            );
            resultMap[entry.key] = schedule;
          }
        } catch (itemErr) {
          debugPrint('[LocalReminderRepository] Skipping corrupted schedule "${entry.key}": $itemErr');
        }
      }

      return resultMap;
    } catch (e) {
      debugPrint('[LocalReminderRepository] Error loading schedules: $e');
      return {};
    }
  }

  Future<void> _saveSchedulesMap(Map<String, ReminderSchedule> map) async {
    final prefs = await _prefs;
    final serialized = <String, dynamic>{};
    for (final entry in map.entries) {
      serialized[entry.key] = entry.value.toMap();
    }

    final envelope = {
      'schema_version': currentSchemaVersion,
      'updated_at': DateTime.now().toIso8601String(),
      'schedules': serialized,
    };

    await prefs.setString(schedulesKey, jsonEncode(envelope));
  }

  Map<String, dynamic> _migrateRemindersIfNeeded(
    int storedVersion,
    Map<String, dynamic> raw,
  ) {
    if (storedVersion >= currentSchemaVersion) {
      return raw;
    }

    debugPrint(
      '[LocalReminderRepository] Migrating reminder schema from v$storedVersion to v$currentSchemaVersion',
    );

    // Migration logic for future versions can be appended here
    raw['schema_version'] = currentSchemaVersion;
    return raw;
  }
}
