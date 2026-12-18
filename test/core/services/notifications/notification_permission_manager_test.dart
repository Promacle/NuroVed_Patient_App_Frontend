import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/notification_scheduler.dart';
import 'package:nuroved_patient/core/services/notifications/fake_notification_service.dart';
import 'package:nuroved_patient/core/services/notifications/notification_permission_manager.dart';

void main() {
  group('NotificationPermissionManager Tests', () {
    late FakeNotificationPermissionManager permissionManager;

    setUp(() {
      permissionManager = FakeNotificationPermissionManager();
    });

    test('default permission status is granted and exact alarms supported', () async {
      expect(
        await permissionManager.getPermissionStatus(),
        NotificationPermissionStatus.granted,
      );
      expect(await permissionManager.canScheduleExactAlarms(), isTrue);
      expect(await permissionManager.isAlertDeliveryAvailable, isTrue);
    });

    test('handles denied permission state cleanly', () async {
      permissionManager.permissionStatus = NotificationPermissionStatus.denied;

      final status = await permissionManager.getPermissionStatus();
      expect(status, NotificationPermissionStatus.denied);
      expect(await permissionManager.isAlertDeliveryAvailable, isFalse);

      final explanation = permissionManager.getPermissionExplanation(status);
      expect(explanation, contains('Notification alerts are disabled'));
      expect(explanation, contains('routines remain active in the app'));
    });

    test('handles unsupported permission state', () async {
      permissionManager.permissionStatus = NotificationPermissionStatus.unsupported;

      final status = await permissionManager.getPermissionStatus();
      expect(status, NotificationPermissionStatus.unsupported);
      expect(await permissionManager.isAlertDeliveryAvailable, isFalse);

      final explanation = permissionManager.getPermissionExplanation(status);
      expect(explanation, contains('routines remain active'));
    });

    test('handles exact alarm capability toggle', () async {
      permissionManager.exactAlarmsSupported = false;

      expect(await permissionManager.canScheduleExactAlarms(), isFalse);
      expect(await permissionManager.requestExactAlarmsPermission(), isFalse);

      permissionManager.exactAlarmsSupported = true;
      expect(await permissionManager.canScheduleExactAlarms(), isTrue);
      expect(await permissionManager.requestExactAlarmsPermission(), isTrue);
    });

    test('LocalNotificationPermissionManager returns appropriate guidance strings', () {
      final manager = LocalNotificationPermissionManager();

      final grantedGuidance =
          manager.getPermissionExplanation(NotificationPermissionStatus.granted);
      expect(grantedGuidance, contains('active'));

      final deniedGuidance =
          manager.getPermissionExplanation(NotificationPermissionStatus.denied);
      expect(deniedGuidance, contains('external lock-screen banners and sound alarms will not fire'));
      expect(deniedGuidance, contains('Your reminders and routines remain active in the app'));

      final permDeniedGuidance =
          manager.getPermissionExplanation(NotificationPermissionStatus.permanentlyDenied);
      expect(permDeniedGuidance, contains('system settings'));

      final unsupportedGuidance =
          manager.getPermissionExplanation(NotificationPermissionStatus.unsupported);
      expect(unsupportedGuidance, contains('not supported on this platform'));
    });
  });
}
