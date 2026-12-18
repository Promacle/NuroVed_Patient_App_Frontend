import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';

import '../errors/failures.dart';
import '../models/reminder/recurrence_rule.dart';
import '../models/reminder/reminder_definition.dart';
import '../models/reminder/wall_clock_time.dart';
import '../repositories/reminder/local_reminder_repository.dart';
import '../repositories/reminder/reminder_repository.dart';
import '../utils/result.dart';
import 'notification_scheduler.dart';
import 'notifications/notification_service.dart';
import 'reminder/reminder_scheduling_coordinator.dart';

/// Production native implementation of [NotificationScheduler] connecting application routine
/// workflows to the persistent [ReminderSchedulingCoordinator] and [NotificationService].
class ProductionNotificationScheduler implements NotificationScheduler {
  static ProductionNotificationScheduler? _instance;
  static ProductionNotificationScheduler get instance =>
      _instance ??= ProductionNotificationScheduler(
        coordinator: ReminderSchedulingCoordinator.instance,
        notificationService: NativeNotificationService.instance,
        repository: LocalReminderRepository.instance,
      );

  @visibleForTesting
  static void setMockInstance(ProductionNotificationScheduler? mockInstance) {
    _instance = mockInstance;
  }

  final ReminderSchedulingCoordinator _coordinator;
  final NotificationService _notificationService;
  final ReminderRepository _repository;

  ProductionNotificationScheduler({
    required ReminderSchedulingCoordinator coordinator,
    required NotificationService notificationService,
    required ReminderRepository repository,
  })  : _coordinator = coordinator,
        _notificationService = notificationService,
        _repository = repository;

  ReminderSchedulingCoordinator get coordinator => _coordinator;
  NotificationService get notificationService => _notificationService;
  ReminderRepository get repository => _repository;

  @override
  Future<NotificationPermissionStatus> getPermissionStatus() async {
    return _notificationService.permissionManager.getPermissionStatus();
  }

  @override
  Future<NotificationPermissionStatus> requestPermission() async {
    return _notificationService.permissionManager.requestPermission();
  }

