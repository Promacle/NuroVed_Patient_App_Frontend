import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/services/notifications/notification_channel_config.dart';

void main() {
  group('NotificationChannelConfig Tests', () {
    test('defines required notification channels with appropriate clinical priorities', () {
      expect(
        NotificationChannelConfig.medicationChannelId,
        'nuroved_medication_channel',
      );
      expect(
        NotificationChannelConfig.routineChannelId,
        'nuroved_routine_channel',
      );
      expect(
        NotificationChannelConfig.clinicalChannelId,
        'nuroved_clinical_channel',
      );
      expect(
        NotificationChannelConfig.diagnosticChannelId,
        'nuroved_diagnostic_channel',
      );

      final medChannel = NotificationChannelConfig.medicationChannel;
      expect(medChannel.id, NotificationChannelConfig.medicationChannelId);
      expect(medChannel.importance, Importance.max);
      expect(medChannel.playSound, isTrue);
      expect(medChannel.enableVibration, isTrue);

      final routineChannel = NotificationChannelConfig.routineChannel;
      expect(routineChannel.id, NotificationChannelConfig.routineChannelId);
      expect(routineChannel.importance, Importance.defaultImportance);

      final clinicalChannel = NotificationChannelConfig.clinicalChannel;
      expect(clinicalChannel.id, NotificationChannelConfig.clinicalChannelId);
      expect(clinicalChannel.importance, Importance.high);

      final diagnosticChannel = NotificationChannelConfig.diagnosticChannel;
      expect(diagnosticChannel.id, NotificationChannelConfig.diagnosticChannelId);
      expect(diagnosticChannel.importance, Importance.high);
      expect(diagnosticChannel.showBadge, isFalse);
    });

    test('allChannels contains distinct channels and includes all defined channels', () {
      final channels = NotificationChannelConfig.allChannels;
      expect(channels.length, 4);

      final ids = channels.map((c) => c.id).toSet();
      expect(ids.length, 4);
      expect(ids, contains(NotificationChannelConfig.medicationChannelId));
      expect(ids, contains(NotificationChannelConfig.routineChannelId));
      expect(ids, contains(NotificationChannelConfig.clinicalChannelId));
      expect(ids, contains(NotificationChannelConfig.diagnosticChannelId));
    });
  });
}
