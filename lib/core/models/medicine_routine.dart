import 'package:flutter/foundation.dart';
import '../utils/uuid_generator.dart';
import 'reminder/recurrence_rule.dart';
import 'reminder/reminder_definition.dart';
import 'reminder/wall_clock_time.dart';

/// Indicates whether a medication routine was entered directly by the patient
/// or was verified through an authorized clinical prescription.
enum RoutineSource { selfEntered, verifiedPrescription }

/// Strongly-typed immutable domain model for medication schedule and routines.
@immutable
class MedicineRoutine {
  final String id;
  final String subjectId;
  final String profileName;
  final String medicineName;
  final String instruction;
  final bool isCompleted;
  final String? time;
  final String? dosage;
  final RoutineSource source;
  final DateTime? createdAt;
  final DateTime? deletedAt;
  final List<WallClockTime>? doseTimes;
  final RecurrenceFrequency? frequency;
  final List<int>? daysOfWeek;
  final DateTime? startDate;
  final DateTime? endDate;
  final bool isEnabled;

  const MedicineRoutine({
    required this.id,
    this.subjectId = '',
    required this.profileName,
    required this.medicineName,
    required this.instruction,
    this.isCompleted = false,
    this.time,
    this.dosage,
    this.source = RoutineSource.selfEntered,
    this.createdAt,
    this.deletedAt,
    this.doseTimes,
    this.frequency,
    this.daysOfWeek,
    this.startDate,
    this.endDate,
    this.isEnabled = true,
  });

  bool get isDeleted => deletedAt != null;

  String get sourceDisplayName {
    switch (source) {
      case RoutineSource.verifiedPrescription:
        return 'Verified Prescription';
      case RoutineSource.selfEntered:
        return 'Self-Entered';
    }
  }

  MedicineRoutine copyWith({
    String? id,
    String? subjectId,
    String? profileName,
    String? medicineName,
    String? instruction,
    bool? isCompleted,
    String? time,
    String? dosage,
    RoutineSource? source,
    DateTime? createdAt,
    DateTime? deletedAt,
    List<WallClockTime>? doseTimes,
    RecurrenceFrequency? frequency,
    List<int>? daysOfWeek,
    DateTime? startDate,
    DateTime? endDate,
    bool? isEnabled,
  }) {
    return MedicineRoutine(
      id: id ?? this.id,
      subjectId: subjectId ?? this.subjectId,
      profileName: profileName ?? this.profileName,
      medicineName: medicineName ?? this.medicineName,
      instruction: instruction ?? this.instruction,
      isCompleted: isCompleted ?? this.isCompleted,
      time: time ?? this.time,
      dosage: dosage ?? this.dosage,
      source: source ?? this.source,
      createdAt: createdAt ?? this.createdAt,
      deletedAt: deletedAt ?? this.deletedAt,
      doseTimes: doseTimes ?? this.doseTimes,
      frequency: frequency ?? this.frequency,
      daysOfWeek: daysOfWeek ?? this.daysOfWeek,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      isEnabled: isEnabled ?? this.isEnabled,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'subject_id': subjectId,
      'profile': profileName,
      'name': medicineName,
      'medicine_name': medicineName,
      'instruction': instruction,
      'isCompleted': isCompleted,
      'time': time,
      'dosage': dosage,
      'source': source.name,
      'source_display': sourceDisplayName,
      'created_at': createdAt?.toIso8601String(),
      'deleted_at': deletedAt?.toIso8601String(),
      'dose_times': doseTimes?.map((t) => t.toMap()).toList(),
      'frequency': frequency?.name,
      'days_of_week': daysOfWeek,
      'start_date': startDate?.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'is_enabled': isEnabled,
    };
  }

