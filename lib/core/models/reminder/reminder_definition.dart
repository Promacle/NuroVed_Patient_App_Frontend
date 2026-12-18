import 'package:flutter/foundation.dart';
import '../../utils/uuid_generator.dart';
import 'recurrence_rule.dart';

/// Clinical and functional category of the reminder.
enum ReminderType {
  /// Medication schedule or dose reminder.
  medicine,

  /// Meal time, dietary plan, or hydration reminder.
  meal,

  /// General health routine (e.g. exercise, sleep, vitals check).
  routine,

  /// Doctor consultation, clinic visit, or diagnostic follow-up.
  appointment,

  /// Custom patient or caregiver reminder.
  custom,
}

/// Strongly-typed, serializable domain model representing the master configuration of a reminder.
@immutable
class ReminderDefinition {
  static const int currentSchemaVersion = 1;

  final String id;
  final ReminderType type;
  final String referenceId;
  final String subjectId;
  final String title;
  final String body;
  final String timeZone;
  final RecurrenceRule recurrence;
  final bool isEnabled;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int schemaVersion;
  final Map<String, dynamic> metadata;

  const ReminderDefinition({
    required this.id,
    required this.type,
    required this.referenceId,
    required this.subjectId,
    required this.title,
    required this.body,
    required this.timeZone,
    required this.recurrence,
    this.isEnabled = true,
    required this.createdAt,
    required this.updatedAt,
    this.schemaVersion = currentSchemaVersion,
    this.metadata = const {},
  });

  /// Factory creating a new [ReminderDefinition] with defaults and auto-generated UUID.
  factory ReminderDefinition.create({
    String? id,
    required ReminderType type,
    required String referenceId,
    required String subjectId,
    required String title,
    required String body,
    required String timeZone,
    required RecurrenceRule recurrence,
    bool isEnabled = true,
    Map<String, dynamic> metadata = const {},
  }) {
    final now = DateTime.now();
    return ReminderDefinition(
      id: id ?? UuidGenerator.v4(),
      type: type,
      referenceId: referenceId,
      subjectId: subjectId,
      title: title,
      body: body,
      timeZone: timeZone,
      recurrence: recurrence,
      isEnabled: isEnabled,
      createdAt: now,
      updatedAt: now,
      schemaVersion: currentSchemaVersion,
      metadata: metadata,
    );
  }

  ReminderDefinition copyWith({
    String? id,
    ReminderType? type,
    String? referenceId,
    String? subjectId,
    String? title,
    String? body,
    String? timeZone,
    RecurrenceRule? recurrence,
    bool? isEnabled,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? schemaVersion,
    Map<String, dynamic>? metadata,
  }) {
    return ReminderDefinition(
      id: id ?? this.id,
      type: type ?? this.type,
      referenceId: referenceId ?? this.referenceId,
      subjectId: subjectId ?? this.subjectId,
      title: title ?? this.title,
      body: body ?? this.body,
      timeZone: timeZone ?? this.timeZone,
      recurrence: recurrence ?? this.recurrence,
      isEnabled: isEnabled ?? this.isEnabled,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      schemaVersion: schemaVersion ?? this.schemaVersion,
      metadata: metadata ?? this.metadata,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'type': type.name,
      'reference_id': referenceId,
      'subject_id': subjectId,
      'title': title,
      'body': body,
      'timezone': timeZone,
      'recurrence': recurrence.toMap(),
      'is_enabled': isEnabled,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'schema_version': schemaVersion,
      'metadata': metadata,
    };
  }

  factory ReminderDefinition.fromMap(Map<String, dynamic> map) {
    ReminderType parsedType = ReminderType.medicine;
    if (map['type'] != null) {
      final name = map['type'].toString().toLowerCase();
      parsedType = ReminderType.values.firstWhere(
        (t) => t.name.toLowerCase() == name,
        orElse: () => ReminderType.medicine,
      );
    }

    final rawRecurrence = map['recurrence'] as Map<dynamic, dynamic>? ?? {};
    final recurrence = RecurrenceRule.fromMap(Map<String, dynamic>.from(rawRecurrence));

    return ReminderDefinition(
      id: map['id']?.toString() ?? UuidGenerator.v4(),
      type: parsedType,
      referenceId: map['reference_id']?.toString() ?? '',
      subjectId: map['subject_id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      body: map['body']?.toString() ?? '',
      timeZone: map['timezone']?.toString() ?? 'UTC',
      recurrence: recurrence,
      isEnabled: map['is_enabled'] != false,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? DateTime.now(),
      schemaVersion: (map['schema_version'] as num?)?.toInt() ?? currentSchemaVersion,
      metadata: map['metadata'] is Map ? Map<String, dynamic>.from(map['metadata'] as Map) : {},
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderDefinition &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          type == other.type &&
          referenceId == other.referenceId &&
          subjectId == other.subjectId &&
          title == other.title &&
          body == other.body &&
          timeZone == other.timeZone &&
          recurrence == other.recurrence &&
          isEnabled == other.isEnabled &&
          schemaVersion == other.schemaVersion;

  @override
  int get hashCode =>
      id.hashCode ^
      type.hashCode ^
      referenceId.hashCode ^
      subjectId.hashCode ^
      title.hashCode ^
      body.hashCode ^
      timeZone.hashCode ^
      recurrence.hashCode ^
      isEnabled.hashCode ^
      schemaVersion.hashCode;
}
