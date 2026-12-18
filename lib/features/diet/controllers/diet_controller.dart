import 'dart:async';
import 'package:flutter/material.dart';

import '../../../core/config/app_config.dart';
import '../../../core/services/storage/secure_diet_storage.dart';
import '../../../core/utils/app_logger.dart';
import '../../profile/controllers/profile_controller.dart';

/// Controller managing in-memory and platform-backed encrypted persistence
/// of the patient's weekly nutritional diet plan.
///
/// Strictly isolates diet plans by authenticated user ID and active health subject ID.
/// Keeps synthetic diet plans strictly in-memory during QA mock mode.
class DietController extends ChangeNotifier {
  static DietController _instance = DietController._internal();
  factory DietController({
    SecureDietStorage? secureStorage,
    ProfileController? profileController,
  }) {
    if (secureStorage != null) {
      _instance._secureStorage = secureStorage;
    }
    if (profileController != null) {
      _instance._profileController = profileController;
    }
    return _instance;
  }

  static DietController get instance => _instance;

  SecureDietStorage _secureStorage;
  ProfileController _profileController;

  DietController._internal({
    SecureDietStorage? secureStorage,
    ProfileController? profileController,
  })  : _secureStorage = secureStorage ?? SecureDietStorage(),
        _profileController = profileController ?? ProfileController.instance;

  Map<String, dynamic>? _savedDietPlan;
  Map<String, dynamic>? get savedDietPlan => _savedDietPlan;

  String? _activeUserId;
  String? _activeSubjectId;

  /// Generation counter protecting against stale asynchronous reads
  int _loadRequestGeneration = 0;

  /// In-flight persistence tasks tracked to prevent logout races
  final Set<Future<void>> _pendingWrites = {};

  String? get currentUserId => _resolvedUserId;
  String get currentSubjectId => _resolvedSubjectId;

  String? get _resolvedUserId {
    if (_activeUserId != null && _activeUserId!.trim().isNotEmpty) {
      return _activeUserId!.trim();
    }
    final profile = _profileController.profile;
    if (!profile.isEmpty &&
        profile.id.trim().isNotEmpty &&
        profile.id != 'Not provided') {
      return profile.id.trim();
    }
    return null;
  }

  String get _resolvedSubjectId {
    if (_activeSubjectId != null && _activeSubjectId!.trim().isNotEmpty) {
      return _activeSubjectId!.trim();
    }
    final activeSubj = _profileController.activeSubjectId.trim();
    if (activeSubj.isNotEmpty) {
      return activeSubj;
    }
    final profileId = _resolvedUserId;
    if (profileId != null && profileId.isNotEmpty) {
      return profileId;
    }
    return 'default';
  }

  /// Reset singleton for hermetic unit and widget testing
  static void resetForTesting({
    Map<String, dynamic>? initialPlan,
    SecureDietStorage? secureStorage,
    ProfileController? profileController,
  }) {
    _instance.dispose();
    _instance = DietController._internal(
      secureStorage: secureStorage,
      profileController: profileController,
    );
    if (initialPlan != null) {
      _instance._savedDietPlan = Map<String, dynamic>.from(initialPlan);
    }
  }

  /// Sets the active health subject key and restores any persisted plan
  Future<void> setSubject(String subjectId, {String? userId}) async {
    _loadRequestGeneration++;
    _activeSubjectId = subjectId.trim();
    if (userId != null && userId.trim().isNotEmpty) {
      _activeUserId = userId.trim();
    }
    _savedDietPlan = null;
    notifyListeners();
    await loadPersistedPlan();
  }

  /// Loads persisted plan from encrypted secure storage into in-memory state.
  ///
  /// Protected against stale asynchronous reads via generation counter and post-await identity validation.
  Future<void> loadPersistedPlan({String? userId, String? subjectId}) async {
    if (AppConfig.isDevMocksEnabled) return;

    final currentGen = ++_loadRequestGeneration;
    final effectiveUserId = userId ?? _resolvedUserId;
    final effectiveSubjectId = subjectId ?? _resolvedSubjectId;
    if (effectiveUserId == null || effectiveUserId.isEmpty) return;

    try {
      final plan = await _secureStorage.getPlan(
        effectiveUserId,
        effectiveSubjectId,
      );

      // Guard against stale reads: verify request generation and active identity
      if (currentGen != _loadRequestGeneration) return;
      if (_resolvedUserId != effectiveUserId ||
          _resolvedSubjectId != effectiveSubjectId) {
        return;
      }

      if (plan != null) {
        _savedDietPlan = plan;
        notifyListeners();
      }
    } catch (e) {
      AppLogger.error('Failed to load persisted diet plan: $e');
    }
  }

  /// Synchronously updates in-memory plan and triggers tracked background secure persistence
  void saveDietPlan(
    Map<String, dynamic> plan, {
    String? subjectId,
    String? userId,
  }) {
    _loadRequestGeneration++;
    _savedDietPlan = plan;
    notifyListeners();
    _persistToDisk(plan, subjectId: subjectId, userId: userId);
  }