  factory MedicineRoutine.fromMap(Map<String, dynamic> map) {
    RoutineSource parsedSource = RoutineSource.selfEntered;
    final rawSource = map['source']?.toString().toLowerCase();
    if (rawSource == 'verifiedprescription' ||
        rawSource == 'verified_prescription' ||
        rawSource == 'prescription') {
      parsedSource = RoutineSource.verifiedPrescription;
    }

    RecurrenceFrequency? parsedFreq;
    if (map['frequency'] != null) {
      final freqStr = map['frequency'].toString().toLowerCase();
      parsedFreq = RecurrenceFrequency.values.firstWhere(
        (f) => f.name.toLowerCase() == freqStr,
        orElse: () => RecurrenceFrequency.daily,
      );
    }

    List<WallClockTime>? parsedDoseTimes;
    if (map['dose_times'] is List) {
      parsedDoseTimes = (map['dose_times'] as List)
          .whereType<Map>()
          .map((m) => WallClockTime.fromMap(Map<String, dynamic>.from(m)))
          .toList();
    }

    List<int>? parsedDaysOfWeek;
    if (map['days_of_week'] is List) {
      parsedDaysOfWeek = (map['days_of_week'] as List)
          .whereType<num>()
          .map((n) => n.toInt())
          .toList();
    }

    return MedicineRoutine(
      id: map['id']?.toString() ?? UuidGenerator.v4(),
      subjectId: (map['subject_id'] ?? map['subjectId'])?.toString() ?? '',
      profileName:
          (map['profile'] ?? map['profile_name'])?.toString() ?? 'Self',
      medicineName:
          (map['name'] ?? map['medicine_name'])?.toString() ?? 'Medicine',
      instruction: map['instruction']?.toString() ?? '',
      isCompleted: map['isCompleted'] == true,
      time: map['time']?.toString(),
      dosage: map['dosage']?.toString(),
      source: parsedSource,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      deletedAt: map['deleted_at'] != null
          ? DateTime.tryParse(map['deleted_at'].toString())
          : null,
      doseTimes: parsedDoseTimes,
      frequency: parsedFreq,
      daysOfWeek: parsedDaysOfWeek,
      startDate: map['start_date'] != null
          ? DateTime.tryParse(map['start_date'].toString())
          : null,
      endDate: map['end_date'] != null
          ? DateTime.tryParse(map['end_date'].toString())
          : null,
      isEnabled: map['is_enabled'] != false,
    );
  }

  /// Converts this [MedicineRoutine] into a persistent [ReminderDefinition].
  ReminderDefinition toReminderDefinition({required String timeZone}) {
    final times = (doseTimes != null && doseTimes!.isNotEmpty)
        ? doseTimes!
        : const [WallClockTime(hour: 8, minute: 0)];

    final effectiveFreq = frequency ?? RecurrenceFrequency.daily;
    final effectiveStart = startDate ?? createdAt ?? DateTime.now();

    RecurrenceRule rule;
    switch (effectiveFreq) {
      case RecurrenceFrequency.none:
        rule = RecurrenceRule.oneTime(dateTime: effectiveStart);
        break;
      case RecurrenceFrequency.selectedDays:
        rule = RecurrenceRule.selectedDays(
          daysOfWeek: daysOfWeek ?? [DateTime.monday, DateTime.wednesday, DateTime.friday],
          times: times,
          startDate: effectiveStart,
          endDate: endDate,
        );
        break;
      case RecurrenceFrequency.daily:
      default:
        rule = RecurrenceRule.daily(
          times: times,
          startDate: effectiveStart,
          endDate: endDate,
        );
        break;
    }

    return ReminderDefinition.create(
      id: id,
      type: ReminderType.medicine,
      referenceId: id,
      subjectId: subjectId,
      title: 'Medication: $medicineName',
      body: [
        if (dosage != null && dosage!.isNotEmpty) dosage,
        if (time != null && time!.isNotEmpty) time,
        if (instruction.isNotEmpty) instruction,
      ].join(' * '),
      timeZone: timeZone,
      recurrence: rule,
      isEnabled: isEnabled,
      metadata: {
        'profile_name': profileName,
        'source': source.name,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MedicineRoutine &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          subjectId == other.subjectId &&
          medicineName == other.medicineName &&
          instruction == other.instruction &&
          isCompleted == other.isCompleted &&
          source == other.source &&
          deletedAt == other.deletedAt;

  @override
  int get hashCode =>
      id.hashCode ^
      subjectId.hashCode ^
      medicineName.hashCode ^
      instruction.hashCode ^
      isCompleted.hashCode ^
      source.hashCode ^
      deletedAt.hashCode;

  @override
  String toString() =>
      'MedicineRoutine(id: $id, subjectId: $subjectId, name: $medicineName, source: ${source.name}, isCompleted: $isCompleted)';
}
