import 'package:flutter/material.dart';

import '../../../core/errors/failures.dart';
import '../../../core/models/medical_record.dart';
import '../../../core/models/visit.dart';
import '../../../core/repositories/fake/fake_visits_repository.dart';
import '../../../core/repositories/visits_repository.dart';
import '../../../core/services/fake_notification_scheduler.dart';
import '../../../core/services/notification_scheduler.dart';
import '../../../core/services/production_notification_scheduler.dart';
import '../../../core/services/reminder/reminder_scheduling_coordinator.dart';
import '../../../core/utils/date_parser.dart';
import '../../../core/utils/result.dart';
import '../../../core/utils/uuid_generator.dart';
import '../../profile/controllers/profile_controller.dart';
import '../../records/controllers/records_controller.dart';

enum TimelineItemType { visit, record }

/// Unified timeline entry combining clinical visits and diagnostic records.
class TimelineItem {
  final String id;
  final TimelineItemType type;
  final DateTime date;
  final String displayDate;
  final String title;
  final String subtitle;
  final IconData icon;
  final Visit? visit;
  final MedicalRecord? record;

  const TimelineItem({
    required this.id,
    required this.type,
    required this.date,
    required this.displayDate,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.visit,
    this.record,
  });
}

class VisitsController extends ChangeNotifier {
  static VisitsController _instance = VisitsController._internal();
  static VisitsController get instance => _instance;
  factory VisitsController({VisitsRepository? repository}) {
    if (repository != null) {
      _instance._repository = repository;
    }
    return _instance;
  }

  VisitsRepository _repository;
  VisitsRepository get repository => _repository;

  NotificationScheduler _scheduler = ProductionNotificationScheduler.instance;
  NotificationScheduler get scheduler => _scheduler;

  ReminderSchedulingCoordinator? _coordinator =
      ReminderSchedulingCoordinator.instance;
  ReminderSchedulingCoordinator? get coordinator => _coordinator;

  void setScheduler(NotificationScheduler scheduler) {
    _scheduler = scheduler;
  }

  void setCoordinator(ReminderSchedulingCoordinator? coordinator) {
    _coordinator = coordinator;
  }

  VisitsController._internal({VisitsRepository? repository, bool empty = false})
    : _repository =
          repository ??
          FakeVisitsRepository(
            recordsRepository: RecordsController.instance.repository,
          ) {
    _attachProfileListener();
    if (!empty) {
      _initializeDefaultVisits();
    }
  }

  static void resetForTesting({
    VisitsRepository? repository,
    bool empty = false,
    NotificationScheduler? scheduler,
    ReminderSchedulingCoordinator? coordinator,
  }) {
    ProfileController.instance.removeListener(_instance._onProfileChanged);
    _instance = VisitsController._internal(
      repository:
          repository ??
          FakeVisitsRepository(
            recordsRepository: RecordsController.instance.repository,
          ),
      empty: empty,
    );
    _instance._scheduler = scheduler ?? FakeNotificationScheduler();
    _instance._coordinator = coordinator;
  }

  void _attachProfileListener() {
    ProfileController.instance.removeListener(_onProfileChanged);
    ProfileController.instance.addListener(_onProfileChanged);
  }

  ProfileController get _profileController => ProfileController.instance;

  final List<Visit> _allVisits = [];
  final List<Visit> _visits = [];
  String? _currentSubjectId;
  bool _isLoading = false;
  bool get isLoading => _isLoading;
  VisitSortOrder _sortOrder = VisitSortOrder.newestFirst;

  /// Strongly-typed immutable visits list for the active subject
  List<Visit> get visits => List.unmodifiable(_visits);

  /// Backward-compatible list of maps for legacy UI widgets
  List<Map<String, dynamic>> get filteredVisits {
    return _visits.map((v) {
      final map = v.toMap();
      map['icon'] = Icons.local_hospital_rounded;
      map['visit'] = v;
      return map;
    }).toList();
  }

