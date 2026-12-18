import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/notifications/fake_notification_service.dart';
import 'package:nuroved_patient/core/services/notifications/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  group('NotificationService Tests', () {
    late FakeNotificationService service;

    setUp(() {
      service = FakeNotificationService();
    });

    test('initial state is uninitialized with default timezone', () {
      expect(service.isInitialized, isFalse);
      expect(service.initializationError, isNull);
      expect(service.localTimeZone, 'Asia/Kolkata');
      expect(service.scheduledNotifications.isEmpty, isTrue);
    });

    test('initialize succeeds and sets isInitialized to true', () async {
      final res = await service.initialize();
      expect(res.isSuccess, isTrue);
      expect(service.isInitialized, isTrue);
      expect(service.initializationError, isNull);
      expect(service.initializeCallCount, 1);
    });

    test('repeated initialize call is idempotent and does not re-register', () async {
      final first = await service.initialize();
      expect(first.isSuccess, isTrue);
      expect(service.initializeCallCount, 1);

      final second = await service.initialize();
      expect(second.isSuccess, isTrue);
      expect(service.initializeCallCount, 2);
      expect(service.isInitialized, isTrue);
    });

    test('initialization failure exposes clear error state', () async {
      service.shouldFailInitialization = true;

      final res = await service.initialize();
      expect(res.isFailure, isTrue);
      expect(service.isInitialized, isFalse);
      expect(service.initializationError, isNotNull);
      expect(
        service.initializationError,
        contains('Simulated platform initialization failure'),
      );
    });

    test('schedules diagnostic notification successfully', () async {
      final res = await service.scheduleDiagnosticNotification(
        delay: const Duration(seconds: 10),
        title: 'Diagnostic Test',
        body: 'Pipeline verification',
      );

      expect(res.isSuccess, isTrue);
      expect(service.isInitialized, isTrue);
      expect(
        service.scheduledNotifications.containsKey(
          NativeNotificationService.diagnosticNotificationId,
        ),
        isTrue,
      );

      final scheduled =
          service.scheduledNotifications[NativeNotificationService.diagnosticNotificationId];
      expect(scheduled?['title'], 'Diagnostic Test');
      expect(scheduled?['body'], 'Pipeline verification');
      expect(scheduled?['delay'], const Duration(seconds: 10));
      expect(scheduled?['payload'], NativeNotificationService.diagnosticPayload);
    });

    test('cancels active diagnostic notification cleanly', () async {
      await service.scheduleDiagnosticNotification(
        delay: const Duration(seconds: 10),
      );
      expect(
        service.scheduledNotifications.containsKey(
          NativeNotificationService.diagnosticNotificationId,
        ),
        isTrue,
      );

      final cancelRes = await service.cancelDiagnosticNotification();
      expect(cancelRes.isSuccess, isTrue);
      expect(
        service.scheduledNotifications.containsKey(
          NativeNotificationService.diagnosticNotificationId,
        ),
        isFalse,
      );
    });

    test('scheduleDiagnosticNotification fails gracefully when error occurs', () async {
      service.shouldFailDiagnostic = true;

      final res = await service.scheduleDiagnosticNotification();
      expect(res.isFailure, isTrue);
      expect(res.failureOrNull?.message, contains('diagnostic scheduling failure'));
      expect(
        service.scheduledNotifications.containsKey(
          NativeNotificationService.diagnosticNotificationId,
        ),
        isFalse,
      );
    });
  });

  group('NativeNotificationService TimeZone Handling', () {
    test('initializes and configures resolved timezone location', () async {
      final service = NativeNotificationService(
        timeZoneResolver: () async => 'America/New_York',
      );

      await service.initializeTimeZonesForTesting();
      expect(service.localTimeZone, 'America/New_York');
      expect(tz.local.name, 'America/New_York');
    });

    test('falls back safely to UTC when timezone name is unrecognized', () async {
      final service = NativeNotificationService(
        timeZoneResolver: () async => 'NonExistent/Invalid_Zone_12345',
      );

      await service.initializeTimeZonesForTesting();
      expect(service.localTimeZone, 'UTC');
      expect(tz.local.name, 'UTC');
    });
  });
}
