import 'package:flutter/material.dart';

import '../../../core/models/meal_routine.dart';
import '../../../core/models/medicine_routine.dart';
import '../../../core/models/reminder/recurrence_rule.dart';
import '../../../core/models/reminder/reminder_definition.dart';
import '../../../core/models/reminder/wall_clock_time.dart';
import '../../../core/services/fake_notification_scheduler.dart';
import '../../../core/services/notification_scheduler.dart';
import '../../../core/services/production_notification_scheduler.dart';
import '../../../core/services/reminder/reminder_scheduling_coordinator.dart';
import '../../../core/utils/uuid_generator.dart';
import '../../profile/controllers/profile_controller.dart';

class RoutineController extends ChangeNotifier {
  static final RoutineController _instance = RoutineController._internal();
  factory RoutineController() => _instance;

  NotificationScheduler _scheduler = ProductionNotificationScheduler.instance;
  NotificationScheduler get scheduler => _scheduler;

  ReminderSchedulingCoordinator? _coordinator = ReminderSchedulingCoordinator.instance;
  ReminderSchedulingCoordinator? get coordinator => _coordinator;

  void setScheduler(NotificationScheduler scheduler) {
    _scheduler = scheduler;
  }

  void setCoordinator(ReminderSchedulingCoordinator? coordinator) {
    _coordinator = coordinator;
  }

  RoutineController._internal() {
    _attachProfileListener();
    _initializeProfile(_profileController.activeSubjectId);
  }

  void _attachProfileListener() {
    ProfileController.instance.removeListener(_onProfileChanged);
    ProfileController.instance.addListener(_onProfileChanged);
  }

  static void resetForTesting({
    NotificationScheduler? scheduler,
    ReminderSchedulingCoordinator? coordinator,
  }) {
    _instance._medicinesPerSubject.clear();
    _instance._mealsPerSubject.clear();
    _instance._currentSubjectId = null;
    _instance.progress = 0.0;
    _instance.progressText = "0/0 Completed";
    _instance._scheduler = scheduler ?? FakeNotificationScheduler();
    _instance._coordinator = coordinator;
    _instance._attachProfileListener();
    _instance._initializeProfile(ProfileController.instance.activeSubjectId);
  }

  ProfileController get _profileController => ProfileController.instance;

  String selectedTab = "Routines";
  String? _currentSubjectId;

  // Data storage per subject UUID
  final Map<String, List<Map<String, dynamic>>> _medicinesPerSubject = {};
  final Map<String, List<Map<String, dynamic>>> _mealsPerSubject = {};

  double progress = 0.0;
  String progressText = "0/0 Completed";

  List<Map<String, dynamic>> get medicines =>
      _medicinesPerSubject[_currentSubjectId ??
          _profileController.activeSubjectId] ??
      [];

  List<Map<String, dynamic>> get meals =>
      _mealsPerSubject[_currentSubjectId ??
          _profileController.activeSubjectId] ??
      [];

  void _onProfileChanged() {
    final activeId = _profileController.activeSubjectId;
    if (_currentSubjectId != activeId) {
      setSubject(activeId);
    }
  }