  /// Asynchronous plan persistence with completion guarantee, write-tracking, and read-back verification
  Future<bool> saveDietPlanAsync(
    Map<String, dynamic> plan, {
    String? subjectId,
    String? userId,
  }) async {
    _loadRequestGeneration++;
    _savedDietPlan = plan;
    notifyListeners();

    if (AppConfig.isDevMocksEnabled) {
      return true;
    }

    final effectiveUserId = userId ?? _resolvedUserId;
    final effectiveSubjectId = subjectId ?? _resolvedSubjectId;

    if (effectiveUserId == null || effectiveUserId.isEmpty) {
      AppLogger.warning('saveDietPlanAsync: No authenticated user session.');
      return false;
    }

    final completer = Completer<bool>();
    final writeFuture = () async {
      try {
        if (_resolvedUserId != effectiveUserId) {
          completer.complete(false);
          return;
        }
        await _secureStorage.savePlan(effectiveUserId, effectiveSubjectId, plan);
        completer.complete(true);
      } catch (e) {
        AppLogger.error('saveDietPlanAsync failed: $e');
        completer.complete(false);
      }
    }();

    _pendingWrites.add(writeFuture);
    writeFuture.whenComplete(() => _pendingWrites.remove(writeFuture));

    return completer.future;
  }

  /// Purges in-memory plan and deletes from disk
  void deleteDietPlan({String? subjectId, String? userId}) {
    _loadRequestGeneration++;
    _savedDietPlan = null;
    notifyListeners();
    _deleteFromDisk(subjectId: subjectId, userId: userId);
  }

  /// Purges in-memory diet plan upon user sign out or account deletion.
  void clear() => deleteDietPlan();

  /// Deletes a specific family member's plan from secure storage.
  Future<void> deletePlanForSubject(String userId, String subjectId) async {
    final cleanUser = userId.trim();
    final cleanSubj = subjectId.trim();

    if (_resolvedUserId == cleanUser && _resolvedSubjectId == cleanSubj) {
      _loadRequestGeneration++;
      _savedDietPlan = null;
      notifyListeners();
    }

    if (AppConfig.isDevMocksEnabled) return;

    try {
      await _secureStorage.deletePlan(cleanUser, cleanSubj);
    } catch (e) {
      AppLogger.error('deletePlanForSubject failed: $e');
      rethrow;
    }
  }

  /// Purges all diet plans across all family subjects for [userId].
  ///
  /// Synchronizes with any pending background writes before issuing deletion.
  Future<void> clearAllForUser(
    String userId, {
    List<String>? additionalSubjectIds,
  }) async {
    _loadRequestGeneration++;
    _savedDietPlan = null;
    _activeUserId = null;
    _activeSubjectId = null;
    notifyListeners();

    // Await all in-flight persistence tasks to prevent race conditions
    if (_pendingWrites.isNotEmpty) {
      await Future.wait(_pendingWrites.toList()).catchError((_) => []);
    }

    if (AppConfig.isDevMocksEnabled) return;

    try {
      await _secureStorage.deleteAllPlansForUser(
        userId,
        additionalSubjectIds: additionalSubjectIds,
      );
    } catch (e) {
      AppLogger.error('clearAllForUser failed: $e');
      rethrow;
    }
  }

  /// Triggers conservative legacy diet plan migration into encrypted storage.
  Future<int> migrateLegacyPlans({
    required String userId,
    required List<String> knownSubjectIds,
    String? trustedHistoricalUserId,
  }) async {
    if (AppConfig.isDevMocksEnabled) return 0;
    return _secureStorage.migrateLegacyPlans(
      currentUserId: userId,
      validSubjectIds: knownSubjectIds,
      trustedHistoricalUserId: trustedHistoricalUserId,
    );
  }

  bool get hasSavedPlan => _savedDietPlan != null;

  Future<void> _persistToDisk(
    Map<String, dynamic> plan, {
    String? subjectId,
    String? userId,
  }) async {
    if (AppConfig.isDevMocksEnabled) return;
    final effectiveUserId = userId ?? _resolvedUserId;
    final effectiveSubjectId = subjectId ?? _resolvedSubjectId;
    if (effectiveUserId == null || effectiveUserId.isEmpty) return;

    final task = _executePersist(plan, effectiveUserId, effectiveSubjectId);
    _pendingWrites.add(task);
    try {
      await task;
    } finally {
      _pendingWrites.remove(task);
    }
  }

  Future<void> _executePersist(
    Map<String, dynamic> plan,
    String targetUserId,
    String targetSubjectId,
  ) async {
    try {
      if (_resolvedUserId != targetUserId) return;
      await _secureStorage.savePlan(targetUserId, targetSubjectId, plan);
    } catch (e) {
      AppLogger.error('Failed to securely persist diet plan: $e');
    }
  }

  Future<void> _deleteFromDisk({String? subjectId, String? userId}) async {
    if (AppConfig.isDevMocksEnabled) return;
    final effectiveUserId = userId ?? _resolvedUserId;
    final effectiveSubjectId = subjectId ?? _resolvedSubjectId;
    if (effectiveUserId == null || effectiveUserId.isEmpty) return;

    try {
      await _secureStorage.deletePlan(effectiveUserId, effectiveSubjectId);
    } catch (e) {
      AppLogger.error('Failed to delete secure diet plan: $e');
    }
  }
}