  void _initializeDefaultVisits() {
    final selfId = _profileController.profile.id;
    final now = DateTime.now();

    // Default visits for self
    final initialVisits = [
      Visit(
        id: "visit-1",
        userId: _profileController.profile.id,
        subjectId: selfId,
        profileName: "Self",
        date: "10 january 2026",
        visitDate: DateTime(2026, 1, 10, 10, 0),
        title: "Visited Dr. Priya Mehta",
        subtitle: "Routine diabetes checkup.\nHbA1c levels discussed.",
        doctorName: "Dr. Priya Mehta",
        specialty: "Endocrinologist",
        hospitalName: "Apollo Hospitals",
        notes: "Routine diabetes checkup. HbA1c levels discussed.",
        createdAt: now.subtract(const Duration(days: 10)),
      ),
      Visit(
        id: "visit-2",
        userId: _profileController.profile.id,
        subjectId: selfId,
        profileName: "Self",
        date: "10 january 2026",
        visitDate: DateTime(2026, 1, 10, 14, 30),
        title: "Blood sugar test",
        subtitle: "Blood test report for sugar level",
        doctorName: "Dr. Priya Mehta",
        specialty: "Pathologist",
        hospitalName: "Apollo Diagnostic Lab",
        notes: "Fasting blood sugar 128 mg/dL. Post-prandial 164 mg/dL.",
        createdAt: now.subtract(const Duration(days: 10)),
      ),
    ];

    _allVisits.addAll(initialVisits);
    for (final v in initialVisits) {
      _repository.addVisit(v);
    }
    _filterVisitsSynchronously();
  }

  void _filterVisitsSynchronously() {
    final activeId = _profileController.activeSubjectId;
    _currentSubjectId = activeId;
    _visits.clear();
    final matching = _allVisits.where((v) {
      if (v.isDeleted) return false;
      if (v.subjectId == activeId) return true;
      if (_profileController.isMainPatientActive &&
          (v.profileName.toLowerCase() == 'self' || v.subjectId.isEmpty)) {
        return true;
      }
      return false;
    }).toList();

    matching.sort((a, b) {
      final dateA = a.safeVisitDate;
      final dateB = b.safeVisitDate;
      if (_sortOrder == VisitSortOrder.newestFirst) {
        return dateB.compareTo(dateA);
      } else {
        return dateA.compareTo(dateB);
      }
    });

    _visits.addAll(matching);
    notifyListeners();
  }

  /// Purges in-memory visits cache upon user sign out or account deletion.
  void clear() {
    _allVisits.clear();
    _visits.clear();
    _currentSubjectId = null;
    notifyListeners();
  }

  void _onProfileChanged() {
    final activeId = _profileController.activeSubjectId;
    if (_currentSubjectId != activeId) {
      _filterVisitsSynchronously();
      loadVisits();
    }
  }

  /// Loads visits for the active profile subject with timezone-safe ordering
  Future<void> loadVisits({
    VisitSortOrder sortOrder = VisitSortOrder.newestFirst,
  }) async {
    final activeId = _profileController.activeSubjectId;
    _currentSubjectId = activeId;
    _sortOrder = sortOrder;
    _isLoading = true;
    notifyListeners();

    final result = await _repository.getVisits(
      subjectId: activeId,
      profileName: _profileController.activeProfileName,
      sortOrder: _sortOrder,
    );

    _isLoading = false;
    result.when(
      success: (data) {
        for (final v in data) {
          final idx = _allVisits.indexWhere((existing) => existing.id == v.id);
          if (idx != -1) {
            _allVisits[idx] = v;
          } else {
            _allVisits.add(v);
          }
        }
        _filterVisitsSynchronously();
      },
      failure: (f) {
        notifyListeners();
      },
    );
  }