  void _initializeProfile(String subjectId) {
    if (!_medicinesPerSubject.containsKey(subjectId)) {
      // Default diabetic routine only for primary user
      if (subjectId == _profileController.profile.id) {
        _medicinesPerSubject[subjectId] = [
          {
            "id": "med-default-1",
            "subjectId": subjectId,
            "name": "Atorvastatin 10mg",
            "dosage": "10mg",
            "instruction": "1 tablet * 09:00 * Take Before bed",
            "source": RoutineSource.verifiedPrescription.name,
            "source_display": "Verified Prescription",
            "isCompleted": false,
          },
          {
            "id": "med-default-2",
            "subjectId": subjectId,
            "name": "Aspirin 75mg",
            "dosage": "75mg",
            "instruction": "1 tablet * 09:00 * Take after lunch",
            "source": RoutineSource.verifiedPrescription.name,
            "source_display": "Verified Prescription",
            "isCompleted": false,
          },
          {
            "id": "med-default-3",
            "subjectId": subjectId,
            "name": "Metformin 500mg",
            "dosage": "500mg",
            "instruction": "1 tablet * 08:00 * Take with breakfast",
            "source": RoutineSource.verifiedPrescription.name,
            "source_display": "Verified Prescription",
            "isCompleted": true,
          },
        ];
      } else {
        // Family members start with clean, isolated schedule
        _medicinesPerSubject[subjectId] = [];
      }
    }

    if (!_mealsPerSubject.containsKey(subjectId)) {
      if (subjectId == _profileController.profile.id) {
        _mealsPerSubject[subjectId] = [
          {
            "id": "meal-default-breakfast-$subjectId",
            "subjectId": subjectId,
            "title": "Breakfast",
            "mealType": "breakfast",
            "time": "Morning * 08:00 AM",
            "mealName": "Oatmeal with Almond Milk",
            "calories": "350 Calories",
            "ingredients": ["rolled oats", "almond milk"],
            "isCompleted": false,
            "isEnabled": true,
          },
          {
            "id": "meal-default-lunch-$subjectId",
            "subjectId": subjectId,
            "title": "Lunch",
            "mealType": "lunch",
            "time": "Afternoon * 01:00 PM",
            "mealName": "Vegetable Salad & Lentils",
            "calories": "400 Calories",
            "ingredients": ["cucumber", "tomato", "boiled lentils"],
            "isCompleted": false,
            "isEnabled": true,
          },
        ];
      } else {
        _mealsPerSubject[subjectId] = [];
      }
    }

    _recalculateProgress();
  }

  void setSubject(String subjectId) {
    _currentSubjectId = subjectId;
    _initializeProfile(subjectId);
    notifyListeners();
  }

  /// Backward-compatible setProfile by name
  void setProfile(String name) {
    _profileController.switchSubjectByName(name);
  }

  void toggleMedicine(int index) {
    final list = medicines;
    if (index >= 0 && index < list.length) {
      list[index]['isCompleted'] = !(list[index]['isCompleted'] == true);
      _recalculateProgress();
      notifyListeners();
    }
  }

  void addMedicine(dynamic nameOrMap, [String? instruction]) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    if (!_medicinesPerSubject.containsKey(subjectId)) {
      _medicinesPerSubject[subjectId] = [];
    }

    final Map<String, dynamic> map;
    if (nameOrMap is Map<String, dynamic>) {
      map = Map<String, dynamic>.from(nameOrMap);
      map['id'] ??= UuidGenerator.v4();
      map['subjectId'] = subjectId;
      map['source'] ??= RoutineSource.selfEntered.name;
      map['source_display'] ??=
          (map['source'] == RoutineSource.verifiedPrescription.name
          ? "Verified Prescription"
          : "Self-Entered");
      map['isCompleted'] ??= false;
      map['isEnabled'] ??= true;
      _medicinesPerSubject[subjectId]!.add(map);
    } else {
      map = {
        "id": UuidGenerator.v4(),
        "subjectId": subjectId,
        "name": nameOrMap.toString(),
        "instruction": instruction ?? "",
        "source": RoutineSource.selfEntered.name,
        "source_display": "Self-Entered",
        "isCompleted": false,
        "isEnabled": true,
      };
      _medicinesPerSubject[subjectId]!.add(map);
    }

    _recalculateProgress();
    notifyListeners();

