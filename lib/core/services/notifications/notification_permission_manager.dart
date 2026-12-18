import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../notification_scheduler.dart';

/// Centralized interface for managing platform notification and exact alarm permissions.
abstract class NotificationPermissionManager {
  /// Checks current notification authorization status without prompting the user.
  Future<NotificationPermissionStatus> getPermissionStatus();

  /// Prompts the user for notification permissions on Android 13+ and iOS.
  Future<NotificationPermissionStatus> requestPermission();

  /// Checks whether exact alarms can be scheduled on this device (Android 12+).
  Future<bool> canScheduleExactAlarms();

  /// Requests exact alarm scheduling capability or directs user to system settings.
  Future<bool> requestExactAlarmsPermission();

  /// Returns whether external alert delivery (banners, sound) is currently permitted.
  Future<bool> get isAlertDeliveryAvailable;

  /// Provides user-facing explanation of reminder availability given the current permission state.
  String getPermissionExplanation(NotificationPermissionStatus status);
}

/// Production implementation of [NotificationPermissionManager] utilizing [FlutterLocalNotificationsPlugin].
class LocalNotificationPermissionManager implements NotificationPermissionManager {
  final FlutterLocalNotificationsPlugin _plugin;

  LocalNotificationPermissionManager({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  IOSFlutterLocalNotificationsPlugin? get _iosPlugin =>
      _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();

  @override
  Future<NotificationPermissionStatus> getPermissionStatus() async {
    if (kIsWeb) return NotificationPermissionStatus.unsupported;

    try {
      if (Platform.isAndroid) {
        final enabled = await _androidPlugin?.areNotificationsEnabled();
        if (enabled == null) return NotificationPermissionStatus.unsupported;
        return enabled
            ? NotificationPermissionStatus.granted
            : NotificationPermissionStatus.denied;
      }

      if (Platform.isIOS) {
        final settings = await _iosPlugin?.checkPermissions();
        if (settings == null) return NotificationPermissionStatus.unsupported;
        return settings.isEnabled
            ? NotificationPermissionStatus.granted
            : NotificationPermissionStatus.denied;
      }

      return NotificationPermissionStatus.unsupported;
    } catch (e) {
      debugPrint('[NotificationPermissionManager] Error checking permission: $e');
      return NotificationPermissionStatus.denied;
    }
  }

  @override
  Future<NotificationPermissionStatus> requestPermission() async {
    if (kIsWeb) return NotificationPermissionStatus.unsupported;

    try {
      if (Platform.isAndroid) {
        final granted = await _androidPlugin?.requestNotificationsPermission();
        if (granted == null) return NotificationPermissionStatus.denied;
        return granted
            ? NotificationPermissionStatus.granted
            : NotificationPermissionStatus.denied;
      }

      if (Platform.isIOS) {
        final granted = await _iosPlugin?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        if (granted == null) return NotificationPermissionStatus.denied;
        return granted
            ? NotificationPermissionStatus.granted
            : NotificationPermissionStatus.denied;
      }

      return NotificationPermissionStatus.unsupported;
    } catch (e) {
      debugPrint('[NotificationPermissionManager] Error requesting permission: $e');
      return NotificationPermissionStatus.denied;
    }
  }

  @override
  Future<bool> canScheduleExactAlarms() async {
    if (kIsWeb) return false;

    try {
      if (Platform.isAndroid) {
        return await _androidPlugin?.canScheduleExactNotifications() ?? true;
      }
      // iOS UNUserNotificationCenter schedules calendar triggers with minute precision natively.
      return true;
    } catch (e) {
      debugPrint('[NotificationPermissionManager] Error checking exact alarms: $e');
      return true;
    }
  }

  @override
  Future<bool> requestExactAlarmsPermission() async {
    if (kIsWeb) return false;

    try {
      if (Platform.isAndroid) {
        return await _androidPlugin?.requestExactAlarmsPermission() ?? false;
      }
      return true;
    } catch (e) {
      debugPrint('[NotificationPermissionManager] Error requesting exact alarm: $e');
      return false;
    }
  }

  @override
  Future<bool> get isAlertDeliveryAvailable async {
    final status = await getPermissionStatus();
    return status == NotificationPermissionStatus.granted;
  }

  @override
  String getPermissionExplanation(NotificationPermissionStatus status) {
    switch (status) {
      case NotificationPermissionStatus.granted:
        return 'Notification alerts and sounds are active.';
      case NotificationPermissionStatus.denied:
      case NotificationPermissionStatus.permanentlyDenied:
        return 'Notification alerts are disabled. Your reminders and routines remain active in the app, but external lock-screen banners and sound alarms will not fire until notifications are enabled in system settings.';
      case NotificationPermissionStatus.unsupported:
        return 'System notifications are not supported on this platform. In-app routine tracking remains active.';
    }
  }
}