  /// Adds a new visit with canonical deduplication of related records
  Future<Result<Visit>> addVisit(dynamic visitInput) async {
    final activeId = _profileController.activeSubjectId;
    Visit visit;

    if (visitInput is Visit) {
      visit = visitInput.copyWith(
        subjectId: visitInput.subjectId.isEmpty
            ? activeId
            : visitInput.subjectId,
        profileName: _profileController.activeProfileName,
        userId: _profileController.profile.id,
        relatedRecordIds: visitInput.relatedRecordIds.toSet().toList(),
      );
    } else if (visitInput is Map<String, dynamic>) {
      final parsedDate =
          DateParser.parse(visitInput['date']) ??
          (visitInput['visit_date'] != null
              ? DateParser.parse(visitInput['visit_date'])
              : DateTime.now());

      final rawRelated =
          visitInput['relatedRecordIds'] ??
          visitInput['related_record_ids'] ??
          visitInput['relatedRecord'];
      List<String> relatedList = [];
      if (rawRelated is List) {
        relatedList = rawRelated.map((e) => e.toString()).toList();
      } else if (rawRelated is String && rawRelated.isNotEmpty) {
        relatedList = [rawRelated];
      }

      final rawOffsets = visitInput['reminder_offsets'] ??
          visitInput['reminderOffsetMinutes'] ??
          visitInput['reminder_offset_minutes'];
      List<int>? offsetMinutes;
      if (rawOffsets is List) {
        offsetMinutes =
            rawOffsets.whereType<num>().map((n) => n.toInt()).toList();
      }

      final customReminder = visitInput['custom_reminder_time'] != null
          ? DateTime.tryParse(visitInput['custom_reminder_time'].toString())
          : (visitInput['customReminderTime'] is DateTime
              ? visitInput['customReminderTime'] as DateTime
              : null);

      final isReminderEnabled = visitInput['is_reminder_enabled'] != null
          ? (visitInput['is_reminder_enabled'] == true ||
              visitInput['is_reminder_enabled'] == 'true')
          : (visitInput['isReminderEnabled'] != null
              ? visitInput['isReminderEnabled'] == true
              : true);

      visit = Visit(
        id: visitInput['id']?.toString() ?? UuidGenerator.v4(),
        userId: _profileController.profile.id,
        subjectId: activeId,
        profileName: _profileController.activeProfileName,
        date:
            visitInput['date']?.toString() ??
            DateParser.formatDisplay(parsedDate),
        visitDate: parsedDate,
        title: visitInput['title']?.toString() ?? 'Doctor Visit',
        subtitle: visitInput['subtitle']?.toString() ?? '',
        doctorName:
            visitInput['doctor']?.toString() ??
            visitInput['doctor_name']?.toString(),
        specialty: visitInput['specialty']?.toString(),
        hospitalName:
            visitInput['hospital']?.toString() ??
            visitInput['hospital_name']?.toString(),
        notes:
            visitInput['notes']?.toString() ??
            visitInput['subtitle']?.toString(),
        followUpDate: DateParser.parse(
          visitInput['follow_up_date'] ?? visitInput['followUpDate'],
        ),
        relatedRecordIds: relatedList.toSet().toList(),
        isReminderEnabled: isReminderEnabled,
        reminderOffsetMinutes: offsetMinutes,
        customReminderTime: customReminder,
        createdAt: DateTime.now(),
      );
    } else {
      return const Result.failure(
        ValidationFailure(message: 'Invalid visit input type'),
      );
    }

    // Synchronously insert into _allVisits and filter immediately so callers see the new visit right away
    _allVisits.removeWhere((v) => v.id == visit.id);
    _allVisits.insert(0, visit);
    _filterVisitsSynchronously();

    final result = await _repository.addVisit(visit);
    if (result.isSuccess) {
      final saved = result.dataOrNull!;
      final idx = _allVisits.indexWhere((v) => v.id == visit.id);
      if (idx != -1) {
        _allVisits[idx] = saved;
      }
      _filterVisitsSynchronously();
      await syncVisitReminders(saved);
    } else {
      _allVisits.removeWhere((v) => v.id == visit.id);
      _filterVisitsSynchronously();
    }
    return result;
  }

  /// Updates an existing visit
  Future<Result<Visit>> updateVisit(Visit visit) async {
    final deduped = visit.copyWith(
      relatedRecordIds: visit.relatedRecordIds.toSet().toList(),
    );
    final result = await _repository.updateVisit(deduped);
    if (result.isSuccess) {
      final saved = result.dataOrNull!;
      final idx = _allVisits.indexWhere((v) => v.id == saved.id);
      if (idx != -1) _allVisits[idx] = saved;
      final vIdx = _visits.indexWhere((v) => v.id == saved.id);
      if (vIdx != -1) _visits[vIdx] = saved;
      notifyListeners();
      await loadVisits(sortOrder: _sortOrder);
      if (saved.isDeleted) {
        await cancelVisitReminders(saved.id);
      } else {
        await syncVisitReminders(saved);
      }
    }
    return result;
  }

