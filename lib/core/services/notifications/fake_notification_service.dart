import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../errors/failures.dart';
import '../../utils/result.dart';
import '../notification_scheduler.dart';
import 'notification_permission_manager.dart';
import 'notification_service.dart';

/// Fake in-memory permission manager for testing.
class FakeNotificationPermissionManager implements NotificationPermissionManager {
  NotificationPermissionStatus permissionStatus;
  bool exactAlarmsSupported;

  FakeNotificationPermissionManager({
    this.permissionStatus = NotificationPermissionStatus.granted,
    this.exactAlarmsSupported = true,
  });

  @override
  Future<NotificationPermissionStatus> getPermissionStatus() async {
    return permissionStatus;
  }

  @override
  Future<NotificationPermissionStatus> requestPermission() async {
    return permissionStatus;
  }

  @override
  Future<bool> canScheduleExactAlarms() async {
    return exactAlarmsSupported;
  }

  @override
  Future<bool> requestExactAlarmsPermission() async {
    return exactAlarmsSupported;
  }

  @override
  Future<bool> get isAlertDeliveryAvailable async =>
      permissionStatus == NotificationPermissionStatus.granted;

  @override
  String getPermissionExplanation(NotificationPermissionStatus status) {
    if (status == NotificationPermissionStatus.granted) {
      return 'Notification alerts and sounds are active.';
    }
    return 'Notification alerts are disabled. Your reminders and routines remain active in the app.';
  }
}

/// Fake in-memory implementation of [NotificationService] for tests and simulated environments.
class FakeNotificationService implements NotificationService {
  bool _isInitialized = false;
  String? _initializationError;
  final String? _localTimeZone;
  final FakeNotificationPermissionManager _permissionManager;

  bool shouldFailInitialization = false;
  bool shouldFailDiagnostic = false;
  int initializeCallCount = 0;

  final Map<int, Map<String, dynamic>> _scheduledNotifications = {};

  FakeNotificationService({
    FakeNotificationPermissionManager? permissionManager,
    String? initialTimeZone,
    bool initiallyInitialized = false,
  })  : _permissionManager =
            permissionManager ?? FakeNotificationPermissionManager(),
        _localTimeZone = initialTimeZone ?? 'Asia/Kolkata',
        _isInitialized = initiallyInitialized;

  @override
  bool get isInitialized => _isInitialized;

  @override
  String? get initializationError => _initializationError;

  @override
  String? get localTimeZone => _localTimeZone;

  @override
  NotificationPermissionManager get permissionManager => _permissionManager;

  @override
  FlutterLocalNotificationsPlugin? get plugin => null;

  Map<int, Map<String, dynamic>> get scheduledNotifications =>
      Map.unmodifiable(_scheduledNotifications);

  @override
  Future<Result<bool>> initialize() async {
    initializeCallCount++;
    if (_isInitialized) {
      return const Result.success(true);
    }

    if (shouldFailInitialization) {
      _isInitialized = false;
      _initializationError = 'Simulated platform initialization failure.';
      return Result.failure(
        ServerFailure(message: _initializationError!),
      );
    }

    _isInitialized = true;
    _initializationError = null;
    return const Result.success(true);
  }

  @override
  Future<Result<bool>> scheduleDiagnosticNotification({
    Duration delay = const Duration(seconds: 10),
    String? title,
    String? body,
  }) async {
    if (!_isInitialized) {
      final initResult = await initialize();
      if (initResult.isFailure) return initResult;
    }

    if (shouldFailDiagnostic) {
      return const Result.failure(
        ServerFailure(message: 'Simulated diagnostic scheduling failure.'),
      );
    }

    _scheduledNotifications[NativeNotificationService.diagnosticNotificationId] = {
      'id': NativeNotificationService.diagnosticNotificationId,
      'title': title ?? 'NuroVed Diagnostic Test',
      'body': body ?? 'Notification engine is operating normally.',
      'delay': delay,
      'payload': NativeNotificationService.diagnosticPayload,
    };

    return const Result.success(true);
  }

  @override
  Future<Result<bool>> cancelDiagnosticNotification() async {
    _scheduledNotifications.remove(NativeNotificationService.diagnosticNotificationId);
    return const Result.success(true);
  }
}
