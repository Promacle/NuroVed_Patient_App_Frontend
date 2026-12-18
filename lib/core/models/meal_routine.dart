import 'package:flutter/foundation.dart';

import '../utils/uuid_generator.dart';
import 'reminder/recurrence_rule.dart';
import 'reminder/reminder_definition.dart';
import 'reminder/wall_clock_time.dart';

/// Strongly-typed immutable domain model for scheduled meal and dietary routines.
@immutable
class MealRoutine {
  final String id;
  final String subjectId;
  final String title;
  final String mealType;
  final String? time;
  final String mealName;
  final String? calories;
  final List<String> ingredients;
  final bool isCompleted;
  final bool isEnabled;
  final List<WallClockTime>? doseTimes;
  final RecurrenceFrequency? frequency;
  final List<int>? daysOfWeek;
  final DateTime? startDate;
  final DateTime? endDate;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const MealRoutine({
    required this.id,
    this.subjectId = '',
    required this.title,
    this.mealType = 'custom',
    this.time,
    this.mealName = '',
    this.calories,
    this.ingredients = const [],
    this.isCompleted = false,
    this.isEnabled = true,
    this.doseTimes,
    this.frequency,
    this.daysOfWeek,
    this.startDate,
    this.endDate,
    this.createdAt,
    this.updatedAt,
  });

  MealRoutine copyWith({
    String? id,
    String? subjectId,
    String? title,
    String? mealType,
    String? time,
    String? mealName,
    String? calories,
    List<String>? ingredients,
    bool? isCompleted,
    bool? isEnabled,
    List<WallClockTime>? doseTimes,
    RecurrenceFrequency? frequency,
    List<int>? daysOfWeek,
    DateTime? startDate,
    DateTime? endDate,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return MealRoutine(
      id: id ?? this.id,
      subjectId: subjectId ?? this.subjectId,
      title: title ?? this.title,
      mealType: mealType ?? this.mealType,
      time: time ?? this.time,
      mealName: mealName ?? this.mealName,
      calories: calories ?? this.calories,
      ingredients: ingredients ?? this.ingredients,
      isCompleted: isCompleted ?? this.isCompleted,
      isEnabled: isEnabled ?? this.isEnabled,
      doseTimes: doseTimes ?? this.doseTimes,
      frequency: frequency ?? this.frequency,
      daysOfWeek: daysOfWeek ?? this.daysOfWeek,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'subject_id': subjectId,
      'title': title,
      'meal_type': mealType,
      'time': time,
      'mealName': mealName,
      'meal_name': mealName,
      'calories': calories,
      'ingredients': ingredients,
      'isCompleted': isCompleted,
      'is_enabled': isEnabled,
      'dose_times': doseTimes?.map((t) => t.toMap()).toList(),
      'frequency': frequency?.name,
      'days_of_week': daysOfWeek,
      'start_date': startDate?.toIso8601String(),
      'end_date': endDate?.toIso8601String(),
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  factory MealRoutine.fromMap(Map<String, dynamic> map) {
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
    } else if (map['doseTimes'] is List<WallClockTime>) {
      parsedDoseTimes = map['doseTimes'] as List<WallClockTime>;
    }

    List<int>? parsedDaysOfWeek;
    if (map['days_of_week'] is List) {
      parsedDaysOfWeek = (map['days_of_week'] as List)
          .whereType<num>()
          .map((n) => n.toInt())
          .toList();
    } else if (map['daysOfWeek'] is List) {
      parsedDaysOfWeek = (map['daysOfWeek'] as List)
          .whereType<num>()
          .map((n) => n.toInt())
          .toList();
    }

    List<String> parsedIngredients = const [];
    if (map['ingredients'] is List) {
      parsedIngredients =
          (map['ingredients'] as List).map((e) => e.toString()).toList();
    }

    return MealRoutine(
      id: map['id']?.toString() ?? UuidGenerator.v4(),
      subjectId: (map['subject_id'] ?? map['subjectId'])?.toString() ?? '',
      title: map['title']?.toString() ?? 'Meal',
      mealType: (map['meal_type'] ?? map['mealType'])?.toString() ?? 'custom',
      time: map['time']?.toString(),
      mealName: (map['mealName'] ?? map['meal_name'])?.toString() ?? '',
      calories: map['calories']?.toString(),
      ingredients: parsedIngredients,
      isCompleted: map['isCompleted'] == true,
      isEnabled: map['is_enabled'] != false && map['isEnabled'] != false,
      doseTimes: parsedDoseTimes,
      frequency: parsedFreq,
      daysOfWeek: parsedDaysOfWeek,
      startDate: map['start_date'] != null
          ? DateTime.tryParse(map['start_date'].toString())
          : (map['startDate'] is DateTime ? map['startDate'] as DateTime : null),
      endDate: map['end_date'] != null
          ? DateTime.tryParse(map['end_date'].toString())
          : (map['endDate'] is DateTime ? map['endDate'] as DateTime : null),
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString())
          : null,
      updatedAt: map['updated_at'] != null
          ? DateTime.tryParse(map['updated_at'].toString())
          : null,
    );
  }

  /// Converts this [MealRoutine] into a persistent [ReminderDefinition].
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

    final cleanTitle = 'Meal Reminder: $title';
    final cleanBody = mealName.isNotEmpty
        ? 'Time for $title: $mealName'
        : 'Time for your scheduled $title';

    return ReminderDefinition.create(
      id: id,
      type: ReminderType.meal,
      referenceId: id,
      subjectId: subjectId,
      title: cleanTitle,
      body: cleanBody,
      timeZone: timeZone,
      recurrence: rule,
      isEnabled: isEnabled,
      metadata: {
        'meal_type': mealType,
        'meal_name': mealName,
        'routine_title': title,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MealRoutine &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          subjectId == other.subjectId &&
          title == other.title &&
          mealName == other.mealName &&
          isCompleted == other.isCompleted &&
          isEnabled == other.isEnabled;

  @override
  int get hashCode =>
      id.hashCode ^
      subjectId.hashCode ^
      title.hashCode ^
      mealName.hashCode ^
      isCompleted.hashCode ^
      isEnabled.hashCode;

  @override
  String toString() =>
      'MealRoutine(id: $id, subjectId: $subjectId, title: $title, mealName: $mealName, isCompleted: $isCompleted, isEnabled: $isEnabled)';
}