  /// Soft deletes a visit
  Future<Result<void>> deleteVisit(String visitId) async {
    final result = await _repository.deleteVisit(visitId);
    if (result.isSuccess) {
      _allVisits.removeWhere((v) => v.id == visitId);
      _visits.removeWhere((v) => v.id == visitId);
      notifyListeners();
      await loadVisits(sortOrder: _sortOrder);
      await cancelVisitReminders(visitId);
    }
    return result;
  }

  /// Synchronizes native reminders for an appointment/visit and its clinical follow-up.
  Future<void> syncVisitReminders(
    Visit visit, {
    List<Duration>? reminderOffsets,
    DateTime? customReminderTime,
    bool? isEnabled,
  }) async {
    try {
      if (visit.isDeleted) {
        await cancelVisitReminders(visit.id);
        return;
      }

      final enabled = isEnabled ?? visit.isReminderEnabled;

      if (!enabled) {
        await disableVisitReminders(visit.id);
        return;
      }

      // Cancel existing reminders first to ensure idempotency and prevent obsolete schedules
      await cancelVisitReminders(visit.id);

      // Resolve timeZone
      String timeZone = 'UTC';
      final currentScheduler = _scheduler;
      if (currentScheduler is ProductionNotificationScheduler) {
        timeZone = currentScheduler.notificationService.localTimeZone ?? 'UTC';
      } else if (_coordinator != null) {
        timeZone = _coordinator!.notificationService.localTimeZone ?? 'UTC';
      }

      final effectiveVisit = visit.copyWith(
        isReminderEnabled: enabled,
        customReminderTime: customReminderTime ?? visit.customReminderTime,
        reminderOffsetMinutes: reminderOffsets != null
            ? reminderOffsets.map((o) => o.inMinutes).toList()
            : visit.reminderOffsetMinutes,
      );

      if (_coordinator != null) {
        final definitions = effectiveVisit.toReminderDefinitions(
          timeZone: timeZone,
          defaultOffsets: reminderOffsets,
          customTime: customReminderTime,
        );
        for (final def in definitions) {
          await _coordinator!.onReminderSaved(def);
        }
      } else if (currentScheduler is ProductionNotificationScheduler) {
        final targetAptDate = effectiveVisit.safeVisitDate;
        if (targetAptDate.isAfter(DateTime.now())) {
          await currentScheduler.scheduleAppointmentReminders(
            appointmentId: effectiveVisit.id,
            title: effectiveVisit.title,
            appointmentDateTime: targetAptDate,
            subjectId: effectiveVisit.subjectId,
            doctorName: effectiveVisit.doctorName,
            reminderOffsets: reminderOffsets ??
                (effectiveVisit.reminderOffsetMinutes != null
                    ? effectiveVisit.reminderOffsetMinutes!
                        .map((m) => Duration(minutes: m))
                        .toList()
                    : const [Duration(hours: 1)]),
            customReminderTime:
                customReminderTime ?? effectiveVisit.customReminderTime,
            isEnabled: enabled,
          );
        }
        if (effectiveVisit.followUpDate != null &&
            effectiveVisit.followUpDate!.isAfter(DateTime.now())) {
          await currentScheduler.scheduleFollowUpReminders(
            visitId: effectiveVisit.id,
            title: effectiveVisit.title,
            followUpDateTime: effectiveVisit.followUpDate!,
            subjectId: effectiveVisit.subjectId,
            doctorName: effectiveVisit.doctorName,
            reminderOffsets: reminderOffsets ??
                (effectiveVisit.reminderOffsetMinutes != null
                    ? effectiveVisit.reminderOffsetMinutes!
                        .map((m) => Duration(minutes: m))
                        .toList()
                    : const [Duration(hours: 1)]),
            customReminderTime:
                customReminderTime ?? effectiveVisit.customReminderTime,
            isEnabled: enabled,
          );
        }
      }
    } catch (_) {
      // Non-blocking failure: scheduling notification must never crash visit workflows
    }
  }

