import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../errors/failures.dart';
import '../../utils/result.dart';
import 'notification_channel_config.dart';
import 'notification_permission_manager.dart';

/// Abstract contract for the application-wide notification service.
abstract class NotificationService {
  /// Whether the native notification plugin and timezone data have initialized successfully.
  bool get isInitialized;

  /// Holds error details if initialization failed, otherwise null.
  String? get initializationError;

  /// The active IANA timezone identifier (e.g. 'America/New_York', 'Asia/Kolkata').
  String? get localTimeZone;

  /// Permission manager handling Android and iOS notification permissions.
  NotificationPermissionManager get permissionManager;

  /// The underlying initialized local notifications plugin, if available.
  FlutterLocalNotificationsPlugin? get plugin;

  /// Initializes the local notification plugin, creates channels, and configures timezone.
  /// This operation is idempotent; multiple calls do not cause duplicate registrations.
  Future<Result<bool>> initialize();

  /// Schedules a development-only diagnostic notification in the near future (default 10s).
  Future<Result<bool>> scheduleDiagnosticNotification({
    Duration delay = const Duration(seconds: 10),
    String? title,
    String? body,
  });

  /// Cancels any scheduled or active diagnostic notification.
  Future<Result<bool>> cancelDiagnosticNotification();
}

/// Production implementation of [NotificationService] bridging Flutter and native OS engines.
class NativeNotificationService implements NotificationService {
  static const int diagnosticNotificationId = 999001;
  static const String diagnosticPayload = '{"type":"diagnostic_test"}';

  static NativeNotificationService? _instance;
  static NativeNotificationService get instance =>
      _instance ??= NativeNotificationService();

  @visibleForTesting
  static void setMockInstance(NativeNotificationService? mockInstance) {
    _instance = mockInstance;
  }

  final FlutterLocalNotificationsPlugin _plugin;
  final NotificationPermissionManager _permissionManager;
  final Future<String> Function()? _timeZoneResolver;

  bool _isInitialized = false;
  String? _initializationError;
  String? _localTimeZone;

  NativeNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    NotificationPermissionManager? permissionManager,
    Future<String> Function()? timeZoneResolver,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _timeZoneResolver = timeZoneResolver,
        _permissionManager = permissionManager ??
            LocalNotificationPermissionManager(
              plugin: plugin ?? FlutterLocalNotificationsPlugin(),
            );

  @override
  bool get isInitialized => _isInitialized;

  @override
  String? get initializationError => _initializationError;

  @override
  String? get localTimeZone => _localTimeZone;

  @override
  NotificationPermissionManager get permissionManager => _permissionManager;

  @override
  FlutterLocalNotificationsPlugin get plugin => _plugin;

  @override
  Future<Result<bool>> initialize() async {
    // Idempotent safeguard: prevent redundant re-initialization
    if (_isInitialized) {
      return const Result.success(true);
    }

    try {
      // 1. Initialize timezone database
      await _initializeTimeZones();

      // 2. Configure platform-specific initialization settings
      const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
        defaultPresentAlert: true,
        defaultPresentSound: true,
        defaultPresentBadge: true,
      );

      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
      );

      final initialized = await _plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: _onNotificationTapped,
      );

      if (initialized != true && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        _initializationError = 'Plugin initialize returned false from platform layer.';
        debugPrint('[NativeNotificationService] $_initializationError');
      }

      // 3. Create Android notification channels
      if (!kIsWeb && Platform.isAndroid) {
        final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        if (androidPlugin != null) {
          for (final channel in NotificationChannelConfig.allChannels) {
            await androidPlugin.createNotificationChannel(channel);
          }
        }
      }

      _isInitialized = true;
      _initializationError = null;
      debugPrint(
        '[NativeNotificationService] Initialized successfully. TimeZone: $_localTimeZone',
      );
      return const Result.success(true);
    } catch (e, stack) {
      _isInitialized = false;
      _initializationError = e.toString();
      debugPrint('[NativeNotificationService] Initialization error: $e\n$stack');
      return Result.failure(
        ServerFailure(
          message: 'Failed to initialize notification engine: $e',
        ),
      );
    }
  }

  @visibleForTesting
  Future<void> initializeTimeZonesForTesting() => _initializeTimeZones();

  Future<void> _initializeTimeZones() async {
    try {
      tz_data.initializeTimeZones();

      String timeZoneName;
      final resolver = _timeZoneResolver;
      if (resolver != null) {
        timeZoneName = await resolver();
      } else if (!kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
        timeZoneName = await FlutterTimezone.getLocalTimezone();
      } else {
        timeZoneName = 'UTC';
      }

      try {
        final location = tz.getLocation(timeZoneName);
        tz.setLocalLocation(location);
        _localTimeZone = timeZoneName;
      } catch (locErr) {
        debugPrint(
          '[NativeNotificationService] Could not find location for "$timeZoneName", falling back to UTC: $locErr',
        );
        tz.setLocalLocation(tz.getLocation('UTC'));
        _localTimeZone = 'UTC';
      }
    } catch (e) {
      debugPrint('[NativeNotificationService] Timezone init failed, fallback UTC: $e');
      tz.setLocalLocation(tz.getLocation('UTC'));
      _localTimeZone = 'UTC';
    }
  }

  void _onNotificationTapped(NotificationResponse response) {
    debugPrint(
      '[NativeNotificationService] Notification tapped: id=${response.id}, actionId=${response.actionId}, payload=${response.payload}',
    );
    if (response.payload == diagnosticPayload) {
      debugPrint('[NativeNotificationService] Diagnostic notification opened by user.');
    }
  }

  @override
  Future<Result<bool>> scheduleDiagnosticNotification({
    Duration delay = const Duration(seconds: 10),
    String? title,
    String? body,
  }) async {
    if (!_isInitialized) {
      final initResult = await initialize();
      if (initResult.isFailure) {
        return initResult;
      }
    }

    try {
      final scheduledDate = tz.TZDateTime.now(tz.local).add(delay);

      const androidDetails = AndroidNotificationDetails(
        NotificationChannelConfig.diagnosticChannelId,
        'System Diagnostics',
        channelDescription:
            'Internal test notifications for verifying system delivery',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      );

      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: false,
        presentSound: true,
      );

      const details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
      );

      await _plugin.zonedSchedule(
        diagnosticNotificationId,
        title ?? 'NuroVed Diagnostic Test',
        body ??
            'Notification engine is operating normally. Scheduled for ${delay.inSeconds}s.',
        scheduledDate,
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        payload: diagnosticPayload,
      );

      debugPrint(
        '[NativeNotificationService] Diagnostic notification scheduled for $scheduledDate',
      );
      return const Result.success(true);
    } catch (e) {
      debugPrint('[NativeNotificationService] Failed to schedule diagnostic: $e');
      return Result.failure(
        ServerFailure(
          message: 'Failed to schedule diagnostic notification: $e',
        ),
      );
    }
  }

  @override
  Future<Result<bool>> cancelDiagnosticNotification() async {
    try {
      await _plugin.cancel(diagnosticNotificationId);
      debugPrint('[NativeNotificationService] Diagnostic notification cancelled.');
      return const Result.success(true);
    } catch (e) {
      return Result.failure(
        ServerFailure(
          message: 'Failed to cancel diagnostic notification: $e',
        ),
      );
    }
  }
}
