import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/medicine_routine.dart';
import 'package:nuroved_patient/core/models/reminder/notification_schedule_status.dart';
import 'package:nuroved_patient/core/models/reminder/recurrence_rule.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_definition.dart';
import 'package:nuroved_patient/core/models/reminder/wall_clock_time.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/reminder/fake_reminder_repository.dart';
import 'package:nuroved_patient/core/services/notification_scheduler.dart';
import 'package:nuroved_patient/core/services/notifications/fake_notification_service.dart';
import 'package:nuroved_patient/core/services/production_notification_scheduler.dart';
import 'package:nuroved_patient/core/services/reminder/recurrence_engine.dart';
import 'package:nuroved_patient/core/services/reminder/reminder_scheduling_coordinator.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/routine/controllers/routine_controller.dart';

import 'package:timezone/data/latest_all.dart' as tz_data;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    tz_data.initializeTimeZones();
  });

  group('NTF-04: Production Medicine Reminder Integration Tests', () {
    late FakeReminderRepository repository;
    late FakeNotificationService notificationService;
    late FakeNotificationPermissionManager permissionManager;
    late ReminderSchedulingCoordinator coordinator;
    late ProductionNotificationScheduler scheduler;
    late RoutineController controller;

    final List<Map<String, dynamic>> scheduledNativeCalls = [];
    final List<int> cancelledNativeIds = [];

    setUp(() async {
      scheduledNativeCalls.clear();
      cancelledNativeIds.clear();

      repository = FakeReminderRepository();
      permissionManager = FakeNotificationPermissionManager();
      notificationService = FakeNotificationService(
        permissionManager: permissionManager,
        initialTimeZone: 'UTC',
        initiallyInitialized: true,
      );

      coordinator = ReminderSchedulingCoordinator(
        repository: repository,
        notificationService: notificationService,
        recurrenceEngine: const RecurrenceEngine(),
        nativeScheduler: (reminder, occurrence, exact) async {
          scheduledNativeCalls.add({
            'reminderId': reminder.id,
            'occurrenceId': occurrence.id,
            'notificationId': occurrence.notificationId,
            'scheduledDateTime': occurrence.scheduledDateTime,
            'exact': exact,
          });
        },
        nativeCanceller: (notificationId) async {
          cancelledNativeIds.add(notificationId);
        },
      );

      scheduler = ProductionNotificationScheduler(
        coordinator: coordinator,
        notificationService: notificationService,
        repository: repository,
      );

      ProfileController.resetForTesting(
        initialProfile: const UserProfile(
          id: 'subject-patient-001',
          name: 'Primary Patient',
          email: 'patient@example.com',
          phone: '+919876543210',
          dateOfBirth: '1985-01-01',
          gender: 'Male',
          height: '178',
          weight: '72',
          bloodGroup: 'O+',
          allergies: [],
          chronicConditions: [],
        ),
        initialFamily: [
          const FamilyMember(
            id: 'subject-family-001',
            name: 'Family Mother',
            relation: 'Mother',
          ),
        ],
      );

      RoutineController.resetForTesting(
        scheduler: scheduler,
        coordinator: coordinator,
      );
      controller = RoutineController();
      controller.setCoordinator(coordinator);
      controller.setScheduler(scheduler);
    });

    test('1. Creating a daily medicine routine schedules native occurrences via coordinator', () async {
      controller.addMedicine({
        'id': 'med-daily-01',
        'name': 'Metformin 500mg',
        'dosage': '1 tablet',
        'time': '08:00 AM',
        'instruction': 'Take with breakfast',
      });

      // Allow async reminder sync to complete
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final reminder = await repository.getReminderById('med-daily-01');
      expect(reminder, isNotNull);
      expect(reminder!.title, 'Medication: Metformin 500mg');
      expect(reminder.recurrence.frequency, RecurrenceFrequency.daily);
      expect(reminder.recurrence.timesOfDay.first, const WallClockTime(hour: 8, minute: 0));
      expect(reminder.isEnabled, isTrue);

      // Verify native scheduler was called
      expect(scheduledNativeCalls.isNotEmpty, isTrue);
      expect(scheduledNativeCalls.any((call) => call['reminderId'] == 'med-daily-01'), isTrue);
    });

    test('2. Multiple doses per day schedule multiple distinct occurrences per day', () async {
      final doseTimes = [
        const WallClockTime(hour: 8, minute: 0),
        const WallClockTime(hour: 14, minute: 0),
        const WallClockTime(hour: 20, minute: 0),
      ];

      controller.addMedicine({
        'id': 'med-multidose-01',
        'name': 'Amoxicillin 250mg',
        'dosage': '1 capsule',
        'doseTimes': doseTimes,
        'instruction': 'Three times daily after food',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final reminder = await repository.getReminderById('med-multidose-01');
      expect(reminder, isNotNull);
      expect(reminder!.recurrence.timesOfDay.length, 3);

      final schedule = await repository.getSchedule('med-multidose-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.length, greaterThanOrEqualTo(3));

      // Verify distinct notification IDs per dose time
      final notificationIds = schedule.activeOccurrences.map((o) => o.notificationId).toSet();
      expect(notificationIds.length, schedule.activeOccurrences.length);
    });

    test('3. Selected weekdays schedule occurrences strictly on designated days', () async {
      final now = DateTime.now();
      // Target only Mondays, Wednesdays, and Fridays
      final targetDays = [DateTime.monday, DateTime.wednesday, DateTime.friday];

      controller.addMedicine({
        'id': 'med-weekdays-01',
        'name': 'Methotrexate 10mg',
        'frequency': 'selectedDays',
        'daysOfWeek': targetDays,
        'time': '09:00 AM',
        'startDate': now,
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('med-weekdays-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.isNotEmpty, isTrue);

      for (final occ in schedule.activeOccurrences) {
        expect(targetDays.contains(occ.scheduledDateTime.weekday), isTrue,
            reason: 'Occurrence on weekday ${occ.scheduledDateTime.weekday} must be one of $targetDays');
      }
    });

    test('4. One-time medicine reminder schedules exactly 1 occurrence', () async {
      final futureDate = DateTime.now().add(const Duration(days: 2));

      controller.addMedicine({
        'id': 'med-onetime-01',
        'name': 'Fluconazole 150mg',
        'frequency': 'none',
        'isOneTime': true,
        'startDate': futureDate,
        'time': '10:00 AM',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('med-onetime-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.length, 1);
      expect(schedule.activeOccurrences.first.scheduledDateTime.day, futureDate.day);
      expect(schedule.activeOccurrences.first.scheduledDateTime.hour, 10);
    });

    test('5. Start and end dates constrain occurrences strictly within the date window', () async {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day + 1);
      final end = DateTime(now.year, now.month, now.day + 4, 23, 59, 59);

      controller.addMedicine({
        'id': 'med-dated-01',
        'name': 'Antibiotic 5-day course',
        'startDate': start,
        'endDate': end,
        'time': '08:00 AM',
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('med-dated-01');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.isNotEmpty, isTrue);

      for (final occ in schedule.activeOccurrences) {
        expect(occ.scheduledDateTime.isBefore(start), isFalse);
        expect(occ.scheduledDateTime.isAfter(end), isFalse);
      }
    });

    test('6. Disabling a medicine routine cancels active notifications and preserves definition', () async {
      controller.addMedicine({
        'id': 'med-disable-01',
        'name': 'Vitamin D3',
        'time': '09:00 AM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final initialSchedule = await repository.getSchedule('med-disable-01');
      expect(initialSchedule, isNotNull);
      final activeNotifIds = initialSchedule!.activeOccurrences.map((o) => o.notificationId).toList();
      expect(activeNotifIds.isNotEmpty, isTrue);

      // Disable routine
      final index = controller.medicines.indexWhere((m) => m['id'] == 'med-disable-01');
      controller.updateMedicine(index, {'isEnabled': false});
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Native cancellation was called for each active occurrence
      for (final id in activeNotifIds) {
        expect(cancelledNativeIds.contains(id), isTrue,
            reason: 'Notification $id should have been cancelled on native OS');
      }

      // Definition is preserved in repository but marked disabled
      final reminder = await repository.getReminderById('med-disable-01');
      expect(reminder, isNotNull);
    });

    test('7. Rescheduling when edited cancels obsolete notifications and schedules updated occurrences', () async {
      controller.addMedicine({
        'id': 'med-edit-01',
        'name': 'Aspirin 75mg',
        'time': '08:00 AM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final firstSchedule = await repository.getSchedule('med-edit-01');
      expect(firstSchedule, isNotNull);
      final firstNotifIds = firstSchedule!.activeOccurrences.map((o) => o.notificationId).toSet();

      // Edit time to 06:00 PM
      final index = controller.medicines.indexWhere((m) => m['id'] == 'med-edit-01');
      controller.updateMedicine(index, {
        'name': 'Aspirin 150mg',
        'time': '06:00 PM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Old notification IDs should be cancelled
      expect(cancelledNativeIds.any((id) => firstNotifIds.contains(id)), isTrue);

      // Updated reminder should have hour 18
      final updatedReminder = await repository.getReminderById('med-edit-01');
      expect(updatedReminder, isNotNull);
      expect(updatedReminder!.title, 'Medication: Aspirin 150mg');
      expect(updatedReminder.recurrence.timesOfDay.first.hour, 18);
    });

    test('8. Deleting a medicine cancels native notifications and removes from repository', () async {
      controller.addMedicine({
        'id': 'med-delete-01',
        'name': 'Pain Reliever',
        'time': '12:00 PM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final schedule = await repository.getSchedule('med-delete-01');
      expect(schedule, isNotNull);
      final notifIds = schedule!.activeOccurrences.map((o) => o.notificationId).toList();

      controller.deleteMedicineById('med-delete-01');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Native notifications cancelled
      for (final id in notifIds) {
        expect(cancelledNativeIds.contains(id), isTrue);
      }

      // Removed from repository
      final reminder = await repository.getReminderById('med-delete-01');
      expect(reminder, isNull);
      final deletedSchedule = await repository.getSchedule('med-delete-01');
      expect(deletedSchedule, isNull);
    });

    test('9. Permission denial gracefully saves routine to storage without throwing or blocking', () async {
      // Simulate user denying notification permission
      permissionManager.permissionStatus = NotificationPermissionStatus.denied;

      controller.addMedicine({
        'id': 'med-denied-01',
        'name': 'Atorvastatin 40mg',
        'time': '09:00 PM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Medicine is preserved in RoutineController
      expect(controller.medicines.any((m) => m['id'] == 'med-denied-01'), isTrue);

      // Definition is saved in repository
      final reminder = await repository.getReminderById('med-denied-01');
      expect(reminder, isNotNull);

      // Occurrences are recorded with permissionDenied status
      final schedule = await repository.getSchedule('med-denied-01');
      expect(schedule, isNotNull);
      for (final occ in schedule!.activeOccurrences) {
        expect(occ.status, NotificationScheduleStatus.permissionDenied);
      }

      // No native notifications were scheduled since permission was denied
      expect(scheduledNativeCalls.any((call) => call['reminderId'] == 'med-denied-01'), isFalse);
    });

    test('10. Profile isolation: family member routines and reminders remain strictly separated', () async {
      // Add medicine for primary patient
      controller.addMedicine({
        'id': 'med-patient-01',
        'name': 'Patient Heart Med',
        'time': '08:00 AM',
      });

      // Switch to family member
      ProfileController.instance.switchSubject('subject-family-001');
      expect(controller.medicines.any((m) => m['id'] == 'med-patient-01'), isFalse);

      // Add medicine for family member
      controller.addMedicine({
        'id': 'med-mother-01',
        'name': 'Mother Calcium 500mg',
        'time': '10:00 AM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Verify controller isolation
      expect(controller.medicines.length, 1);
      expect(controller.medicines.first['name'], 'Mother Calcium 500mg');

      // Verify repository isolation
      final patientReminders = await repository.getAllReminders(subjectId: 'subject-patient-001');
      expect(patientReminders.any((r) => r.id == 'med-patient-01'), isTrue);
      expect(patientReminders.any((r) => r.id == 'med-mother-01'), isFalse);

      final motherReminders = await repository.getAllReminders(subjectId: 'subject-family-001');
      expect(motherReminders.any((r) => r.id == 'med-mother-01'), isTrue);
      expect(motherReminders.any((r) => r.id == 'med-patient-01'), isFalse);
    });

    test('11. Clinical truthfulness: notifications NEVER automatically mark medicine as taken (isCompleted)', () async {
      controller.addMedicine({
        'id': 'med-safety-01',
        'name': 'Insulin Glargine',
        'time': '09:00 PM',
        'isCompleted': false,
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final medIndex = controller.medicines.indexWhere((m) => m['id'] == 'med-safety-01');
      expect(controller.medicines[medIndex]['isCompleted'], isFalse);

      // Simulate native notification firing / delivery / tap
      await coordinator.replenishRollingHorizon();

      // Clinical adherence state MUST remain false
      expect(controller.medicines[medIndex]['isCompleted'], isFalse);

      // Only explicit user toggle marks as taken
      controller.toggleMedicine(medIndex);
      expect(controller.medicines[medIndex]['isCompleted'], isTrue);
    });

    test('12. Repeated saves do not generate duplicate definitions or orphan IDs', () async {
      controller.addMedicine({
        'id': 'med-idempotent-01',
        'name': 'Thyroxine 50mcg',
        'time': '07:00 AM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Re-save identical definition
      controller.addMedicine({
        'id': 'med-idempotent-01',
        'name': 'Thyroxine 50mcg',
        'time': '07:00 AM',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final all = await repository.getAllReminders();
      final matches = all.where((r) => r.id == 'med-idempotent-01').toList();
      expect(matches.length, 1);
    });

    test('13. parseTimeString correctly handles 12-hour AM/PM and 24-hour formats', () {
      expect(RoutineController.parseTimeString('08:00 AM'), const WallClockTime(hour: 8, minute: 0));
      expect(RoutineController.parseTimeString('08:30 PM'), const WallClockTime(hour: 20, minute: 30));
      expect(RoutineController.parseTimeString('12:00 PM'), const WallClockTime(hour: 12, minute: 0));
      expect(RoutineController.parseTimeString('12:00 AM'), const WallClockTime(hour: 0, minute: 0));
      expect(RoutineController.parseTimeString('14:45'), const WallClockTime(hour: 14, minute: 45));
      expect(RoutineController.parseTimeString('1 tablet * 09:00 * Take Before bed'),
          const WallClockTime(hour: 9, minute: 0));
      expect(RoutineController.parseTimeString(''), isNull);
      expect(RoutineController.parseTimeString(null), isNull);
    });

    test('14. MedicineRoutine.toReminderDefinition generates correct domain model', () {
      const routine = MedicineRoutine(
        id: 'med-routine-model-01',
        subjectId: 'subject-patient-001',
        profileName: 'Patient Self',
        medicineName: 'Rosuvastatin 20mg',
        instruction: 'Take before sleep',
        dosage: '20mg',
        time: '10:00 PM',
        doseTimes: [WallClockTime(hour: 22, minute: 0)],
        frequency: RecurrenceFrequency.daily,
      );

      final definition = routine.toReminderDefinition(timeZone: 'Asia/Kolkata');
      expect(definition.id, 'med-routine-model-01');
      expect(definition.type, ReminderType.medicine);
      expect(definition.subjectId, 'subject-patient-001');
      expect(definition.title, 'Medication: Rosuvastatin 20mg');
      expect(definition.timeZone, 'Asia/Kolkata');
      expect(definition.recurrence.timesOfDay.first, const WallClockTime(hour: 22, minute: 0));
      expect(definition.isEnabled, isTrue);
    });
  });
}