  @override
  Future<Result<bool>> scheduleReminder({
    required String id,
    required String title,
    required String body,
    required DateTime scheduledTime,
    bool exact = true,
    String? subjectId,
  }) async {
    try {
      final effectiveSubjectId = subjectId ?? 'primary_user';
      final timeZone = _notificationService.localTimeZone ?? 'UTC';

      final recurrence = RecurrenceRule.daily(
        times: [
          WallClockTime(
            hour: scheduledTime.hour,
            minute: scheduledTime.minute,
          ),
        ],
        startDate: DateTime(
          scheduledTime.year,
          scheduledTime.month,
          scheduledTime.day,
        ),
      );

      final reminder = ReminderDefinition.create(
        id: id,
        type: ReminderType.medicine,
        referenceId: id,
        subjectId: effectiveSubjectId,
        title: title,
        body: body,
        timeZone: timeZone,
        recurrence: recurrence,
        isEnabled: true,
      );

      await _coordinator.onReminderSaved(reminder);
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(
          message: 'Failed to schedule medication reminder: $e',
        ),
      );
    }
  }

  /// Schedules a medication reminder with full control over recurrence rules,
  /// dose times, subject isolation, and date constraints.
  Future<Result<bool>> scheduleMedicineReminder({
    required String id,
    required String title,
    required String body,
    required String subjectId,
    required RecurrenceRule recurrence,
    bool isEnabled = true,
    Map<String, dynamic> metadata = const {},
  }) async {
    try {
      final timeZone = _notificationService.localTimeZone ?? 'UTC';

      final reminder = ReminderDefinition.create(
        id: id,
        type: ReminderType.medicine,
        referenceId: id,
        subjectId: subjectId,
        title: title,
        body: body,
        timeZone: timeZone,
        recurrence: recurrence,
        isEnabled: isEnabled,
        metadata: metadata,
      );

      await _coordinator.onReminderSaved(reminder);
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(
          message: 'Failed to schedule medicine routine: $e',
        ),
      );
    }
  }

  /// Schedules a meal/dietary routine reminder with full control over recurrence rules,
  /// subject isolation, and date constraints.
  Future<Result<bool>> scheduleMealReminder({
    required String id,
    required String title,
    required String mealName,
    required String subjectId,
    required RecurrenceRule recurrence,
    String? mealType,
    bool isEnabled = true,
    Map<String, dynamic> metadata = const {},
  }) async {
    try {
      final timeZone = _notificationService.localTimeZone ?? 'UTC';

      final cleanTitle = 'Meal Reminder: $title';
      final cleanBody = mealName.isNotEmpty
          ? 'Time for $title: $mealName'
          : 'Time for your scheduled $title';

      final reminder = ReminderDefinition.create(
        id: id,
        type: ReminderType.meal,
        referenceId: id,
        subjectId: subjectId,
        title: cleanTitle,
        body: cleanBody,
        timeZone: timeZone,
        recurrence: recurrence,
        isEnabled: isEnabled,
        metadata: {
          ...metadata,
          'meal_type': mealType ?? 'custom',
          'meal_name': mealName,
          'routine_title': title,
        },
      );

      await _coordinator.onReminderSaved(reminder);
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(
          message: 'Failed to schedule meal routine: $e',
        ),
      );
    }
  }

  /// Schedules an appointment reminder with support for lead time offsets,
  /// custom trigger time, subject isolation, and privacy-preserving lock-screen text.
  Future<Result<List<String>>> scheduleAppointmentReminders({
    required String appointmentId,
    required String title,
    required DateTime appointmentDateTime,
    required String subjectId,
    String? doctorName,
    String? hospitalName,
    List<Duration> reminderOffsets = const [Duration(hours: 1)],
    DateTime? customReminderTime,
    bool isEnabled = true,
    Map<String, dynamic> metadata = const {},
    DateTime? now,
  }) async {
    try {
      final currentTime = now ?? DateTime.now();

      // Safeguard: do not schedule reminders for past appointments
      if (!appointmentDateTime.isAfter(currentTime)) {
        return const Result.success([]);
      }

      final timeZone = _notificationService.localTimeZone ?? 'UTC';
      final cleanTitle = 'Appointment Reminder: $title';
      final cleanBody = doctorName != null && doctorName.isNotEmpty
          ? 'Scheduled consultation with $doctorName.'
          : 'You have a scheduled medical appointment.';

      final scheduledIds = <String>[];

      // 1. Custom reminder time
      if (customReminderTime != null && customReminderTime.isAfter(currentTime)) {
        final reminderId = 'apt-$appointmentId-custom';
        final reminder = ReminderDefinition.create(
          id: reminderId,
          type: ReminderType.appointment,
          referenceId: appointmentId,
          subjectId: subjectId,
          title: cleanTitle,
          body: cleanBody,
          timeZone: timeZone,
          recurrence: RecurrenceRule.oneTime(dateTime: customReminderTime),
          isEnabled: isEnabled,
          metadata: {
            ...metadata,
            'appointment_id': appointmentId,
            'category': 'appointment',
            'offset': 'custom',
          },
        );
        await _coordinator.onReminderSaved(reminder);
        scheduledIds.add(reminderId);
      }

      // 2. Offsets (e.g. 1 day before, 1 hour before)
      for (final offset in reminderOffsets) {
        final triggerTime = appointmentDateTime.subtract(offset);
        if (triggerTime.isAfter(currentTime)) {
          final reminderId = 'apt-$appointmentId-offset-${offset.inMinutes}m';
          final reminder = ReminderDefinition.create(
            id: reminderId,
            type: ReminderType.appointment,
            referenceId: appointmentId,
            subjectId: subjectId,
            title: cleanTitle,
            body: cleanBody,
            timeZone: timeZone,
            recurrence: RecurrenceRule.oneTime(dateTime: triggerTime),
            isEnabled: isEnabled,
            metadata: {
              ...metadata,
              'appointment_id': appointmentId,
              'category': 'appointment',
              'offset_minutes': offset.inMinutes,
            },
          );
          await _coordinator.onReminderSaved(reminder);
          scheduledIds.add(reminderId);
        }
      }

      // 3. Fallback: if no offset or custom reminder was scheduled, schedule at exact appointment time if in future
      if (scheduledIds.isEmpty && appointmentDateTime.isAfter(currentTime)) {
        final reminderId = 'apt-$appointmentId-time';
        final reminder = ReminderDefinition.create(
          id: reminderId,
          type: ReminderType.appointment,
          referenceId: appointmentId,
          subjectId: subjectId,
          title: cleanTitle,
          body: cleanBody,
          timeZone: timeZone,
          recurrence: RecurrenceRule.oneTime(dateTime: appointmentDateTime),
          isEnabled: isEnabled,
          metadata: {
            ...metadata,
            'appointment_id': appointmentId,
            'category': 'appointment',
            'offset': 'exact',
          },
        );
        await _coordinator.onReminderSaved(reminder);
        scheduledIds.add(reminderId);
      }

      return Result.success(scheduledIds);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to schedule appointment reminder: $e'),
      );
    }
  }

  /// Schedules a clinical follow-up reminder with support for lead time offsets,
  /// custom trigger time, subject isolation, and privacy-preserving lock-screen text.
  Future<Result<List<String>>> scheduleFollowUpReminders({
    required String visitId,
    required String title,
    required DateTime followUpDateTime,
    required String subjectId,
    String? doctorName,
    String? hospitalName,
    List<Duration> reminderOffsets = const [Duration(hours: 1)],
    DateTime? customReminderTime,
    bool isEnabled = true,
    Map<String, dynamic> metadata = const {},
    DateTime? now,
  }) async {
    try {
      final currentTime = now ?? DateTime.now();

      // Safeguard: do not schedule reminders for past follow-up dates
      if (!followUpDateTime.isAfter(currentTime)) {
        return const Result.success([]);
      }

      final timeZone = _notificationService.localTimeZone ?? 'UTC';
      final cleanTitle = 'Follow-up Reminder: $title';
      final cleanBody = doctorName != null && doctorName.isNotEmpty
          ? 'Recommended clinical follow-up with $doctorName.'
          : 'You have a scheduled clinical follow-up.';

      final scheduledIds = <String>[];

      // 1. Custom reminder time
      if (customReminderTime != null && customReminderTime.isAfter(currentTime)) {
        final reminderId = 'fup-$visitId-custom';
        final reminder = ReminderDefinition.create(
          id: reminderId,
          type: ReminderType.appointment,
          referenceId: visitId,
          subjectId: subjectId,
          title: cleanTitle,
          body: cleanBody,
          timeZone: timeZone,
          recurrence: RecurrenceRule.oneTime(dateTime: customReminderTime),
          isEnabled: isEnabled,
          metadata: {
            ...metadata,
            'visit_id': visitId,
            'category': 'follow_up',
            'offset': 'custom',
          },
        );
        await _coordinator.onReminderSaved(reminder);
        scheduledIds.add(reminderId);
      }

      // 2. Offsets (e.g. 1 day before, 1 hour before)
      for (final offset in reminderOffsets) {
        final triggerTime = followUpDateTime.subtract(offset);
        if (triggerTime.isAfter(currentTime)) {
          final reminderId = 'fup-$visitId-offset-${offset.inMinutes}m';
          final reminder = ReminderDefinition.create(
            id: reminderId,
            type: ReminderType.appointment,
            referenceId: visitId,
            subjectId: subjectId,
            title: cleanTitle,
            body: cleanBody,
            timeZone: timeZone,
            recurrence: RecurrenceRule.oneTime(dateTime: triggerTime),
            isEnabled: isEnabled,
            metadata: {
              ...metadata,
              'visit_id': visitId,
              'category': 'follow_up',
              'offset_minutes': offset.inMinutes,
            },
          );
          await _coordinator.onReminderSaved(reminder);
          scheduledIds.add(reminderId);
        }
      }

      // 3. Fallback: if no offset or custom reminder was scheduled, schedule at exact follow-up time if in future
      if (scheduledIds.isEmpty && followUpDateTime.isAfter(currentTime)) {
        final reminderId = 'fup-$visitId-time';
        final reminder = ReminderDefinition.create(
          id: reminderId,
          type: ReminderType.appointment,
          referenceId: visitId,
          subjectId: subjectId,
          title: cleanTitle,
          body: cleanBody,
          timeZone: timeZone,
          recurrence: RecurrenceRule.oneTime(dateTime: followUpDateTime),
          isEnabled: isEnabled,
          metadata: {
            ...metadata,
            'visit_id': visitId,
            'category': 'follow_up',
            'offset': 'exact',
          },
        );
        await _coordinator.onReminderSaved(reminder);
        scheduledIds.add(reminderId);
      }

      return Result.success(scheduledIds);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to schedule follow-up reminder: $e'),
      );
    }
  }

  /// Cancels and deletes all scheduled reminders associated with an appointment or visit ID.
  Future<Result<bool>> cancelAppointmentReminders(String appointmentId) async {
    try {
      final all = await _repository.getAllReminders();
      final targets = all.where((r) =>
          r.referenceId == appointmentId ||
          r.id.startsWith('apt-$appointmentId') ||
          r.id.startsWith('fup-$appointmentId')).toList();

      for (final r in targets) {
        await _coordinator.onReminderDeleted(r.id);
      }
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to cancel appointment reminders: $e'),
      );
    }
  }

  /// Disables all scheduled reminders associated with an appointment without deleting them.
  Future<Result<bool>> disableAppointmentReminders(String appointmentId) async {
    try {
      final all = await _repository.getAllReminders();
      final targets = all.where((r) =>
          r.referenceId == appointmentId ||
          r.id.startsWith('apt-$appointmentId') ||
          r.id.startsWith('fup-$appointmentId')).toList();

      for (final r in targets) {
        await _coordinator.onReminderDisabled(r.id);
        await _repository.saveReminder(r.copyWith(isEnabled: false));
      }
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to disable appointment reminders: $e'),
      );
    }
  }

  /// Re-enables all scheduled reminders associated with an appointment.
  Future<Result<bool>> enableAppointmentReminders(String appointmentId) async {
    try {
      final all = await _repository.getAllReminders();
      final targets = all.where((r) =>
          r.referenceId == appointmentId ||
          r.id.startsWith('apt-$appointmentId') ||
          r.id.startsWith('fup-$appointmentId')).toList();

      for (final r in targets) {
        await _coordinator.onReminderSaved(r.copyWith(isEnabled: true));
      }
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to enable appointment reminders: $e'),
      );
    }
  }

  /// Disables a reminder without deleting its definition: cancels active native notifications.
  Future<Result<bool>> disableReminder(String id) async {
    try {
      final existing = await _repository.getReminderById(id);
      if (existing != null) {
        await _coordinator.onReminderDisabled(id);
        await _repository.saveReminder(existing.copyWith(isEnabled: false));
      }
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to disable reminder: $e'),
      );
    }
  }

  /// Enables a previously disabled reminder and replenishes its notifications.
  Future<Result<bool>> enableReminder(String id) async {
    try {
      final existing = await _repository.getReminderById(id);
      if (existing != null) {
        final updated = existing.copyWith(isEnabled: true);
        await _coordinator.onReminderSaved(updated);
      }
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to enable reminder: $e'),
      );
    }
  }

  @override
  Future<Result<bool>> cancelReminder(String id) async {
    try {
      await _coordinator.onReminderDeleted(id);
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to cancel reminder: $e'),
      );
    }
  }

  @override
  Future<Result<bool>> cancelAllReminders() async {
    try {
      final all = await _repository.getAllReminders();
      for (final r in all) {
        await _coordinator.onReminderDeleted(r.id);
      }
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(message: 'Failed to cancel all reminders: $e'),
      );
    }
  }

  @override
  bool get supportsExactAlarms {
    if (!kIsWeb && Platform.isIOS) return true;
    return true;
  }

  @override
  bool get supportsRebootReschedule => true;
}
