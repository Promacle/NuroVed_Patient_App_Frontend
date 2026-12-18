import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../models/reminder/notification_schedule_status.dart';
import '../../models/reminder/reminder_definition.dart';
import '../../models/reminder/reminder_occurrence.dart';
import '../../models/reminder/reminder_schedule.dart';
import '../../repositories/reminder/local_reminder_repository.dart';
import '../../repositories/reminder/reminder_repository.dart';
import '../notifications/notification_channel_config.dart';
import '../notifications/notification_service.dart';
import 'recurrence_engine.dart';

/// Coordinates persistent reminder schedules with the native OS notification engine
/// using a dynamic rolling horizon to prevent exceeding iOS and Android notification limits.
class ReminderSchedulingCoordinator {
  static ReminderSchedulingCoordinator? _instance;
  static ReminderSchedulingCoordinator get instance =>
      _instance ??= ReminderSchedulingCoordinator(
        repository: LocalReminderRepository.instance,
        notificationService: NativeNotificationService.instance,
      );

  @visibleForTesting
  static void setMockInstance(ReminderSchedulingCoordinator? mockInstance) {
    _instance = mockInstance;
  }

  final ReminderRepository _repository;
  final NotificationService _notificationService;
  final RecurrenceEngine _recurrenceEngine;
  final FlutterLocalNotificationsPlugin _plugin;
  final Future<void> Function(
    ReminderDefinition reminder,
    ReminderOccurrence occurrence,
    bool exact,
  )? _nativeScheduler;
  final Future<void> Function(int notificationId)? _nativeCanceller;

  final int maxNotificationCapacity;
  final int reservedCapacity;

  ReminderSchedulingCoordinator({
    required ReminderRepository repository,
    required NotificationService notificationService,
    RecurrenceEngine recurrenceEngine = const RecurrenceEngine(),
    FlutterLocalNotificationsPlugin? plugin,
    Future<void> Function(
      ReminderDefinition reminder,
      ReminderOccurrence occurrence,
      bool exact,
    )? nativeScheduler,
    Future<void> Function(int notificationId)? nativeCanceller,
    int? maxNotificationCapacity,
    this.reservedCapacity = 14,
  })  : _repository = repository,
        _notificationService = notificationService,
        _recurrenceEngine = recurrenceEngine,
        _plugin = plugin ?? notificationService.plugin ?? FlutterLocalNotificationsPlugin(),
        _nativeScheduler = nativeScheduler,
        _nativeCanceller = nativeCanceller,
        maxNotificationCapacity = maxNotificationCapacity ??
            (!kIsWeb && Platform.isIOS ? 64 : 128);

  ReminderRepository get repository => _repository;
  NotificationService get notificationService => _notificationService;

  /// Available notification slot budget for routine/medicine occurrences.
  int get availableNotificationBudget =>
      (maxNotificationCapacity - reservedCapacity).clamp(1, maxNotificationCapacity);

  /// Calculates a dynamic rolling horizon in days based on the active patient dose load.
  ///
  /// Guarantees the forward scheduling window never exhausts the native notification budget.
  int calculateDynamicHorizonDays(List<ReminderDefinition> activeReminders) {
    var dailyDoses = 0;
    for (final reminder in activeReminders) {
      if (!reminder.isEnabled) continue;
      dailyDoses += reminder.recurrence.timesOfDay.length;
    }

    if (dailyDoses <= 0) {
      return 30; // Max default horizon when no active daily doses
    }

    // Dynamic horizon: available slots divided by total daily doses
    final calculatedDays = (availableNotificationBudget / dailyDoses).floor();
    return calculatedDays.clamp(2, 30);
  }

  /// Handles creating or updating a reminder: persists the definition, computes upcoming occurrences
  /// within the dynamic horizon, cancels old slots, and registers new native alarms.
  Future<void> onReminderSaved(ReminderDefinition reminder) async {
    // 1. Save master definition
    await _repository.saveReminder(reminder);

    if (!reminder.isEnabled) {
      await onReminderDisabled(reminder.id);
      return;
    }

    // 2. Perform replenishment across all active reminders
    await replenishRollingHorizon();
  }

  /// Disables a reminder: cancels active native notifications and updates status in storage.
  Future<void> onReminderDisabled(String reminderId) async {
    final existingSchedule = await _repository.getSchedule(reminderId);
    if (existingSchedule != null) {
      for (final occ in existingSchedule.activeOccurrences) {
        if (occ.status == NotificationScheduleStatus.scheduled) {
          await _cancelNativeNotification(occ.notificationId);
        }
      }
      await _repository.saveSchedule(
        existingSchedule.copyWith(
          activeOccurrences: existingSchedule.activeOccurrences
              .map((o) => o.copyWith(status: NotificationScheduleStatus.cancelled))
              .toList(),
        ),
      );
    }
  }

  /// Deletes a reminder: cancels native notifications and removes all records from repository.
  Future<void> onReminderDeleted(String reminderId) async {
    final existingSchedule = await _repository.getSchedule(reminderId);
    if (existingSchedule != null) {
      for (final occ in existingSchedule.activeOccurrences) {
        if (occ.status == NotificationScheduleStatus.scheduled) {
          await _cancelNativeNotification(occ.notificationId);
        }
      }
    }
    await _repository.deleteReminder(reminderId);
  }