  /// Cancels and deletes all scheduled reminders associated with [visitId].
  Future<void> cancelVisitReminders(String visitId) async {
    try {
      final currentScheduler = _scheduler;
      if (currentScheduler is ProductionNotificationScheduler) {
        await currentScheduler.cancelAppointmentReminders(visitId);
      } else if (_coordinator != null) {
        final repo = _coordinator!.repository;
        final all = await repo.getAllReminders();
        final targets = all
            .where((r) =>
                r.referenceId == visitId ||
                r.id.startsWith('apt-$visitId') ||
                r.id.startsWith('fup-$visitId'))
            .toList();
        for (final target in targets) {
          await _coordinator!.onReminderDeleted(target.id);
        }
      }
    } catch (_) {
      // Non-blocking
    }
  }

  /// Disables reminders associated with [visitId] without deleting their definitions.
  Future<void> disableVisitReminders(String visitId) async {
    try {
      final currentScheduler = _scheduler;
      if (currentScheduler is ProductionNotificationScheduler) {
        await currentScheduler.disableAppointmentReminders(visitId);
      } else if (_coordinator != null) {
        final repo = _coordinator!.repository;
        final all = await repo.getAllReminders();
        final targets = all
            .where((r) =>
                r.referenceId == visitId ||
                r.id.startsWith('apt-$visitId') ||
                r.id.startsWith('fup-$visitId'))
            .toList();
        for (final target in targets) {
          await _coordinator!.onReminderDisabled(target.id);
          await repo.saveReminder(target.copyWith(isEnabled: false));
        }
      }
    } catch (_) {
      // Non-blocking
    }
  }

  /// Re-enables reminders associated with [visitId] and replenishes notification occurrences.
  Future<void> enableVisitReminders(String visitId) async {
    try {
      final currentScheduler = _scheduler;
      if (currentScheduler is ProductionNotificationScheduler) {
        await currentScheduler.enableAppointmentReminders(visitId);
      } else if (_coordinator != null) {
        final repo = _coordinator!.repository;
        final all = await repo.getAllReminders();
        final targets = all
            .where((r) =>
                r.referenceId == visitId ||
                r.id.startsWith('apt-$visitId') ||
                r.id.startsWith('fup-$visitId'))
            .toList();
        for (final target in targets) {
          final reEnabled = target.copyWith(isEnabled: true);
          await repo.saveReminder(reEnabled);
          await _coordinator!.onReminderSaved(reEnabled);
        }
      }
    } catch (_) {
      // Non-blocking
    }
  }

  /// Fetches canonical MedicalRecord entities linked to a visit
  Future<List<MedicalRecord>> getRelatedRecords(String visitId) async {
    final result = await _repository.getRelatedRecords(visitId);
    return result.dataOrNull ?? [];
  }

