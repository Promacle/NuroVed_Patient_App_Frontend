import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Configuration for Android notification channels and iOS presentation categories.
class NotificationChannelConfig {
  NotificationChannelConfig._();

  // Channel IDs
  static const String medicationChannelId = 'nuroved_medication_channel';
  static const String routineChannelId = 'nuroved_routine_channel';
  static const String clinicalChannelId = 'nuroved_clinical_channel';
  static const String diagnosticChannelId = 'nuroved_diagnostic_channel';

  /// Android channel for high-priority medication reminders.
  static const AndroidNotificationChannel medicationChannel =
      AndroidNotificationChannel(
    medicationChannelId,
    'Medication Reminders',
    description: 'High-priority clinical medication schedules and dosage alerts',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

  /// Android channel for daily routines, meals, and hydration.
  static const AndroidNotificationChannel routineChannel =
      AndroidNotificationChannel(
    routineChannelId,
    'Daily Health Routines',
    description: 'Meal times, hydration, and general wellness schedule notifications',
    importance: Importance.defaultImportance,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

  /// Android channel for doctor appointments and visit follow-ups.
  static const AndroidNotificationChannel clinicalChannel =
      AndroidNotificationChannel(
    clinicalChannelId,
    'Clinical Follow-ups & Appointments',
    description: 'Scheduled doctor consultations, lab reports, and clinic visits',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

  /// Android channel for development-only diagnostic notifications.
  static const AndroidNotificationChannel diagnosticChannel =
      AndroidNotificationChannel(
    diagnosticChannelId,
    'System Diagnostics',
    description: 'Internal test notifications for verifying system delivery',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
    showBadge: false,
  );

  /// All application notification channels to register with Android.
  static const List<AndroidNotificationChannel> allChannels = [
    medicationChannel,
    routineChannel,
    clinicalChannel,
    diagnosticChannel,
  ];
}