  /// Reconciles persistent reminders and replenishes the rolling horizon.
  /// Should be called on app launch, return from background, and reminder mutations.
  Future<void> replenishRollingHorizon() async {
    final allReminders = await _repository.getAllReminders(enabledOnly: true);
    if (allReminders.isEmpty) {
      return;
    }

    final horizonDays = calculateDynamicHorizonDays(allReminders);
    final now = DateTime.now();
    final horizonEnd = now.add(Duration(days: horizonDays));

    // Permission and exact alarm checks
    final hasPermission =
        await _notificationService.permissionManager.isAlertDeliveryAvailable;
    final canExact =
        await _notificationService.permissionManager.canScheduleExactAlarms();

    final allNewOccurrences = <ReminderOccurrence>[];

    for (final reminder in allReminders) {
      final loc = _resolveLocation(reminder.timeZone);
      final tzFrom = tz.TZDateTime.from(now, loc);
      final tzTo = tz.TZDateTime.from(horizonEnd, loc);

      final dates = _recurrenceEngine.calculateOccurrences(
        reminder: reminder,
        from: tzFrom,
        to: tzTo,
      );

      final occurrences = dates.map((d) {
        final occId = ReminderOccurrence.buildOccurrenceId(reminder.id, d);
        final notifId = ReminderOccurrence.deriveNotificationId(occId);
        return ReminderOccurrence(
          id: occId,
          reminderId: reminder.id,
          notificationId: notifId,
          scheduledDateTime: d,
          timeZone: reminder.timeZone,
          status: hasPermission
              ? NotificationScheduleStatus.scheduled
              : NotificationScheduleStatus.permissionDenied,
        );
      }).toList();

      allNewOccurrences.addAll(occurrences);
    }

    // Sort all occurrences globally chronologically
    allNewOccurrences.sort((a, b) => a.scheduledDateTime.compareTo(b.scheduledDateTime));

    // Apply strict capacity budget
    final cappedOccurrences = allNewOccurrences.take(availableNotificationBudget).toList();

    // Group capped occurrences by reminderId and persist schedules
    final occurrencesByReminder = <String, List<ReminderOccurrence>>{};
    for (final occ in cappedOccurrences) {
      occurrencesByReminder.putIfAbsent(occ.reminderId, () => []).add(occ);
    }

    for (final reminder in allReminders) {
      final reminderOccurrences = occurrencesByReminder[reminder.id] ?? [];
      final oldSchedule = await _repository.getSchedule(reminder.id);

      // Cancel old native notifications not present in new list
      if (oldSchedule != null) {
        final newNotifIds = reminderOccurrences.map((o) => o.notificationId).toSet();
        for (final oldOcc in oldSchedule.activeOccurrences) {
          if (!newNotifIds.contains(oldOcc.notificationId)) {
            await _cancelNativeNotification(oldOcc.notificationId);
          }
        }
      }

      // Schedule new occurrences with native plugin if permission is available
      if (hasPermission) {
        for (final occ in reminderOccurrences) {
          await _scheduleNativeNotification(
            reminder: reminder,
            occurrence: occ,
            exact: canExact,
          );
        }
      }

      // Update schedule record
      await _repository.saveSchedule(
        ReminderSchedule(
          reminderId: reminder.id,
          activeOccurrences: reminderOccurrences,
          lastScheduledAt: now,
          horizonEndDate: horizonEnd,
        ),
      );
    }
  }

  Future<void> _scheduleNativeNotification({
    required ReminderDefinition reminder,
    required ReminderOccurrence occurrence,
    required bool exact,
  }) async {
    try {
      final scheduler = _nativeScheduler;
      if (scheduler != null) {
        await scheduler(reminder, occurrence, exact);
        return;
      }

      final loc = _resolveLocation(occurrence.timeZone);
      final tzScheduled = tz.TZDateTime.from(occurrence.scheduledDateTime, loc);

      final channelId = _resolveChannelId(reminder.type);

      final androidDetails = AndroidNotificationDetails(
        channelId,
        _resolveChannelName(channelId),
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      );

      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentSound: true,
        presentBadge: true,
      );

      final details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
      );

      final payload = jsonEncode({
        'reminder_id': reminder.id,
        'occurrence_id': occurrence.id,
        'reference_id': reminder.referenceId,
        'subject_id': reminder.subjectId,
        'type': reminder.type.name,
      });

      await _plugin.zonedSchedule(
        occurrence.notificationId,
        reminder.title,
        reminder.body,
        tzScheduled,
        details,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: payload,
      );
    } catch (e) {
      debugPrint('[ReminderSchedulingCoordinator] Failed to schedule notification: $e');
    }
  }

  Future<void> _cancelNativeNotification(int notificationId) async {
    try {
      final canceller = _nativeCanceller;
      if (canceller != null) {
        await canceller(notificationId);
        return;
      }
      await _plugin.cancel(notificationId);
    } catch (e) {
      debugPrint('[ReminderSchedulingCoordinator] Failed to cancel notification: $e');
    }
  }

  String _resolveChannelId(ReminderType type) {
    switch (type) {
      case ReminderType.medicine:
        return NotificationChannelConfig.medicationChannelId;
      case ReminderType.meal:
      case ReminderType.routine:
        return NotificationChannelConfig.routineChannelId;
      case ReminderType.appointment:
        return NotificationChannelConfig.clinicalChannelId;
      case ReminderType.custom:
        return NotificationChannelConfig.medicationChannelId;
    }
  }

  String _resolveChannelName(String channelId) {
    switch (channelId) {
      case NotificationChannelConfig.medicationChannelId:
        return 'Medication Reminders';
      case NotificationChannelConfig.routineChannelId:
        return 'Daily Health Routines';
      case NotificationChannelConfig.clinicalChannelId:
        return 'Clinical Follow-ups & Appointments';
      default:
        return 'Health Reminders';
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