  /// Automatically synchronizes or creates a corresponding Visit from a processed MedicalRecord.
  ///
  /// Guarantees:
  /// 1. Idempotency (no duplicate visits created on retries, restarts, or background updates).
  /// 2. Deterministic event date matching (uses verified medical event date, never upload timestamp).
  /// 3. Does NOT fabricate consultation visits for reports with ambiguous dates or only report issue dates.
  Future<Result<Visit?>> syncVisitFromMedicalRecord(MedicalRecord record) async {
    // 1. If record is deleted, delete/unlink visit
    if (record.isDeleted) {
      await deleteVisitBySourceRecordId(record.id);
      return const Result.success(null);
    }

    final ext = record.extractedData;

    // 2. Strict verified encounter date check:
    // Strictly requires verified encounter date from extraction:
    // Priority: encounterDate > consultationDate > appointmentDate > prescriptionDate > sampleDate > investigationDate > admissionDate
    // If no verified encounter date (or if ext is null, or only reportDate, or ambiguous): DO NOT create visit.
    if (ext == null || !ext.hasConfirmedEncounterDate || ext.isDateAmbiguous) {
      return const Result.success(null);
    }

    final eventDate = ext.encounterDate ??
        ext.consultationDate ??
        ext.appointmentDate ??
        ext.prescriptionDate ??
        ext.sampleDate ??
        ext.investigationDate ??
        ext.admissionDate;

    if (eventDate == null || !DateParser.isValidMedicalDate(eventDate)) {
      return const Result.success(null);
    }

    // 4. Map category to visitType
    final catLower = ext.documentCategory.toLowerCase();
    final isLab = catLower.contains('lab') || catLower.contains('diagnostic');
    String visitType = 'other';
    String defaultTitle = record.title.isNotEmpty ? record.title : 'Medical Visit';
    if (catLower.contains('prescription')) {
      visitType = 'prescription';
      if (defaultTitle == 'Medical Visit') {
        defaultTitle = ext.doctorName != null
            ? 'Prescription from ${ext.doctorName}'
            : 'Prescription';
      }
    } else if (isLab) {
      visitType = 'lab';
      if (defaultTitle == 'Medical Visit') {
        defaultTitle = ext.providerName != null
            ? 'Lab Test at ${ext.providerName}'
            : 'Diagnostic Test';
      }
    } else if (catLower.contains('consultation') || catLower.contains('doctor') || catLower.contains('opd')) {
      visitType = 'consultation';
      if (defaultTitle == 'Medical Visit') {
        defaultTitle = ext.doctorName != null
            ? 'Visited ${ext.doctorName}'
            : 'Doctor Consultation';
      }
    } else if (catLower.contains('discharge') || catLower.contains('hospital') || catLower.contains('admission')) {
      visitType = 'hospital';
      if (defaultTitle == 'Medical Visit') {
        defaultTitle = ext.providerName != null
            ? 'Hospital Stay at ${ext.providerName}'
            : 'Hospital Visit';
      }
    }

    final doctorName = ext.doctorName ?? record.doctorName;
    final hospitalName = ext.providerName ?? record.hospitalName;
    final specialty = ext.doctorSpeciality;
    final notes = ext.summary ?? record.description;
    final followUp = ext.followUpDate;

    // 5. Check Idempotency: find existing visit linked to this record
    Visit? existingVisit;
    for (final v in _allVisits) {
      if (v.sourceRecordId == record.id ||
          v.relatedRecordIds.contains(record.id) ||
          (record.linkedVisitId != null && v.id == record.linkedVisitId)) {
        existingVisit = v;
        break;
      }
    }

    if (existingVisit != null) {
      final isAutoVisit = existingVisit.sourceRecordId == record.id;
      final updatedVisit = existingVisit.copyWith(
        visitDate: eventDate,
        date: DateParser.formatDisplay(eventDate),
        title: isAutoVisit
            ? (record.title.isNotEmpty ? record.title : defaultTitle)
            : (existingVisit.title.isNotEmpty ? existingVisit.title : defaultTitle),
        doctorName: isAutoVisit
            ? (doctorName ?? existingVisit.doctorName)
            : (existingVisit.doctorName ?? doctorName),
        hospitalName: isAutoVisit
            ? (hospitalName ?? existingVisit.hospitalName)
            : (existingVisit.hospitalName ?? hospitalName),
        specialty: isAutoVisit
            ? (specialty ?? existingVisit.specialty)
            : (existingVisit.specialty ?? specialty),
        notes: isAutoVisit
            ? (notes ?? existingVisit.notes)
            : (existingVisit.notes ?? notes),
        followUpDate: existingVisit.followUpDate ?? followUp,
        visitType: existingVisit.visitType ?? visitType,
        sourceRecordId: record.id,
        relatedRecordIds: {...existingVisit.relatedRecordIds, record.id}.toList(),
      );
      await updateVisit(updatedVisit);
      return Result.success(updatedVisit);
    }

    // 6. Create new Visit
    final targetUserId = record.userId.isNotEmpty ? record.userId : _profileController.profile.id;
    final targetSubjectId = record.subjectId.isNotEmpty ? record.subjectId : _profileController.activeSubjectId;
    final targetProfileName = record.profileName.isNotEmpty ? record.profileName : _profileController.activeProfileName;

    final newVisit = Visit(
      id: UuidGenerator.v4(),
      userId: targetUserId,
      subjectId: targetSubjectId,
      profileName: targetProfileName,
      date: DateParser.formatDisplay(eventDate),
      visitDate: eventDate,
      title: defaultTitle,
      subtitle: record.recordType,
      doctorName: doctorName,
      specialty: specialty,
      hospitalName: hospitalName,
      notes: notes,
      followUpDate: followUp,
      visitType: visitType,
      sourceRecordId: record.id,
      relatedRecordIds: [record.id],
      createdAt: DateTime.now(),
    );

    final addRes = await addVisit(newVisit);
    if (addRes.isSuccess) {
      return Result.success(addRes.dataOrNull ?? newVisit);
    }
    return Result.failure(addRes.failureOrNull!);
  }