    _syncMedicineReminder(map);
  }

  void updateMedicine(int index, Map<String, dynamic> updated) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _medicinesPerSubject[subjectId];
    if (list != null && index >= 0 && index < list.length) {
      final existing = list[index];
      list[index] = {...existing, ...updated, 'subjectId': subjectId};
      _recalculateProgress();
      notifyListeners();

      final updatedMed = list[index];
      if (updatedMed['isEnabled'] == false || updatedMed['is_enabled'] == false) {
        final id = updatedMed['id']?.toString();
        if (id != null) {
          _coordinator?.onReminderDisabled(id);
        }
      } else {
        _syncMedicineReminder(updatedMed);
      }
    }
  }

  void deleteMedicine(int index) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _medicinesPerSubject[subjectId];
    if (list != null && index >= 0 && index < list.length) {
      final removed = list.removeAt(index);
      _recalculateProgress();
      notifyListeners();

      final medId = removed['id']?.toString();
      if (medId != null) {
        _coordinator?.onReminderDeleted(medId);
        _scheduler.cancelReminder(medId);
      }
    }
  }

  void deleteMedicineById(String id) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _medicinesPerSubject[subjectId];
    if (list != null) {
      list.removeWhere((m) => m['id'] == id);
      _recalculateProgress();
      notifyListeners();

      _coordinator?.onReminderDeleted(id);
      _scheduler.cancelReminder(id);
    }
  }

  /// Parses 12-hour or 24-hour time strings (e.g. '08:00 AM', '14:30', '1 tablet * 09:00') into [WallClockTime].
  static WallClockTime? parseTimeString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final cleaned = raw.trim();
    final isPm = RegExp(r'\bpm\b', caseSensitive: false).hasMatch(cleaned);
    final isAm = RegExp(r'\bam\b', caseSensitive: false).hasMatch(cleaned);
    final match = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(cleaned);
    if (match == null) return null;
    var hour = int.tryParse(match.group(1)!) ?? 8;
    final minute = int.tryParse(match.group(2)!) ?? 0;
    if (isPm && hour < 12) {
      hour += 12;
    } else if (isAm && hour == 12) {
      hour = 0;
    }
    return WallClockTime(hour: hour, minute: minute);
  }

  /// Synchronizes a medicine routine entry with the persistent reminder coordinator.
  Future<void> syncMedicineReminder(Map<String, dynamic> map) => _syncMedicineReminder(map);

  Future<void> _syncMedicineReminder(Map<String, dynamic> map) async {
    final medId = map['id']?.toString();
    if (medId == null) return;

    final isEnabled = map['isEnabled'] != false && map['is_enabled'] != false;
    if (!isEnabled) {
      await _coordinator?.onReminderDisabled(medId);
      return;
    }

    final subjectId = map['subjectId']?.toString() ??
        map['subject_id']?.toString() ??
        _currentSubjectId ??
        _profileController.activeSubjectId;

    final name = (map['name'] ?? map['medicine_name'] ?? 'Medicine').toString();
    final dosage = map['dosage']?.toString();
    final timeStr = map['time']?.toString();
    final instruction = map['instruction']?.toString() ?? '';

    // Parse dose times
    List<WallClockTime> doseTimes = [];
    if (map['doseTimes'] is List<WallClockTime>) {
      doseTimes = map['doseTimes'] as List<WallClockTime>;
    } else if (map['dose_times'] is List) {
      doseTimes = (map['dose_times'] as List)
          .whereType<Map>()
          .map((m) => WallClockTime.fromMap(Map<String, dynamic>.from(m)))
          .toList();
    } else if (map['timesOfDay'] is List) {
      doseTimes = (map['timesOfDay'] as List).map((t) {
        if (t is WallClockTime) return t;
        if (t is Map) return WallClockTime.fromMap(Map<String, dynamic>.from(t));
        return parseTimeString(t.toString()) ?? const WallClockTime(hour: 8, minute: 0);
      }).toList();
    } else if (timeStr != null) {
      final parsed = parseTimeString(timeStr);
      if (parsed != null) doseTimes.add(parsed);
    } else if (instruction.isNotEmpty) {
      final parsed = parseTimeString(instruction);
      if (parsed != null) doseTimes.add(parsed);
    }

    if (doseTimes.isEmpty) {
      doseTimes = const [WallClockTime(hour: 8, minute: 0)];
    }

    // Determine recurrence
    final freqRaw = map['frequency']?.toString().toLowerCase();
    final startDate = map['startDate'] is DateTime
        ? map['startDate'] as DateTime
        : (map['start_date'] != null
            ? DateTime.tryParse(map['start_date'].toString())
            : null) ??
          DateTime.now();
    final endDate = map['endDate'] is DateTime
        ? map['endDate'] as DateTime
        : (map['end_date'] != null
            ? DateTime.tryParse(map['end_date'].toString())
            : null);

    RecurrenceRule recurrence;
    if (freqRaw == 'none' || map['isOneTime'] == true) {
      recurrence = RecurrenceRule.oneTime(
        dateTime: DateTime(
          startDate.year,
          startDate.month,
          startDate.day,
          doseTimes.first.hour,
          doseTimes.first.minute,
        ),
      );
    } else if (freqRaw == 'selecteddays' || map['daysOfWeek'] is List || map['days_of_week'] is List) {
      final rawDays = (map['daysOfWeek'] ?? map['days_of_week']) as List? ?? [DateTime.monday, DateTime.wednesday, DateTime.friday];
      final days = rawDays.map((d) => (d as num).toInt()).toList();
      recurrence = RecurrenceRule.selectedDays(
        daysOfWeek: days,
        times: doseTimes,
        startDate: startDate,
        endDate: endDate,
      );
    } else {
      recurrence = RecurrenceRule.daily(
        times: doseTimes,
        startDate: startDate,
        endDate: endDate,
      );
    }

    final bodyParts = [
      if (dosage != null && dosage.isNotEmpty) dosage,
      if (timeStr != null && timeStr.isNotEmpty) timeStr,
      if (instruction.isNotEmpty) instruction,
    ];

    String timeZone = 'UTC';
    final currentScheduler = _scheduler;
    if (currentScheduler is ProductionNotificationScheduler) {
      timeZone = currentScheduler.notificationService.localTimeZone ?? 'UTC';
    }

    final reminder = ReminderDefinition.create(
      id: medId,
      type: ReminderType.medicine,
      referenceId: medId,
      subjectId: subjectId,
      title: 'Medication: $name',
      body: bodyParts.isNotEmpty ? bodyParts.join(' * ') : 'Time for your medication dose.',
      timeZone: timeZone,
      recurrence: recurrence,
      isEnabled: isEnabled,
      metadata: {
        'source': map['source'] ?? RoutineSource.selfEntered.name,
      },
    );

    if (_coordinator != null) {
      await _coordinator!.onReminderSaved(reminder);
    }
  }

  void intakeMeal(String titleOrId) {
    final index = meals.indexWhere((m) => m['title'] == titleOrId || m['id'] == titleOrId);
    if (index != -1 && !meals[index]['isCompleted']) {
      meals[index]['isCompleted'] = true;
      _recalculateProgress();
      notifyListeners();
    }
  }

  void toggleMeal(int index) {
    final list = meals;
    if (index >= 0 && index < list.length) {
      list[index]['isCompleted'] = !(list[index]['isCompleted'] == true);
      _recalculateProgress();
      notifyListeners();
    }
  }

  void addMeal(dynamic mealOrMap) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    if (!_mealsPerSubject.containsKey(subjectId)) {
      _mealsPerSubject[subjectId] = [];
    }

    final Map<String, dynamic> map;
    if (mealOrMap is MealRoutine) {
      map = mealOrMap.toMap();
      map['subjectId'] = subjectId;
    } else if (mealOrMap is Map<String, dynamic>) {
      map = Map<String, dynamic>.from(mealOrMap);
      map['id'] ??= UuidGenerator.v4();
      map['subjectId'] = subjectId;
      map['isCompleted'] ??= false;
      map['isEnabled'] ??= true;
    } else {
      map = {
        "id": UuidGenerator.v4(),
        "subjectId": subjectId,
        "title": mealOrMap.toString(),
        "isCompleted": false,
        "isEnabled": true,
      };
    }

    _mealsPerSubject[subjectId]!.add(map);
    _recalculateProgress();
    notifyListeners();

    _syncMealReminder(map);
  }

  void updateMeal(
    String titleOrId,
    String newMealName,
    List<String> newIngredients, [
    Map<String, dynamic>? extra,
  ]) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _mealsPerSubject[subjectId];
    if (list == null) return;
    final index = list.indexWhere((m) => m['id'] == titleOrId || m['title'] == titleOrId);
    if (index != -1) {
      final existing = list[index];
      list[index] = {
        ...existing,
        'mealName': newMealName,
        'meal_name': newMealName,
        'ingredients': newIngredients,
        if (extra != null) ...extra,
        'subjectId': subjectId,
      };
      _recalculateProgress();
      notifyListeners();

      final updatedMeal = list[index];
      if (updatedMeal['isEnabled'] == false || updatedMeal['is_enabled'] == false) {
        final id = updatedMeal['id']?.toString() ?? titleOrId;
        _coordinator?.onReminderDisabled(id);
      } else {
        _syncMealReminder(updatedMeal);
      }
    }
  }

  void updateMealMap(int index, Map<String, dynamic> updated) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _mealsPerSubject[subjectId];
    if (list != null && index >= 0 && index < list.length) {
      final existing = list[index];
      list[index] = {...existing, ...updated, 'subjectId': subjectId};
      _recalculateProgress();
      notifyListeners();

      final updatedMeal = list[index];
      if (updatedMeal['isEnabled'] == false || updatedMeal['is_enabled'] == false) {
        final id = updatedMeal['id']?.toString();
        if (id != null) {
          _coordinator?.onReminderDisabled(id);
        }
      } else {
        _syncMealReminder(updatedMeal);
      }
    }
  }

  void deleteMeal(int index) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _mealsPerSubject[subjectId];
    if (list != null && index >= 0 && index < list.length) {
      final removed = list.removeAt(index);
      _recalculateProgress();
      notifyListeners();

      final mealId = removed['id']?.toString() ?? removed['title']?.toString();
      if (mealId != null) {
        _coordinator?.onReminderDeleted(mealId);
        _scheduler.cancelReminder(mealId);
      }
    }
  }

  void deleteMealById(String idOrTitle) {
    final subjectId = _currentSubjectId ?? _profileController.activeSubjectId;
    final list = _mealsPerSubject[subjectId];
    if (list != null) {
      final removedMeals = list.where((m) => m['id'] == idOrTitle || m['title'] == idOrTitle).toList();
      list.removeWhere((m) => m['id'] == idOrTitle || m['title'] == idOrTitle);
      _recalculateProgress();
      notifyListeners();

      for (final meal in removedMeals) {
        final mealId = meal['id']?.toString() ?? meal['title']?.toString() ?? idOrTitle;
        _coordinator?.onReminderDeleted(mealId);
        _scheduler.cancelReminder(mealId);
      }
    }
  }

  /// Synchronizes a meal routine entry with the persistent reminder coordinator.
  Future<void> syncMealReminder(Map<String, dynamic> map) => _syncMealReminder(map);

  Future<void> _syncMealReminder(Map<String, dynamic> map) async {
    final mealId = map['id']?.toString() ?? map['title']?.toString();
    if (mealId == null) return;

    final isEnabled = map['isEnabled'] != false && map['is_enabled'] != false;
    if (!isEnabled) {
      await _coordinator?.onReminderDisabled(mealId);
      return;
    }

    final subjectId = map['subjectId']?.toString() ??
        map['subject_id']?.toString() ??
        _currentSubjectId ??
        _profileController.activeSubjectId;

    final title = (map['title'] ?? 'Meal').toString();
    final mealName = (map['mealName'] ?? map['meal_name'] ?? '').toString();
    final mealType = (map['mealType'] ?? map['meal_type'] ?? 'custom').toString();
    final timeStr = map['time']?.toString();

    // Parse dose times
    List<WallClockTime> doseTimes = [];
    if (map['doseTimes'] is List<WallClockTime>) {
      doseTimes = map['doseTimes'] as List<WallClockTime>;
    } else if (map['dose_times'] is List) {
      doseTimes = (map['dose_times'] as List)
          .whereType<Map>()
          .map((m) => WallClockTime.fromMap(Map<String, dynamic>.from(m)))
          .toList();
    } else if (map['timesOfDay'] is List) {
      doseTimes = (map['timesOfDay'] as List).map((t) {
        if (t is WallClockTime) return t;
        if (t is Map) return WallClockTime.fromMap(Map<String, dynamic>.from(t));
        return parseTimeString(t.toString()) ?? const WallClockTime(hour: 8, minute: 0);
      }).toList();
    } else if (timeStr != null) {
      final parsed = parseTimeString(timeStr);
      if (parsed != null) doseTimes.add(parsed);
    }

    if (doseTimes.isEmpty) {
      doseTimes = const [WallClockTime(hour: 8, minute: 0)];
    }

    // Determine recurrence
    final freqRaw = map['frequency']?.toString().toLowerCase();
    final startDate = map['startDate'] is DateTime
        ? map['startDate'] as DateTime
        : (map['start_date'] != null
            ? DateTime.tryParse(map['start_date'].toString())
            : null) ??
          DateTime.now();
    final endDate = map['endDate'] is DateTime
        ? map['endDate'] as DateTime
        : (map['end_date'] != null
            ? DateTime.tryParse(map['end_date'].toString())
            : null);

    RecurrenceRule recurrence;
    if (freqRaw == 'none' || map['isOneTime'] == true) {
      recurrence = RecurrenceRule.oneTime(
        dateTime: DateTime(
          startDate.year,
          startDate.month,
          startDate.day,
          doseTimes.first.hour,
          doseTimes.first.minute,
        ),
      );
    } else if (freqRaw == 'selecteddays' || map['daysOfWeek'] is List || map['days_of_week'] is List) {
      final rawDays = (map['daysOfWeek'] ?? map['days_of_week']) as List? ??
          [DateTime.monday, DateTime.wednesday, DateTime.friday];
      final days = rawDays.map((d) => (d as num).toInt()).toList();
      recurrence = RecurrenceRule.selectedDays(
        daysOfWeek: days,
        times: doseTimes,
        startDate: startDate,
        endDate: endDate,
      );
    } else {
      recurrence = RecurrenceRule.daily(
        times: doseTimes,
        startDate: startDate,
        endDate: endDate,
      );
    }

    // Privacy-preserving notification text: lock screen shows meal title and menu,
    // never sensitive clinical diagnostics or caloric targets.
    final cleanTitle = 'Meal Reminder: $title';
    final cleanBody = mealName.isNotEmpty
        ? 'Time for $title: $mealName'
        : 'Time for your scheduled $title';

    String timeZone = 'UTC';
    final currentScheduler = _scheduler;
    if (currentScheduler is ProductionNotificationScheduler) {
      timeZone = currentScheduler.notificationService.localTimeZone ?? 'UTC';
    }

    final reminder = ReminderDefinition.create(
      id: mealId,
      type: ReminderType.meal,
      referenceId: mealId,
      subjectId: subjectId,
      title: cleanTitle,
      body: cleanBody,
      timeZone: timeZone,
      recurrence: recurrence,
      isEnabled: isEnabled,
      metadata: {
        'meal_type': mealType,
        'meal_name': mealName,
        'routine_title': title,
      },
    );

    if (_coordinator != null) {
      await _coordinator!.onReminderSaved(reminder);
    }
  }

  void updateTab(String tab) {
    selectedTab = tab;
    _recalculateProgress();
    notifyListeners();
  }

  void _recalculateProgress() {
    int completed = 0;
    int total = 0;

    if (selectedTab == "Medicines" || selectedTab == "Routines") {
      final list = medicines;
      total = list.length;
      completed = list.where((m) => m['isCompleted'] == true).length;
    } else {
      final list = meals;
      total = list.length;
      completed = list.where((m) => m['isCompleted'] == true).length;
    }

    progress = total == 0 ? 0.0 : completed / total;
    progressText = "$completed/$total Completed";
  }

  /// Purges in-memory medicine and meal routines upon user sign out or account deletion.
  void clear() {
    _medicinesPerSubject.clear();
    _mealsPerSubject.clear();
    _currentSubjectId = null;
    progress = 0.0;
    progressText = "0/0 Completed";
    notifyListeners();
  }

  @override
  void dispose() {
    _profileController.removeListener(_onProfileChanged);
    super.dispose();
  }
}
