import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/reminder/notification_schedule_status.dart';
import 'package:nuroved_patient/core/models/reminder/reminder_definition.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/models/visit.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_visits_repository.dart';
import 'package:nuroved_patient/core/repositories/reminder/fake_reminder_repository.dart';
import 'package:nuroved_patient/core/services/notification_scheduler.dart';
import 'package:nuroved_patient/core/services/notifications/fake_notification_service.dart';
import 'package:nuroved_patient/core/services/production_notification_scheduler.dart';
import 'package:nuroved_patient/core/services/reminder/recurrence_engine.dart';
import 'package:nuroved_patient/core/services/reminder/reminder_scheduling_coordinator.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/visits/controllers/visits_controller.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    tz_data.initializeTimeZones();
  });

  group('NTF-06: Production Follow-up & Appointment Notification Integration Tests', () {
    late FakeReminderRepository repository;
    late FakeNotificationService notificationService;
    late FakeNotificationPermissionManager permissionManager;
    late ReminderSchedulingCoordinator coordinator;
    late ProductionNotificationScheduler scheduler;
    late FakeVisitsRepository visitsRepo;
    late VisitsController controller;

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
            'type': reminder.type,
            'title': reminder.title,
            'body': reminder.body,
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

      visitsRepo = FakeVisitsRepository();
      VisitsController.resetForTesting(
        repository: visitsRepo,
        empty: true,
        scheduler: scheduler,
        coordinator: coordinator,
      );
      controller = VisitsController.instance;
      controller.setCoordinator(coordinator);
      controller.setScheduler(scheduler);
    });

    test('1. One-time appointments (visitDate or parsed date) schedule the correct reminder', () async {
      final futureDate = DateTime.now().add(const Duration(days: 2, hours: 3));
      final visit = Visit(
        id: 'visit-apt-001',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Cardiology Consultation',
        subtitle: 'Routine checkup',
        doctorName: 'Dr. Rajesh Patel',
        visitDate: futureDate,
        date: '2026-03-10',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      final result = await controller.addVisit(visit);
      expect(result.isSuccess, isTrue);

      final reminders = await repository.getAllReminders();
      final aptReminders = reminders.where((r) => r.referenceId == 'visit-apt-001').toList();
      expect(aptReminders.isNotEmpty, isTrue);

      final reminder = aptReminders.first;
      expect(reminder.type, ReminderType.appointment);
      expect(reminder.subjectId, 'subject-patient-001');
      expect(reminder.isEnabled, isTrue);
      expect(reminder.title, contains('Cardiology Consultation'));

      expect(scheduledNativeCalls.any((call) => call['reminderId'] == reminder.id), isTrue);
    });

    test('2. Follow-up consultation dates (followUpDate) schedule the correct reminder', () async {
      final followUpTime = DateTime.now().add(const Duration(days: 14));
      final visit = Visit(
        id: 'visit-fup-001',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Post-Op Review',
        subtitle: 'Surgical recovery review',
        doctorName: 'Dr. Neha Shah',
        visitDate: DateTime.now().add(const Duration(days: 1)),
        date: '2026-03-05',
        followUpDate: followUpTime,
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      final result = await controller.addVisit(visit);
      expect(result.isSuccess, isTrue);

      final reminders = await repository.getAllReminders();
      final fupReminders = reminders.where((r) => r.id.startsWith('fup-visit-fup-001')).toList();
      expect(fupReminders.isNotEmpty, isTrue);

      final fup = fupReminders.first;
      expect(fup.type, ReminderType.appointment);
      expect(fup.title, contains('Post-Op Review'));
      expect(fup.body, contains('Dr. Neha Shah'));
      expect(scheduledNativeCalls.any((call) => call['reminderId'] == fup.id), isTrue);
    });

    test('3. Multiple reminder offsets produce distinct occurrences', () async {
      final aptDate = DateTime.now().add(const Duration(days: 3));
      final offsets = [1440, 120, 30]; // 1 day, 2 hours, 30 minutes
      final visit = Visit(
        id: 'visit-multi-offset',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Endocrine Follow-up',
        subtitle: 'Thyroid evaluation',
        doctorName: 'Dr. Mehta',
        visitDate: aptDate,
        date: '2026-03-12',
        reminderOffsetMinutes: offsets,
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      final result = await controller.addVisit(visit);
      expect(result.isSuccess, isTrue);

      final reminders = await repository.getAllReminders();
      final visitReminders = reminders.where((r) => r.referenceId == 'visit-multi-offset').toList();
      expect(visitReminders.length, 3);

      final scheduledOffsets = visitReminders.map((r) => r.metadata['offset_minutes']).toSet();
      expect(scheduledOffsets.contains(1440), isTrue);
      expect(scheduledOffsets.contains(120), isTrue);
      expect(scheduledOffsets.contains(30), isTrue);
    });

    test('4. Custom reminder time works', () async {
      final aptDate = DateTime.now().add(const Duration(days: 5));
      final customTime = DateTime.now().add(const Duration(days: 4, hours: 20));
      final visit = Visit(
        id: 'visit-custom-time',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Eye Examination',
        subtitle: 'Visual acuity check',
        doctorName: 'Dr. Dave',
        visitDate: aptDate,
        date: '2026-03-15',
        customReminderTime: customTime,
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      final result = await controller.addVisit(visit);
      expect(result.isSuccess, isTrue);

      final reminders = await repository.getAllReminders();
      final customReminders = reminders.where((r) => r.id == 'apt-visit-custom-time-custom').toList();
      expect(customReminders.length, 1);
      expect(customReminders.first.recurrence.startDate.day, customTime.day);
      expect(customReminders.first.recurrence.timesOfDay.first.hour, customTime.hour);
      expect(customReminders.first.recurrence.timesOfDay.first.minute, customTime.minute);
    });

    test('5. Editing appointment time cancels obsolete occurrences and schedules replacements', () async {
      final initialDate = DateTime.now().add(const Duration(days: 2, hours: 2));
      final visit = Visit(
        id: 'visit-edit-time',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Dental Checkup',
        subtitle: 'Oral cleaning and exam',
        doctorName: 'Dr. Joshi',
        visitDate: initialDate,
        date: '2026-03-10',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);
      final initialSchedule = await repository.getSchedule('apt-visit-edit-time-offset-60m');
      expect(initialSchedule, isNotNull);
      final initialNotificationId = initialSchedule!.activeOccurrences.first.notificationId;

      // Update visit to 4 hours later
      final newDate = DateTime.now().add(const Duration(days: 2, hours: 6));
      final updatedVisit = visit.copyWith(visitDate: newDate);
      await controller.updateVisit(updatedVisit);

      // Verify cancellation of old notification
      expect(cancelledNativeIds.contains(initialNotificationId), isTrue);

      // Verify new schedule is active with updated time
      final updatedSchedule = await repository.getSchedule('apt-visit-edit-time-offset-60m');
      expect(updatedSchedule, isNotNull);
      expect(updatedSchedule!.activeOccurrences.isNotEmpty, isTrue);
      final newTrigger = updatedSchedule.activeOccurrences.first.scheduledDateTime;
      expect(newTrigger.isAfter(initialDate.subtract(const Duration(hours: 1))), isTrue);
    });

    test('6. Editing appointment date reschedules correctly', () async {
      final date1 = DateTime.now().add(const Duration(days: 3));
      final visit = Visit(
        id: 'visit-reschedule-date',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Neurology Follow-up',
        subtitle: 'Migraine consultation',
        doctorName: 'Dr. Verma',
        visitDate: date1,
        date: '2026-03-15',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);
      final date2 = DateTime.now().add(const Duration(days: 10));
      await controller.updateVisit(visit.copyWith(visitDate: date2));

      final updatedSchedule = await repository.getSchedule('apt-visit-reschedule-date-offset-60m');
      expect(updatedSchedule, isNotNull);
      expect(updatedSchedule!.activeOccurrences.first.scheduledDateTime.day, date2.day);
    });

    test('7. Disabling reminders cancels future notifications while preserving definition', () async {
      final aptDate = DateTime.now().add(const Duration(days: 4));
      final visit = Visit(
        id: 'visit-disable-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Annual Physical',
        subtitle: 'General health assessment',
        doctorName: 'Dr. Kapoor',
        visitDate: aptDate,
        date: '2026-03-20',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);
      final schedule = await repository.getSchedule('apt-visit-disable-test-offset-60m');
      expect(schedule, isNotNull);
      final notifId = schedule!.activeOccurrences.first.notificationId;

      // Disable reminders
      await controller.updateVisit(visit.copyWith(isReminderEnabled: false));

      expect(cancelledNativeIds.contains(notifId), isTrue);

      final def = await repository.getReminderById('apt-visit-disable-test-offset-60m');
      expect(def, isNotNull);
      expect(def!.isEnabled, isFalse);
    });

    test('8. Re-enabling replenishes the correct notifications', () async {
      final aptDate = DateTime.now().add(const Duration(days: 4));
      final visit = Visit(
        id: 'visit-reenable-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Cardiology Review',
        subtitle: 'Lipid panel review',
        doctorName: 'Dr. Kapoor',
        visitDate: aptDate,
        date: '2026-03-20',
        isReminderEnabled: false,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);
      var def = await repository.getReminderById('apt-visit-reenable-test-offset-60m');
      expect(def, isNull); // Was never scheduled because created with isReminderEnabled: false

      // Re-enable
      await controller.updateVisit(visit.copyWith(isReminderEnabled: true));
      def = await repository.getReminderById('apt-visit-reenable-test-offset-60m');
      expect(def, isNotNull);
      expect(def!.isEnabled, isTrue);

      final schedule = await repository.getSchedule('apt-visit-reenable-test-offset-60m');
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.isNotEmpty, isTrue);
    });

    test('9. Deleting an appointment removes its definition and cancels OS notifications', () async {
      final aptDate = DateTime.now().add(const Duration(days: 5));
      final visit = Visit(
        id: 'visit-delete-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Orthopedic Consult',
        subtitle: 'Knee joint assessment',
        doctorName: 'Dr. Rao',
        visitDate: aptDate,
        date: '2026-03-22',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);
      final schedule = await repository.getSchedule('apt-visit-delete-test-offset-60m');
      final notifId = schedule!.activeOccurrences.first.notificationId;

      await controller.deleteVisit('visit-delete-test');

      expect(cancelledNativeIds.contains(notifId), isTrue);
      final def = await repository.getReminderById('apt-visit-delete-test-offset-60m');
      expect(def, isNull);
    });

    test('10. Cancelled appointments do not retain active reminders', () async {
      final aptDate = DateTime.now().add(const Duration(days: 5));
      final visit = Visit(
        id: 'visit-cancelled-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'ENT Checkup',
        subtitle: 'Sinus consultation',
        doctorName: 'Dr. Nair',
        visitDate: aptDate,
        date: '2026-03-25',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);
      // Soft-delete / cancel appointment
      await controller.updateVisit(visit.copyWith(deletedAt: DateTime.now()));

      final allReminders = await repository.getAllReminders();
      final remaining = allReminders.where((r) => r.referenceId == 'visit-cancelled-test').toList();
      expect(remaining, isEmpty);
    });

    test('11. Past appointments are not newly scheduled', () async {
      final pastDate = DateTime.now().subtract(const Duration(days: 3));
      final visit = Visit(
        id: 'visit-past-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Past Blood Test Consultation',
        subtitle: 'Completed glucose panel',
        doctorName: 'Dr. Shah',
        visitDate: pastDate,
        date: '2026-01-10',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);

      final allReminders = await repository.getAllReminders();
      final forPast = allReminders.where((r) => r.referenceId == 'visit-past-test').toList();
      expect(forPast, isEmpty);
      expect(scheduledNativeCalls.any((call) => call['reminderId']?.startsWith('apt-visit-past-test') ?? false), isFalse);
    });

    test('12. Repeated saves (idempotency) do not create duplicates', () async {
      final aptDate = DateTime.now().add(const Duration(days: 3));
      final visit = Visit(
        id: 'visit-idempotent-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Oncology Checkup',
        subtitle: 'Routine surveillance',
        doctorName: 'Dr. Bose',
        visitDate: aptDate,
        date: '2026-03-18',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      // Save 3 times in rapid succession
      await controller.addVisit(visit);
      await controller.updateVisit(visit);
      await controller.updateVisit(visit);

      final allReminders = await repository.getAllReminders();
      final visitReminders = allReminders.where((r) => r.referenceId == 'visit-idempotent-test').toList();
      expect(visitReminders.length, 1);

      final schedule = await repository.getSchedule(visitReminders.first.id);
      expect(schedule, isNotNull);
      expect(schedule!.activeOccurrences.length, 1);
    });

    test('13. Family profile isolation: reminders strictly scoped by subjectId', () async {
      final aptDate = DateTime.now().add(const Duration(days: 4));
      final patientVisit = Visit(
        id: 'visit-patient-profile',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Primary User Consultation',
        subtitle: 'General follow-up',
        doctorName: 'Dr. A',
        visitDate: aptDate,
        date: '2026-03-20',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      final familyVisit = Visit(
        id: 'visit-family-profile',
        userId: 'subject-patient-001',
        subjectId: 'subject-family-001',
        profileName: 'Family Mother',
        title: 'Mother Consultation',
        subtitle: 'Geriatric assessment',
        doctorName: 'Dr. B',
        visitDate: aptDate,
        date: '2026-03-20',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(patientVisit);
      await controller.addVisit(familyVisit);

      final patientReminders = await repository.getAllReminders(subjectId: 'subject-patient-001');
      final familyReminders = await repository.getAllReminders(subjectId: 'subject-family-001');

      expect(patientReminders.any((r) => r.referenceId == 'visit-patient-profile'), isTrue);
      expect(patientReminders.any((r) => r.referenceId == 'visit-family-profile'), isFalse);

      expect(familyReminders.any((r) => r.referenceId == 'visit-family-profile'), isTrue);
      expect(familyReminders.any((r) => r.referenceId == 'visit-patient-profile'), isFalse);
    });

    test('14. Non-blocking permission denial: saving visits never fails or throws if notification permission is denied', () async {
      permissionManager.permissionStatus = NotificationPermissionStatus.denied;

      final aptDate = DateTime.now().add(const Duration(days: 2));
      final visit = Visit(
        id: 'visit-permission-denied',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'General Checkup',
        subtitle: 'Routine physical',
        doctorName: 'Dr. Khan',
        visitDate: aptDate,
        date: '2026-03-15',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      // Must succeed without throwing
      final result = await controller.addVisit(visit);
      expect(result.isSuccess, isTrue);

      final stored = controller.visits.firstWhere((v) => v.id == 'visit-permission-denied');
      expect(stored.title, 'General Checkup');
    });

    test('15. Timezone awareness preserving local wall-clock times across IANA zones', () async {
      final kolkataService = FakeNotificationService(
        initialTimeZone: 'Asia/Kolkata',
        initiallyInitialized: true,
      );
      final kolkataCoordinator = ReminderSchedulingCoordinator(
        repository: repository,
        notificationService: kolkataService,
        nativeScheduler: (reminder, occurrence, exact) async {
          scheduledNativeCalls.add({
            'reminderId': reminder.id,
            'occurrenceId': occurrence.id,
            'notificationId': occurrence.notificationId,
            'scheduledDateTime': occurrence.scheduledDateTime,
            'exact': exact,
            'type': reminder.type,
            'title': reminder.title,
            'body': reminder.body,
          });
        },
        nativeCanceller: (notificationId) async {
          cancelledNativeIds.add(notificationId);
        },
      );
      final kolkataScheduler = ProductionNotificationScheduler(
        coordinator: kolkataCoordinator,
        notificationService: kolkataService,
        repository: repository,
      );
      controller.setCoordinator(kolkataCoordinator);
      controller.setScheduler(kolkataScheduler);

      final aptDate = DateTime.now().add(const Duration(days: 3));
      final visit = Visit(
        id: 'visit-tz-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'IST Consultation',
        subtitle: 'Timezone-aware visit',
        doctorName: 'Dr. Sen',
        visitDate: aptDate,
        date: '2026-03-18',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);

      final reminders = await repository.getAllReminders();
      final reminder = reminders.firstWhere((r) => r.referenceId == 'visit-tz-test');
      expect(reminder.timeZone, 'Asia/Kolkata');
    });

    test('16. Strict clinical truthfulness: notification delivery or dismissal never marks an appointment as attended or completed', () async {
      final aptDate = DateTime.now().add(const Duration(days: 2));
      final visit = Visit(
        id: 'visit-clinical-truth',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Critical Cardiology Visit',
        subtitle: 'Pre-surgery evaluation',
        doctorName: 'Dr. Shah',
        notes: 'Pre-surgery evaluation',
        visitDate: aptDate,
        date: '2026-03-12',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);

      // Simulate a notification delivery or schedule completion
      final schedule = await repository.getSchedule('apt-visit-clinical-truth-offset-60m');
      expect(schedule, isNotNull);
      final occ = schedule!.activeOccurrences.first;
      await repository.saveSchedule(schedule.copyWith(
        activeOccurrences: [occ.copyWith(status: NotificationScheduleStatus.delivered)],
      ));

      // Verify the Visit entity itself is NOT mutated into attended or modified in notes
      final fetched = controller.visits.firstWhere((v) => v.id == 'visit-clinical-truth');
      expect(fetched.isDeleted, isFalse);
      expect(fetched.notes, 'Pre-surgery evaluation');
      expect(fetched.visitDate, aptDate);
    });

    test('17. Privacy on lock screens: notification text does not expose sensitive medical information', () async {
      final aptDate = DateTime.now().add(const Duration(days: 3));
      final visit = Visit(
        id: 'visit-privacy-test',
        userId: 'subject-patient-001',
        subjectId: 'subject-patient-001',
        profileName: 'Primary Patient',
        title: 'Psychiatry Evaluation',
        doctorName: 'Dr. John Doe',
        notes: 'Patient exhibits severe bipolar symptoms and suicidal ideation.',
        subtitle: 'Severe bipolar affective disorder diagnosis',
        visitDate: aptDate,
        date: '2026-03-20',
        isReminderEnabled: true,
        createdAt: DateTime.now(),
      );

      await controller.addVisit(visit);

      final reminders = await repository.getAllReminders();
      final reminder = reminders.firstWhere((r) => r.referenceId == 'visit-privacy-test');

      // Title & body should contain generic appointment title and doctor name only
      expect(reminder.title, 'Appointment Reminder: Psychiatry Evaluation');
      expect(reminder.body, 'Upcoming appointment with Dr. John Doe.');

      // Clinical notes, diagnoses, and psychiatric details must be strictly excluded
      expect(reminder.body.contains('bipolar'), isFalse);
      expect(reminder.body.contains('suicidal'), isFalse);
      expect(reminder.body.contains('diagnosis'), isFalse);
      expect(reminder.title.contains('bipolar'), isFalse);
    });

    test('18. The production scheduler actually invokes the native notification scheduling path', () async {
      final aptDate = DateTime.now().add(const Duration(days: 2));

      final res = await scheduler.scheduleAppointmentReminders(
        appointmentId: 'apt-direct-prod-001',
        title: 'Direct Scheduled Visit',
        appointmentDateTime: aptDate,
        subjectId: 'subject-patient-001',
        doctorName: 'Dr. Direct Native',
      );

      expect(res.isSuccess, isTrue);
      expect(res.dataOrNull?.isNotEmpty ?? false, isTrue);

      // Verify native invocation
      expect(scheduledNativeCalls.any((call) =>
          call['reminderId'] == 'apt-apt-direct-prod-001-offset-60m' &&
          call['body'].contains('Dr. Direct Native')), isTrue);
    });
  });
}