  /// Deletes or unlinks any visit associated with [sourceRecordId].
  Future<Result<void>> deleteVisitBySourceRecordId(String sourceRecordId) async {
    final toDelete = _allVisits.where((v) => v.sourceRecordId == sourceRecordId).toList();
    for (final v in toDelete) {
      await deleteVisit(v.id);
    }
    for (final v in _allVisits) {
      if (v.relatedRecordIds.contains(sourceRecordId)) {
        final updated = v.copyWith(
          relatedRecordIds: v.relatedRecordIds.where((id) => id != sourceRecordId).toList(),
        );
        await updateVisit(updated);
      }
    }
    return const Result.success(null);
  }

  /// Produces a unified chronological timeline merging visits and medical records
  /// for the active subject, strictly sorted newest first (timezone-safe).
  ///
  /// Guarantees idempotency and ensures that only confirmed or high-confidence
  /// clinical dates (encounter, prescription, report) generate timeline events.
  /// Upload timestamp (uploadedAt / createdAt) is strictly excluded from acting as an encounter date.
  List<TimelineItem> getTimelineItems({RecordsController? recordsController}) {
    final recCtrl = recordsController ?? RecordsController.instance;
    final List<TimelineItem> items = [];
    final seenIds = <String>{};
    final seenRecordIds = <String>{};

    // 1. Convert active subject visits (idempotent deduplication)
    for (final visit in _visits) {
      if (!seenIds.add(visit.id)) continue;
      if (visit.sourceRecordId != null && visit.sourceRecordId!.isNotEmpty) {
        seenRecordIds.add(visit.sourceRecordId!);
      }
      items.add(
        TimelineItem(
          id: visit.id,
          type: TimelineItemType.visit,
          date: visit.safeVisitDate,
          displayDate: DateParser.formatDisplay(visit.safeVisitDate),
          title: visit.title,
          subtitle: visit.subtitle,
          icon: Icons.local_hospital_rounded,
          visit: visit,
        ),
      );
    }

    // 2. Convert active subject medical records with confirmed/valid clinical dates
    for (final record in recCtrl.records) {
      if (record.isDeleted) continue;
      if (seenRecordIds.contains(record.id) ||
          (record.linkedVisitId != null && seenIds.contains(record.linkedVisitId))) {
        // Medical record is already represented by its linked visit on the health timeline
        continue;
      }
      if (!seenIds.add(record.id)) continue;

      // Strictly evaluate clinical date without falling back to upload date (createdAt)
      final clinicalDate = record.effectiveMedicalDate ?? DateParser.parse(record.date);
      if (clinicalDate == null) {
        // Document without a verified clinical encounter date does not fabricate a timeline event
        continue;
      }

      items.add(
        TimelineItem(
          id: record.id,
          type: TimelineItemType.record,
          date: clinicalDate,
          displayDate: DateParser.formatDisplay(clinicalDate),
          title: record.title,
          subtitle: record.recordType,
          icon: Icons.folder_open_outlined,
          record: record,
        ),
      );
    }

    // 3. Sort chronologically newest first
    items.sort((a, b) => b.date.compareTo(a.date));
    return items;
  }

  @override
  void dispose() {
    _profileController.removeListener(_onProfileChanged);
    super.dispose();
  }
}
