// Workout Provider - State Management for the App
//
// NOTE: This class is maintained for backward compatibility.
// For new code, consider using the individual managers:
// - ActiveWorkoutManager: Current workout state
// - HistoryManager: Past sessions
// - RoutineManager: Workout routines
// - ExerciseManager: Exercise library
// - TargetManager: Goals and targets
// - AnalyticsManager: Statistics and recommendations
// - ProgramManager: Training programs (multi-week plans)
//
// Following Dependency Inversion Principle: this class now depends on
// abstractions (IStorageService, IMLService) rather than concrete implementations.

import 'dart:async';
import 'dart:convert';
import 'extended_exercise_library.dart';
import 'workout_csv_import.dart';
import 'workout_csv_parser.dart';
import 'utils/muscle_intensity_validation.dart';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import '../models/health_connect_workout.dart';
import 'health_workout_import.dart';
import '../data/exercise_database.dart';
import 'interfaces/storage_service_interface.dart';
import 'interfaces/ml_service_interface.dart';
import 'ml_service.dart';
import 'strategies/target_calculator.dart';
import 'managers/program_manager.dart';
import 'managers/history_manager.dart';
import 'utils/effort_calibration.dart';
import 'utils/exercise_history.dart';
import 'utils/session_fatigue.dart';

enum StartWorkoutConflictAction { resume, discardAndStart, cancel }

class WorkoutInProgressError extends StateError {
  WorkoutInProgressError() : super('A workout is already in progress.');
}

class WorkoutProvider extends ChangeNotifier {
  final IStorageService _storage;
  final IMLService _mlService;
  final HistoryManager? _historyManager;
  final Uuid _uuid = const Uuid();
  final EffortCalibration _effortCalibration = const EffortCalibration();
  final SessionFatigueAccumulator _sessionFatigueAccumulator =
      const SessionFatigueAccumulator();

  static const String _effortCalibrationOffsetKey = 'effort.calibrationOffset';

  // State
  List<WorkoutSession> _sessions = [];
  List<Routine> _routines = [];
  double _effortCalibrationOffset = 0.0;
  List<Target> _targets = [];
  List<MuscleGroup> _muscleGroups = [];
  List<Exercise> _allExercises = [];
  ExtendedExerciseLibrary? _extendedLibrary;
  static final _builtInExerciseIndex = {
    for (final e in ExerciseDatabase.getAll()) e.id: e,
  };
  bool get hasExtendedLibrary => _extendedLibrary != null;
  MuscleIntensityProfile? muscleProfileFor(String id, {Exercise? exercise}) {
    final source =
        _extendedLibrary?.profileFor(id) ??
        ExtendedExerciseLibrary.builtInProfileFor(id);
    exercise ??= getExercise(id);
    if (exercise == null) return source;
    final baseline = _builtInExerciseIndex[id] ?? source?.toExercise();
    final changedWeights =
        baseline != null &&
        !mapEquals(
          exercise.resistanceIntensities,
          baseline.resistanceIntensities,
        );
    final editedResistance =
        exercise.isCustom ||
        exercise.resistanceIntensityOverride ||
        changedWeights;
    if (!editedResistance && exercise.stretchIntensities == null) return source;
    return MuscleIntensityProfile(
      code: source?.code ?? id,
      name: source?.name ?? exercise.name,
      exerciseType: exercise.exerciseType,
      sourceVersion: source?.sourceVersion ?? '',
      resistance: editedResistance
          ? exercise.resistanceIntensities
          : source?.resistance ?? exercise.resistanceIntensities,
      stretch: exercise.stretchIntensities ?? source?.stretch ?? {},
      resistanceAttribution: editedResistance || source == null
          ? 'User/coach estimate'
          : source.resistanceAttribution,
      stretchAttribution: exercise.stretchIntensities != null || source == null
          ? 'User/coach estimate'
          : source.stretchAttribution,
    );
  }

  Future<void> loadExtendedLibrary(String json) async {
    final library = ExtendedExerciseLibrary.fromJson(json);
    final exercises = library.mergeExercises(await _storage.getAllExercises());
    await _storage.saveSetting(ExtendedExerciseLibrary.settingKey, json);
    _extendedLibrary = library;
    _allExercises = exercises;
    _invalidateHistoryCache();
    notifyListeners();
  }

  final Map<String, GrowthModel> _growthModels =
      {}; // exerciseId -> GrowthModel

  // getRecommendations runs from WorkoutFlowScreen's build, so it must not
  // rebuild the exercise map and re-walk all of _sessions on every frame.
  // Both derived values below depend only on history, so they're cached and
  // invalidated by an explicit revision rather than by list identity —
  // _sessions is mutated in place in places (insert/sort), so identity would
  // go stale silently.
  int _historyRevision = 0;
  int? _recoveryCacheRevision;
  Map<String, Exercise>? _cachedExerciseMap;
  Map<String, DateTime>? _cachedLastTrained;

  /// Call after any change to [_sessions] or [_allExercises].
  void _invalidateHistoryCache() => _historyRevision++;

  ({Map<String, Exercise> exerciseMap, Map<String, DateTime> lastTrained})
  _historyDerived() {
    if (_recoveryCacheRevision != _historyRevision) {
      final map = {for (final e in _allExercises) e.id: e};
      _cachedExerciseMap = map;
      _cachedLastTrained = _mlService.lastTrainedPerMuscle(_sessions, map);
      _recoveryCacheRevision = _historyRevision;
    }
    return (exerciseMap: _cachedExerciseMap!, lastTrained: _cachedLastTrained!);
  }

  final ProgramManager programManager;

  // Active workout state
  WorkoutSession? _activeSession;
  Routine? _activeRoutine;
  String? _activeProgramId;
  String? get activeProgramId => _activeProgramId;
  ProgramDay? _activeProgramDay;
  ProgramWeek? _activeProgramWeek;
  int _currentExerciseIndex = 0;
  List<ExerciseLog> _currentExerciseLogs = [];
  DateTime? _workoutStartTime;
  static const String _draftKey = 'active_workout_draft';
  static const int _draftSchemaVersion = 1;
  bool _draftRestoreInProgress = false;
  Future<void> _draftWriteQueue = Future.value();

  // Getters
  List<WorkoutSession> get sessions => _sessions;
  List<Routine> get routines => _routines;
  List<Target> get targets => _targets;
  List<MuscleGroup> get muscleGroups => _muscleGroups;
  List<Exercise> get allExercises => _allExercises;

  bool get hasActiveWorkout =>
      _activeSession != null || _workoutStartTime != null;
  Routine? get activeRoutine => _activeRoutine;
  ProgramDay? get activeProgramDay => _activeProgramDay;
  ProgramWeek? get activeProgramWeek => _activeProgramWeek;
  int get currentExerciseIndex => _currentExerciseIndex;
  List<ExerciseLog> get currentExerciseLogs => _currentExerciseLogs;
  DateTime? get workoutStartTime => _workoutStartTime;

  /// Rolling calibration offset for [EffortEstimator]'s RPE-8 anchor,
  /// derived only from the once-per-workout effort chip (see
  /// [recordSessionEffort]) — 0.0 until the user has ever answered it.
  double get effortCalibrationOffset => _effortCalibrationOffset;

  /// Create WorkoutProvider with dependency injection.
  ///
  /// Following Dependency Inversion Principle: accepts abstractions
  /// rather than concrete implementations. [programManager] defaults to a
  /// new ProgramManager backed by the same storage if not provided.
  /// [historyManager] is optional; when provided, session persistence and
  /// Health Connect sync are delegated to it rather than handled inline.
  WorkoutProvider(
    this._storage, {
    IMLService? mlService,
    HistoryManager? historyManager,
    required this.programManager,
  }) : _mlService = mlService ?? MLService(),
       _historyManager = historyManager;

  // ==================== INITIALIZATION ====================

  Future<void> init() async {
    await _storage.init();
    await loadAllData();
    await _trainAllGrowthModels();
    await _refreshImportedTargets();
    await _restoreDraftIfAny();
  }

  Set<String> get _importedExerciseIds => {
    for (final session in _sessions)
      if (session.importSource != null)
        for (final log in session.exercises) log.exerciseId,
  };

  /// Finishes target updates that an import saved its workouts without.
  Future<void> _refreshImportedTargets() async {
    try {
      await _recalculateTargets(_importedExerciseIds);
    } catch (error) {
      debugPrint('Could not refresh targets for imports: $error');
    }
    notifyListeners();
  }

  Future<void> loadAllData() async {
    _sessions = await _storage.getAllWorkoutSessions();
    _invalidateHistoryCache();
    _routines = await _storage.getAllRoutines();
    _targets = await _storage.getAllTargets();
    _muscleGroups = await _storage.getAllMuscleGroups();
    final storedOffset = await _storage.getSetting(_effortCalibrationOffsetKey);
    _effortCalibrationOffset = double.tryParse(storedOffset ?? '') ?? 0.0;
    _allExercises = await _storage.getAllExercises();
    _extendedLibrary = ExtendedExerciseLibrary.fromCache(
      await _storage.getSetting(ExtendedExerciseLibrary.settingKey),
    );
    if (_extendedLibrary != null) {
      _allExercises = _extendedLibrary!.mergeExercises(_allExercises);
    }
    await _persistImportedExercises(_importedExerciseIds);
    _invalidateHistoryCache();
    await programManager.loadPrograms();
    notifyListeners();
  }

  Future<void> _trainAllGrowthModels() async {
    final exerciseIds = <String>{};

    // Get all unique exercise IDs from sessions
    for (var session in _sessions) {
      for (var log in session.exercises) {
        exerciseIds.add(log.exerciseId);
      }
    }

    // Train model for each exercise
    for (var exerciseId in exerciseIds) {
      await _updateGrowthModel(exerciseId);
    }
  }

  Future<void> _updateGrowthModel(String exerciseId) async {
    final dataPoints = _mlService.extractExerciseDataPoints(
      exerciseId,
      _sessions,
    );
    if (dataPoints.length >= 2) {
      _growthModels[exerciseId] = _mlService.trainGrowthModel(dataPoints);
    } else {
      // Remove stale model if not enough data to train (e.g. after deletion)
      _growthModels.remove(exerciseId);
    }
  }

  Future<void> _persistDraft() async {
    if (_draftRestoreInProgress) {
      return;
    }

    if (!hasActiveWorkout || _workoutStartTime == null) {
      await _clearDraft();
      return;
    }

    final draft = jsonEncode({
      'schemaVersion': _draftSchemaVersion,
      'startTime': _workoutStartTime!.toIso8601String(),
      'routineId': _activeRoutine?.id,
      'programId': _activeProgramId,
      'programDay': _activeProgramDay?.toJson(),
      'programWeek': _activeProgramWeek?.toJson(),
      'currentExerciseIndex': _currentExerciseIndex,
      'currentExerciseLogs': _currentExerciseLogs
          .map((log) => log.toJson())
          .toList(),
    });

    await _enqueueDraftWrite(() async {
      try {
        await _storage.saveSetting(_draftKey, draft);
      } catch (e) {
        debugPrint('Failed to persist active workout draft: $e');
      }
    });
  }

  Future<void> _enqueueDraftWrite(Future<void> Function() writeOperation) {
    _draftWriteQueue = _draftWriteQueue
        .catchError((_) {})
        .then((_) => writeOperation());
    return _draftWriteQueue;
  }

  Future<void> _clearDraft() async {
    await _enqueueDraftWrite(() async {
      try {
        await _storage.saveSetting(_draftKey, '');
      } catch (e) {
        debugPrint('Failed to clear active workout draft: $e');
      }
    });
  }

  Future<void> _restoreDraftIfAny() async {
    String? rawDraft;
    try {
      rawDraft = await _storage.getSetting(_draftKey);
    } catch (e) {
      debugPrint('Failed to read active workout draft: $e');
      return;
    }

    if (rawDraft == null || rawDraft.isEmpty) {
      return;
    }

    try {
      final decoded = jsonDecode(rawDraft);
      if (decoded is! Map) {
        throw const FormatException('Draft payload must be a JSON object.');
      }
      final draft = Map<String, dynamic>.from(decoded);

      final schemaVersion = draft['schemaVersion'];
      if (schemaVersion != _draftSchemaVersion) {
        debugPrint(
          'Unsupported active workout draft schema: $schemaVersion. Clearing draft.',
        );
        await _clearDraft();
        return;
      }

      final startTimeRaw = draft['startTime'] as String?;
      final logsRaw = draft['currentExerciseLogs'];
      if (startTimeRaw == null || logsRaw is! List) {
        throw const FormatException('Draft is missing required fields.');
      }

      final restoredLogs = logsRaw
          .map(
            (log) =>
                ExerciseLog.fromJson(Map<String, dynamic>.from(log as Map)),
          )
          .toList();

      final programDayRaw = draft['programDay'];
      ProgramDay? restoredProgramDay;
      if (programDayRaw is Map) {
        restoredProgramDay = ProgramDay.fromJson(
          Map<String, dynamic>.from(programDayRaw),
        );
      }

      final programWeekRaw = draft['programWeek'];
      ProgramWeek? restoredProgramWeek;
      if (programWeekRaw is Map) {
        restoredProgramWeek = ProgramWeek.fromJson(
          Map<String, dynamic>.from(programWeekRaw),
        );
      }

      final routineId = draft['routineId'] as String?;
      Routine? restoredRoutine;
      if (routineId != null) {
        try {
          restoredRoutine = _routines.firstWhere((r) => r.id == routineId);
        } catch (_) {
          restoredRoutine = null;
        }
      }

      final indexFromDraft =
          (draft['currentExerciseIndex'] as num?)?.toInt() ?? 0;
      final maxIndex = restoredLogs.isEmpty ? 0 : restoredLogs.length - 1;

      _draftRestoreInProgress = true;
      _activeSession = null;
      _workoutStartTime = DateTime.parse(startTimeRaw);
      _activeRoutine = restoredRoutine;
      _activeProgramId = draft['programId'] as String?;
      _activeProgramDay = restoredProgramDay;
      _activeProgramWeek = restoredProgramWeek;
      _currentExerciseLogs = restoredLogs;
      _currentExerciseIndex = indexFromDraft.clamp(0, maxIndex).toInt();
      notifyListeners();
    } catch (e) {
      debugPrint('Failed to restore active workout draft: $e');
      await _clearDraft();
    } finally {
      _draftRestoreInProgress = false;
    }
  }

  // ==================== EXERCISE HELPERS ====================

  Exercise? getExercise(String id) {
    try {
      return _allExercises.firstWhere((e) => e.id == id);
    } catch (_) {
      return ExerciseDatabase.getById(id);
    }
  }

  String getExerciseName(String id) {
    return getExercise(id)?.name ?? 'Unknown Exercise';
  }

  String getMuscleGroupName(String id) {
    return MuscleGroups.names[id] ?? 'Unknown';
  }

  // ==================== CUSTOM EXERCISES ====================

  /// Allowed category values for exercises
  static const Set<String> _allowedCategories = {
    'compound',
    'isolation',
    'other',
  };

  List<MuscleActivation> _validateMuscleActivations(
    String primaryId,
    List<MuscleActivation> proposed,
  ) {
    if (proposed.isEmpty) {
      throw ArgumentError('At least one muscle activation is required');
    }
    final knownIds = {
      for (final muscle in MuscleGroups.getAll()) muscle.id,
      for (final muscle in _muscleGroups) muscle.id,
    };
    final seen = <String>{};
    for (final activation in proposed) {
      if (!knownIds.contains(activation.muscleGroupId)) {
        throw ArgumentError(
          'Unknown muscle group: ${activation.muscleGroupId}',
        );
      }
      if (!seen.add(activation.muscleGroupId)) {
        throw ArgumentError(
          'Duplicate muscle group: ${activation.muscleGroupId}',
        );
      }
      if (activation.activationPercentage < 1 ||
          activation.activationPercentage > 100) {
        throw ArgumentError(
          'Muscle activation weights must be integers from 1 to 100',
        );
      }
    }
    final primary = proposed
        .where((a) => a.muscleGroupId == primaryId)
        .firstOrNull;
    if (primary == null) {
      throw ArgumentError(
        'The activation list must include the primary muscle',
      );
    }
    if (proposed.any(
      (a) =>
          a.muscleGroupId != primaryId &&
          a.activationPercentage >= primary.activationPercentage,
    )) {
      throw ArgumentError(
        'The primary muscle must have the highest activation weight',
      );
    }
    // Independent involvement weights, matching the built-in catalogue. They
    // are not a partition of effort and do not have to sum to 100.
    return List.unmodifiable([
      primary,
      ...proposed.where((a) => a.muscleGroupId != primaryId),
    ]);
  }

  /// Add a custom exercise created by the user
  ///
  /// Throws [ArgumentError] if inputs are invalid.
  Future<void> addCustomExercise({
    required String name,
    required String category,
    required String primaryMuscleGroupId,
    List<MuscleActivation>? muscleActivations,
    Map<String, int>? resistanceIntensities,
    Map<String, int>? stretchIntensities,
    ExerciseType exerciseType = ExerciseType.weightAndReps,
    List<String>? availableHandles,
  }) async {
    // Validate and normalize name (trim and collapse whitespace)
    final normalizedName = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalizedName.isEmpty) {
      throw ArgumentError('Exercise name cannot be empty');
    }

    // Validate primaryMuscleGroupId
    if (primaryMuscleGroupId.isEmpty) {
      throw ArgumentError('Primary muscle group is required');
    }

    // Normalize and validate category
    final normalizedCategory = category.toLowerCase().trim();
    if (!_allowedCategories.contains(normalizedCategory)) {
      throw ArgumentError(
        'Invalid category "$category". Must be one of: ${_allowedCategories.join(", ")}',
      );
    }

    // Generate unique ID
    final id = 'custom_${_uuid.v4()}';

    if (muscleActivations != null && resistanceIntensities != null) {
      throw ArgumentError(
        'Use resistance_intensities or muscle_activations, not both.',
      );
    }
    final resistance = validateMuscleIntensities(resistanceIntensities);
    final stretch = validateMuscleIntensities(stretchIntensities);
    if (resistance?.isEmpty == true && (stretch?.isEmpty ?? true)) {
      throw ArgumentError(
        'Provide resistance or stretch scores for at least one muscle.',
      );
    }
    final resolvedActivations = resistance != null
        ? resistanceActivations(resistance, primaryMuscleGroupId)
        : _validateMuscleActivations(
            primaryMuscleGroupId,
            muscleActivations ??
                [
                  MuscleActivation(
                    muscleGroupId: primaryMuscleGroupId,
                    activationPercentage: 100,
                  ),
                ],
          );

    // Create exercise with isCustom flag using normalized values
    final exercise = Exercise(
      id: id,
      name: normalizedName,
      muscleActivations: resolvedActivations,
      category: normalizedCategory,
      isCustom: true,
      availableHandles: availableHandles,
      exerciseType: exerciseType,
      stretchIntensities: stretch,
      resistanceIntensityOverride: true,
    );

    // Persist to storage
    await _storage.saveCustomExercise(exercise);

    // Add to local list (use List.from for immutability)
    _allExercises = List.from(_allExercises)..add(exercise);
    _invalidateHistoryCache();

    notifyListeners();
  }

  /// Update an existing exercise (custom or built-in override)
  Future<Exercise> updateExercise({
    required String id,
    String? name,
    ExerciseType? exerciseType,
    List<String>? availableHandles,
    String? category,
    String? primaryMuscleGroupId,
    List<MuscleActivation>? muscleActivations,
    Map<String, int>? resistanceIntensities,
    Map<String, int>? stretchIntensities,
  }) async {
    final existing = getExercise(id);
    if (existing == null) {
      throw ArgumentError('Exercise with id "$id" not found');
    }

    final normalizedName = name != null
        ? name.trim().replaceAll(RegExp(r'\s+'), ' ')
        : existing.name;
    if (normalizedName.isEmpty) {
      throw ArgumentError('Exercise name cannot be empty');
    }

    final normalizedCategory = category != null
        ? category.toLowerCase().trim()
        : existing.category;
    if (!_allowedCategories.contains(normalizedCategory)) {
      throw ArgumentError(
        'Invalid category "$normalizedCategory". Must be one of: ${_allowedCategories.join(", ")}',
      );
    }

    if (muscleActivations != null && resistanceIntensities != null) {
      throw ArgumentError(
        'Use resistance_intensities or muscle_activations, not both.',
      );
    }
    final resistance = validateMuscleIntensities(resistanceIntensities);
    final stretch = validateMuscleIntensities(stretchIntensities);
    List<MuscleActivation> activations = existing.muscleActivations;
    final primaryId = primaryMuscleGroupId ?? existing.primaryMuscle;
    if (resistance != null) {
      activations = resistanceActivations(resistance, primaryMuscleGroupId);
    } else if (muscleActivations != null) {
      activations = _validateMuscleActivations(primaryId, muscleActivations);
    } else if (primaryMuscleGroupId != null &&
        primaryMuscleGroupId.isNotEmpty &&
        primaryMuscleGroupId != existing.primaryMuscle) {
      if (activations.length > 1) {
        throw ArgumentError(
          'Provide the full muscle activation list when changing the primary muscle',
        );
      }
      activations = _validateMuscleActivations(primaryMuscleGroupId, [
        MuscleActivation(
          muscleGroupId: primaryMuscleGroupId,
          activationPercentage: 100,
        ),
      ]);
    }

    final updated = existing.copyWith(
      name: normalizedName,
      category: normalizedCategory,
      muscleActivations:
          resistance != null ||
              muscleActivations != null ||
              (primaryMuscleGroupId != null &&
                  primaryMuscleGroupId.isNotEmpty &&
                  primaryMuscleGroupId != existing.primaryMuscle)
          ? activations
          : null,
      exerciseType: exerciseType ?? existing.exerciseType,
      availableHandles: availableHandles ?? existing.availableHandles,
      stretchIntensities: stretch,
      resistanceIntensityOverride:
          existing.resistanceIntensityOverride ||
          resistance != null ||
          muscleActivations != null ||
          (primaryMuscleGroupId != null &&
              primaryMuscleGroupId != existing.primaryMuscle),
    );

    await _storage.saveCustomExercise(updated);

    final idx = _allExercises.indexWhere((e) => e.id == id);
    if (idx != -1) {
      _allExercises = List.from(_allExercises)..[idx] = updated;
    } else {
      _allExercises = List.from(_allExercises)..add(updated);
    }
    _invalidateHistoryCache();
    notifyListeners();

    return updated;
  }

  /// Delete a custom exercise
  ///
  /// Returns false if exercise not found, not custom, or IN USE by sessions/routines/targets
  Future<bool> deleteCustomExercise(String exerciseId) async {
    // Only allow deleting custom exercises
    final exercise = getExercise(exerciseId);
    if (exercise == null || !exercise.isCustom) {
      return false;
    }

    // Build a set of referenced exercise IDs in a single pass over
    // sessions, routines, targets, and the active workout.
    final referencedIds = <String>{};
    final referenceReasons = <String, Set<String>>{};

    void addReference(String id, String reason) {
      referencedIds.add(id);
      referenceReasons.putIfAbsent(id, () => {}).add(reason);
    }

    for (final s in _sessions) {
      for (final e in s.exercises) {
        addReference(e.exerciseId, '_sessions');
      }
    }
    for (final r in _routines) {
      for (final id in r.exerciseIds) {
        addReference(id, '_routines');
      }
    }
    for (final t in _targets) {
      addReference(t.exerciseId, '_targets');
    }
    for (final l in _currentExerciseLogs) {
      addReference(l.exerciseId, '_currentExerciseLogs');
    }
    if (_activeRoutine != null) {
      for (final id in _activeRoutine!.exerciseIds) {
        addReference(id, '_activeRoutine');
      }
    }

    if (referencedIds.contains(exerciseId)) {
      final reasons = referenceReasons[exerciseId]?.join(', ') ?? 'unknown';
      debugPrint(
        'Cannot delete custom exercise $exerciseId: still referenced in $reasons',
      );
      return false;
    }

    // Remove from storage
    await _storage.deleteCustomExercise(exerciseId);

    // Remove from local list
    _allExercises = List.from(_allExercises)
      ..removeWhere((e) => e.id == exerciseId);
    _invalidateHistoryCache();

    // Also remove any growth model
    _growthModels.remove(exerciseId);

    notifyListeners();
    return true;
  }

  // ==================== WORKOUT FLOW ====================

  /// Start a new workout with a routine
  void startWorkout({
    Routine? routine,
    List<String>? exerciseIds,
    String? programId,
    ProgramDay? programDay,
    ProgramWeek? programWeek,
  }) {
    if (hasActiveWorkout) {
      throw WorkoutInProgressError();
    }

    _workoutStartTime = DateTime.now();
    _activeRoutine = routine;
    _activeProgramId = programId;
    _activeProgramDay = programDay;
    _activeProgramWeek = programWeek;
    _currentExerciseIndex = 0;
    _currentExerciseLogs = [];

    // Initialize exercise logs based on routine or provided exercise IDs
    final ids = routine?.exerciseIds ?? exerciseIds ?? [];
    for (var id in ids) {
      final defaultHandle = routine?.defaultHandles?[id];
      _currentExerciseLogs.add(
        ExerciseLog(exerciseId: id, sets: [], handle: defaultHandle),
      );
    }

    notifyListeners();
    unawaited(_persistDraft());
  }

  Future<bool> startWorkoutSafely({
    Routine? routine,
    List<String>? exerciseIds,
    String? programId,
    ProgramDay? programDay,
    ProgramWeek? programWeek,
    required Future<StartWorkoutConflictAction> Function() onConflict,
  }) async {
    if (!hasActiveWorkout) {
      startWorkout(
        routine: routine,
        exerciseIds: exerciseIds,
        programId: programId,
        programDay: programDay,
        programWeek: programWeek,
      );
      return true;
    }

    final action = await onConflict();
    if (action == StartWorkoutConflictAction.discardAndStart) {
      await cancelWorkout();
      startWorkout(
        routine: routine,
        exerciseIds: exerciseIds,
        programId: programId,
        programDay: programDay,
        programWeek: programWeek,
      );
      return true;
    }

    return false;
  }

  /// Get current exercise being performed
  Exercise? get currentExercise {
    if (_currentExerciseLogs.isEmpty ||
        _currentExerciseIndex >= _currentExerciseLogs.length) {
      return null;
    }
    final exerciseId = _currentExerciseLogs[_currentExerciseIndex].exerciseId;
    return getExercise(exerciseId);
  }

  /// Get current exercise log
  ExerciseLog? get currentExerciseLog {
    if (_currentExerciseLogs.isEmpty ||
        _currentExerciseIndex >= _currentExerciseLogs.length) {
      return null;
    }
    return _currentExerciseLogs[_currentExerciseIndex];
  }

  /// Set handle variation for current exercise.
  ///
  /// Locked once a set has been logged for this exercise instance — changing
  /// the selector afterward must not retroactively relabel already-recorded
  /// sets, so the handle is a no-op past that point.
  void setExerciseHandle(String? handle) {
    if (_currentExerciseIndex < _currentExerciseLogs.length) {
      final currentLog = _currentExerciseLogs[_currentExerciseIndex];
      if (currentLog.sets.isNotEmpty) return;
      _currentExerciseLogs[_currentExerciseIndex] = ExerciseLog(
        exerciseId: currentLog.exerciseId,
        sets: currentLog.sets,
        notes: currentLog.notes,
        handle: handle,
      );
      notifyListeners();
      unawaited(_persistDraft());
    }
  }

  /// Add a set to current exercise
  void addSet(WorkoutSet set) {
    if (_currentExerciseIndex < _currentExerciseLogs.length) {
      final currentLog = _currentExerciseLogs[_currentExerciseIndex];
      final setWithHandle = set.copyWith(
        handle: set.handle ?? currentLog.handle,
      );
      _currentExerciseLogs[_currentExerciseIndex] = ExerciseLog(
        exerciseId: currentLog.exerciseId,
        sets: [...currentLog.sets, setWithHandle],
        notes: currentLog.notes,
        handle: currentLog.handle,
      );
      notifyListeners();
      unawaited(_persistDraft());
    }
  }

  /// Remove last set from current exercise
  void removeLastSet() {
    if (_currentExerciseIndex < _currentExerciseLogs.length) {
      final currentLog = _currentExerciseLogs[_currentExerciseIndex];
      if (currentLog.sets.isNotEmpty) {
        final newSets = List<WorkoutSet>.from(currentLog.sets)..removeLast();
        _currentExerciseLogs[_currentExerciseIndex] = ExerciseLog(
          exerciseId: currentLog.exerciseId,
          sets: newSets,
          notes: currentLog.notes,
          handle: currentLog.handle,
        );
        notifyListeners();
        unawaited(_persistDraft());
      }
    }
  }

  /// Move to next exercise
  bool nextExercise() {
    if (_currentExerciseIndex < _currentExerciseLogs.length - 1) {
      _currentExerciseIndex++;
      notifyListeners();
      unawaited(_persistDraft());
      return true;
    }
    return false; // No more exercises
  }

  /// Move to previous exercise
  bool previousExercise() {
    if (_currentExerciseIndex > 0) {
      _currentExerciseIndex--;
      notifyListeners();
      unawaited(_persistDraft());
      return true;
    }
    return false;
  }

  /// Jump directly to an exercise by index
  void goToExercise(int index) {
    if (index >= 0 &&
        index < _currentExerciseLogs.length &&
        index != _currentExerciseIndex) {
      _currentExerciseIndex = index;
      notifyListeners();
      unawaited(_persistDraft());
    }
  }

  /// Finish workout and save
  Future<WorkoutSession> finishWorkout({String? notes}) async {
    final duration = _workoutStartTime != null
        ? DateTime.now().difference(_workoutStartTime!).inMinutes
        : 0;

    // Filter out exercises with no sets
    final completedExercises = _currentExerciseLogs
        .where((log) => log.sets.isNotEmpty)
        .toList();

    final session = WorkoutSession(
      id: _uuid.v4(),
      date: _workoutStartTime ?? DateTime.now(),
      routineId: _activeRoutine?.id,
      programId: completedExercises.isEmpty ? null : _activeProgramId,
      programDayId: completedExercises.isEmpty ? null : _activeProgramDay?.id,
      programWeekNumber: completedExercises.isEmpty
          ? null
          : _activeProgramWeek?.weekNumber,
      exercises: completedExercises,
      duration: duration,
      notes: notes,
    );

    if (_historyManager != null) {
      // Delegate persistence + HC sync to HistoryManager.
      await _historyManager.addSession(
        session,
        routineName: _activeRoutine?.name ?? _activeProgramDay?.name,
      );
    } else {
      // Fallback: persist directly (no HC sync) when historyManager is absent.
      await _storage.saveWorkoutSession(session);
    }
    await _clearDraft();
    _sessions.insert(0, session);
    _invalidateHistoryCache();

    // Update growth models for performed exercises
    for (var log in completedExercises) {
      await _updateGrowthModel(log.exerciseId);
    }

    // Update targets
    await _updateTargetsFromSession(session);

    // Clear active workout state
    _activeSession = null;
    _activeRoutine = null;
    _activeProgramId = null;
    _activeProgramDay = null;
    _activeProgramWeek = null;
    _currentExerciseIndex = 0;
    _currentExerciseLogs = [];
    _workoutStartTime = null;

    notifyListeners();
    return session;
  }

  /// Cancel workout without saving
  Future<void> cancelWorkout() async {
    _activeSession = null;
    _activeRoutine = null;
    _activeProgramId = null;
    _activeProgramDay = null;
    _activeProgramWeek = null;
    _currentExerciseIndex = 0;
    _currentExerciseLogs = [];
    _workoutStartTime = null;
    notifyListeners();
    await _clearDraft();
  }

  // ==================== RECOMMENDATIONS ====================

  /// Get set recommendations for an exercise, optionally scoped by [handle].
  ///
  /// Uses up to 3 past sessions for this exercise (and handle variation) as the
  /// basis for trend analysis and deload recovery, plus the exercise's primary
  /// muscle's recovery status so a still-fatigued muscle holds instead of
  /// progressing.
  /// [readinessBand] should come from the already-cached
  /// `ReadinessManager.snapshot?.band` — this method never fetches it
  /// itself, keeping recommendation generation synchronous/offline for the
  /// in-workout hot path.
  List<SetRecommendation> getRecommendations(
    String exerciseId, {
    String? handle,
    ReadinessBand? readinessBand,
    WorkoutLoadMode? loadMode,
  }) {
    final history = getRecentSessionsForExercise(
      exerciseId,
      handle: handle,
      limit: 100,
    );
    final recent = history
        .map(
          (sets) => sets
              .where(
                (s) =>
                    (loadMode == null || s.loadMode == loadMode) &&
                    (s.loadMode == WorkoutLoadMode.external ||
                        s.loadEncodingVersion == 1),
              )
              .toList(),
        )
        .where((sets) => sets.isNotEmpty)
        .take(3)
        .toList();
    final derived = _historyDerived();
    final exercise = derived.exerciseMap[exerciseId];
    final isTimeBased = exercise?.exerciseType == ExerciseType.timeBased;

    if (recent.isEmpty) {
      return _mlService.getDefaultRecommendations(3, isTimeBased: isTimeBased);
    }

    // _growthModels is trained per-exerciseId across every handle variation,
    // so it must not back a handle-scoped recommendation — that would mix
    // e.g. "Rope pushdown" trend data into a "Bar pushdown" recommendation.
    final useHandle = handle != null && handle.isNotEmpty;
    // Cached: this runs from WorkoutFlowScreen's build, so the exercise map
    // and the walk over every session are reused until history changes. Only
    // the decay is recomputed per call, and that's O(muscle groups).
    final recoveryInputs = recoveryRecommendationInputs(
      exerciseId: exerciseId,
      sessions: _sessions,
      exerciseMap: derived.exerciseMap,
      mlService: _mlService,
      lastTrained: derived.lastTrained,
    );
    final sessionFatigueFactor = _sessionFatigueAccumulator.factorFor(
      exerciseLogs: _currentExerciseLogs,
      excludeExerciseId: exerciseId,
    );
    return _mlService.recommendSets(
      lastSession: recent.first,
      pastSessions: recent,
      growthModel: useHandle ? null : _growthModels[exerciseId],
      recoveryScores: recoveryInputs.recoveryScores,
      primaryMuscleIds: recoveryInputs.primaryMuscleIds,
      sessionFatigueFactor: sessionFatigueFactor,
      readinessBand: readinessBand,
    );
  }

  /// Get up to [limit] recent sessions for [exerciseId], optionally matching [handle].
  ///
  /// When [handle] is given, requires an EXACT handle match (excluding logs
  /// with a null or different handle) so a "Cable curl" lookup never
  /// surfaces "Barbell curl" history. Falls back to legacy (handle-less)
  /// matching only when no exact match exists at all.
  List<List<WorkoutSet>> getRecentSessionsForExercise(
    String exerciseId, {
    String? handle,
    int limit = 3,
  }) {
    if (limit <= 0) return const <List<WorkoutSet>>[];
    final sortedSessions = [..._sessions]
      ..sort((a, b) => b.date.compareTo(a.date));
    final useHandle = handle != null && handle.isNotEmpty;

    List<List<WorkoutSet>> collect(bool Function(ExerciseLog) matches) {
      final results = <List<WorkoutSet>>[];
      for (final s in sortedSessions) {
        for (final exLog in s.exercises.where(
          (e) => e.exerciseId == exerciseId,
        )) {
          if (!matches(exLog)) continue;
          if (exLog.sets.isNotEmpty) {
            results.add(exLog.sets);
            if (results.length >= limit) return results;
          }
        }
      }
      return results;
    }

    if (useHandle) {
      final exact = collect((exLog) => exLog.handle == handle);
      if (exact.isNotEmpty) return exact;
      return collect((exLog) => exLog.handle == null || exLog.handle!.isEmpty);
    }
    return collect((_) => true);
  }

  /// Get the most recent exercise log for [exerciseId], or null if never logged.
  ///
  /// Same exact-match-first, legacy-fallback semantics as
  /// [getRecentSessionsForExercise] — see its doc for details.
  ExerciseLog? getLastSessionForExercise(String exerciseId, {String? handle}) {
    final sortedSessions = [..._sessions]
      ..sort((a, b) => b.date.compareTo(a.date));
    final useHandle = handle != null && handle.isNotEmpty;

    ExerciseLog? find(bool Function(ExerciseLog) matches) {
      for (final s in sortedSessions) {
        for (final exLog in s.exercises.where(
          (e) => e.exerciseId == exerciseId,
        )) {
          if (matches(exLog)) return exLog;
        }
      }
      return null;
    }

    if (useHandle) {
      final exact = find((exLog) => exLog.handle == handle);
      if (exact != null) return exact;
      return find((exLog) => exLog.handle == null || exLog.handle!.isEmpty);
    }
    return find((_) => true);
  }

  // ==================== SESSION MANAGEMENT ====================

  List<WorkoutImportEntry> previewHealthWorkouts(
    List<HealthConnectWorkout> records,
  ) {
    final existing = {for (final session in _sessions) session.id: session};
    return [
      for (final record in records)
        HealthWorkoutImport.inspect(
          record,
          exercises: _allExercises,
          existing: existing[HealthWorkoutImport.localId(record)],
        ),
    ];
  }

  Future<void>? _sessionWriteQueue;
  final _pendingImportRefresh = <String>{};
  bool _importHistoryRefreshPending = false;
  bool get hasPendingImportRefresh =>
      _importHistoryRefreshPending || _pendingImportRefresh.isNotEmpty;

  Future<T> _queueSessionWrite<T>(Future<T> Function() write) {
    final result = _sessionWriteQueue?.then((_) => write()) ?? write();
    _sessionWriteQueue = result.then<void>(
      (_) => null,
      onError: (Object error, StackTrace stack) {
        debugPrint('Session write stopped: $error');
      },
    );
    return result;
  }

  Future<WorkoutImportReport> importHealthWorkouts(
    List<HealthConnectWorkout> records,
  ) => _queueSessionWrite(() => _importHealthWorkouts(records));

  Future<bool> retryImportedWorkoutRefresh() =>
      _queueSessionWrite(_refreshImportedWorkouts);

  Future<bool> _refreshImportedWorkouts() async {
    if (!hasPendingImportRefresh) return true;
    try {
      await _historyManager?.loadSessions();
      for (final id in _pendingImportRefresh) {
        await _updateGrowthModel(id);
      }
      await _recalculateTargets(_pendingImportRefresh);
      _pendingImportRefresh.clear();
      _importHistoryRefreshPending = false;
      return true;
    } catch (error) {
      debugPrint('Saved imports need analysis refresh: $error');
      return false;
    } finally {
      notifyListeners();
    }
  }

  Future<void> _persistImportedExercises(Iterable<String> exerciseIds) async {
    for (final id in exerciseIds.toSet()) {
      if (_builtInExerciseIndex.containsKey(id)) continue;
      final exercise = getExercise(id);
      if (exercise != null) await _storage.saveCustomExercise(exercise);
    }
  }

  Future<WorkoutImportReport> _importHealthWorkouts(
    List<HealthConnectWorkout> records,
  ) async {
    final report = WorkoutImportReport();
    final affected = _pendingImportRefresh;
    for (final record in records) {
      try {
        final id = HealthWorkoutImport.localId(record);
        final existing = await _storage.getWorkoutSession(id);
        final entry = HealthWorkoutImport.inspect(
          record,
          exercises: _allExercises,
          existing: existing,
        );
        if (entry.action == WorkoutImportAction.current) {
          report.current++;
          continue;
        }
        if (!entry.canImport) {
          report.issues.add(
            '${record.title ?? 'Saved workout'}: ${entry.message}',
          );
          continue;
        }
        final session = entry.session!;
        // Persist first; do not export an imported workout back to Health Connect.
        await _persistImportedExercises(
          session.exercises.map((log) => log.exerciseId),
        );
        await _storage.saveWorkoutSession(session);
        _importHistoryRefreshPending = true;
        affected.addAll(session.exercises.map((e) => e.exerciseId));
        affected.addAll(
          existing?.exercises.map((e) => e.exerciseId) ?? const [],
        );
        _sessions = [..._sessions.where((s) => s.id != session.id), session]
          ..sort((a, b) => b.date.compareTo(a.date));
        _invalidateHistoryCache();
        if (entry.action == WorkoutImportAction.add) {
          report.added++;
        } else {
          report.updated++;
        }
      } catch (_) {
        report.issues.add(
          '${record.title ?? 'Saved workout'}: Could not save this workout. Retry the import.',
        );
      }
    }
    report.refreshPending = !await _refreshImportedWorkouts();
    return report;
  }

  CsvImportPlan planCsvImport(WorkoutCsvFile file, WorkoutCsvUnit unit) =>
      WorkoutCsvImport(
        file: file,
        unit: unit,
        exercises: _allExercises,
        existing: _sessions,
      ).plan();

  Future<WorkoutImportReport> importCsvPlan(CsvImportPlan plan) =>
      _queueSessionWrite(() => _importCsvPlan(plan));

  Future<WorkoutImportReport> _importCsvPlan(CsvImportPlan plan) async {
    // Another import can finish while the preview is open, so check again.
    final sessions = plan.newSessions
        .where((s) => !WorkoutCsvImport.isSaved(s.id, s.date, _sessions))
        .toList();
    final report = WorkoutImportReport()
      ..current =
          plan.alreadySaved + plan.newSessions.length - sessions.length;
    final usedIds = {
      for (final session in sessions)
        for (final log in session.exercises) log.exerciseId,
    };
    final newExercises = plan.newExercises
        .where((e) => usedIds.contains(e.id) && getExercise(e.id) == null)
        .toList();
    // Exercises first, so no saved workout can point at a missing one.
    for (final exercise in newExercises) {
      await _storage.saveCustomExercise(exercise);
    }
    _allExercises = [..._allExercises, ...newExercises];
    await _persistImportedExercises(usedIds);
    final saved = <WorkoutSession>[];
    for (final session in sessions) {
      try {
        await _storage.saveWorkoutSession(session);
        saved.add(session);
      } catch (error) {
        debugPrint('Could not save an imported workout: $error');
        report.issues.add('Could not save the workout from ${session.date}.');
      }
    }
    report.added = saved.length;
    _sessions = [..._sessions, ...saved]
      ..sort((a, b) => b.date.compareTo(a.date));
    _invalidateHistoryCache();
    _pendingImportRefresh.addAll(
      saved.expand((s) => s.exercises).map((log) => log.exerciseId),
    );
    _importHistoryRefreshPending |= saved.isNotEmpty;
    report.refreshPending = !await _refreshImportedWorkouts();
    return report;
  }

  /// Delete a workout session
  Future<void> deleteWorkoutSession(String sessionId) =>
      _queueSessionWrite(() => _deleteWorkoutSession(sessionId));
  Future<void> _deleteWorkoutSession(String sessionId) async {
    // Find the session to get exercise IDs for model retraining
    final sessionIndex = _sessions.indexWhere((s) => s.id == sessionId);

    // Return early if session not found (e.g., stale sessionId)
    if (sessionIndex == -1) {
      debugPrint('Session $sessionId not found, skipping deletion');
      return;
    }

    final session = _sessions[sessionIndex];
    // All exercises in the deleted session need their growth models retrained
    final affectedExerciseIds = session.exercises
        .map((e) => e.exerciseId)
        .toSet();

    // Remove from storage first
    await _storage.deleteWorkoutSession(sessionId);

    // Remove from local list
    _sessions = List.from(_sessions)..removeWhere((s) => s.id == sessionId);
    _invalidateHistoryCache();

    // Keep HistoryManager's cache in sync so HistoryScreen rebuilds.
    _historyManager?.evictSession(sessionId);

    // Retrain growth models for all affected exercises
    // (their data has changed because a session was removed)
    for (var exerciseId in affectedExerciseIds) {
      await _updateGrowthModel(exerciseId);
    }

    // Recalculate targets for affected exercises
    await _recalculateTargets(affectedExerciseIds);

    notifyListeners();
  }

  /// Update an existing workout session
  Future<void> updateWorkoutSession(WorkoutSession updatedSession) =>
      _queueSessionWrite(() => _updateWorkoutSession(updatedSession));
  Future<void> _updateWorkoutSession(WorkoutSession updatedSession) async {
    // Find the previous version of the session to compare exercises
    final previousSession = _sessions.firstWhere(
      (s) => s.id == updatedSession.id,
      orElse: () => updatedSession, // Fallback if not found (shouldn't happen)
    );
    updatedSession = updatedSession.copyWith(
      importSource: previousSession.importSource,
    );

    // Gather exercise IDs from BOTH previous and updated sessions
    // so we retrain models for exercises that were added OR removed
    final previousExerciseIds = previousSession.exercises
        .map((e) => e.exerciseId)
        .toSet();
    final updatedExerciseIds = updatedSession.exercises
        .map((e) => e.exerciseId)
        .toSet();
    final allAffectedExerciseIds = previousExerciseIds.union(
      updatedExerciseIds,
    );

    // Save to storage (overwrites by ID)
    await _storage.saveWorkoutSession(updatedSession);

    // Update local list
    final index = _sessions.indexWhere((s) => s.id == updatedSession.id);
    if (index != -1) {
      _sessions = List.from(_sessions)..[index] = updatedSession;
      _invalidateHistoryCache();
    }

    // Sort sessions by date (most recent first)
    _sessions.sort((a, b) => b.date.compareTo(a.date));
    _invalidateHistoryCache();

    // Keep HistoryManager's cache in sync so HistoryScreen rebuilds.
    _historyManager?.patchSession(updatedSession);

    // Retrain growth models for ALL affected exercises
    // (both exercises that were in the old session and exercises in the new session)
    for (var exerciseId in allAffectedExerciseIds) {
      await _updateGrowthModel(exerciseId);
    }

    // Recalculate targets for affected exercises
    await _recalculateTargets(allAffectedExerciseIds);

    notifyListeners();
  }

  /// Tail of the in-flight effort writes, so overlapping chip taps run one
  /// after another. See [recordSessionEffort].

  /// Records the once-per-workout effort chip (1 = Easy, 2 = Solid,
  /// 3 = Brutal) for [sessionId] and folds it into the rolling
  /// [effortCalibrationOffset]. Answering is optional — this is only ever
  /// called from a user tap on the post-workout summary screen, never
  /// required to finish a workout.
  ///
  /// Lighter than [updateWorkoutSession]: this only annotates metadata, so
  /// it skips the growth-model/target retraining that method does for
  /// exercise-data changes.
  ///
  /// The chip is re-answerable — the summary screen leaves it tappable — so
  /// the offset is recomputed from every stored answer in date order rather
  /// than folded in incrementally. Folding would count a changed answer
  /// twice (tapping Brutal then Easy would apply both).
  ///
  /// Calls are serialised. Because the chips stay tappable while a write is
  /// in flight and [_recordSessionEffort] captures the pre-call session and
  /// offset for its rollback, two overlapping taps would otherwise let a
  /// failing first call restore that stale snapshot over a second call that
  /// had already committed — leaving storage behind provider state. Queuing
  /// is enough: each call re-reads `_sessions` when its turn comes.
  Future<void> recordSessionEffort(String sessionId, int chipValue) {
    return _queueSessionWrite(() => _recordSessionEffort(sessionId, chipValue));
  }

  Future<void> _recordSessionEffort(String sessionId, int chipValue) async {
    final index = _sessions.indexWhere((s) => s.id == sessionId);
    if (index == -1) return;

    final previousSession = _sessions[index];
    final previousOffset = _effortCalibrationOffset;
    final updated = previousSession.copyWith(sessionEffort: chipValue);

    final nextSessions = List<WorkoutSession>.from(_sessions)
      ..[index] = updated;
    final nextOffset = _recomputeEffortCalibrationOffset(nextSessions);

    // No transaction across boxes here, so on a partial failure put both the
    // session and the offset back the way they were and rethrow — the caller
    // (the summary screen's chip) restores its selection on the throw.
    await _storage.saveWorkoutSession(updated);
    try {
      await _storage.saveSetting(
        _effortCalibrationOffsetKey,
        nextOffset.toString(),
      );
    } catch (_) {
      await _restoreSessionEffort(previousSession, previousOffset);
      rethrow;
    }

    _sessions = nextSessions;
    _effortCalibrationOffset = nextOffset;
    _invalidateHistoryCache();
    _historyManager?.patchSession(updated);
    final routineName = updated.routineId != null
        ? _routines.where((r) => r.id == updated.routineId).firstOrNull?.name
        : null;
    _historyManager?.syncSession(updated, routineName: routineName);

    notifyListeners();
  }

  /// Rebuilds the rolling offset from scratch over every answered session,
  /// oldest first, so the result depends only on the stored answers and not
  /// on how many times the user tapped to get there.
  double _recomputeEffortCalibrationOffset(List<WorkoutSession> sessions) {
    final answered = sessions.where((s) => s.sessionEffort != null).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    var offset = 0.0;
    for (final session in answered) {
      offset = _effortCalibration.updateOffset(offset, session.sessionEffort!);
    }
    return offset;
  }

  /// Best-effort undo of a half-applied [recordSessionEffort]. A failure here
  /// leaves the session row ahead of the stored offset, which the next
  /// answered chip recomputes away; swallowing it keeps the original error
  /// as the one the caller sees.
  Future<void> _restoreSessionEffort(
    WorkoutSession previousSession,
    double previousOffset,
  ) async {
    try {
      await _storage.saveWorkoutSession(previousSession);
    } catch (e, st) {
      debugPrint('Failed to roll back session effort: $e\n$st');
    }
    _effortCalibrationOffset = previousOffset;
  }

  // ==================== ROUTINES ====================

  Future<Routine> createRoutine(
    String name,
    List<String> exerciseIds, {
    Map<String, String>? defaultHandles,
  }) async {
    final routine = Routine(
      id: _uuid.v4(),
      name: name,
      exerciseIds: exerciseIds,
      defaultHandles: defaultHandles,
    );
    await _storage.saveRoutine(routine);
    _routines.add(routine);
    notifyListeners();
    return routine;
  }

  Future<void> updateRoutine(Routine routine) async {
    await _storage.saveRoutine(routine);
    final index = _routines.indexWhere((r) => r.id == routine.id);
    if (index != -1) {
      _routines[index] = routine;
    }
    notifyListeners();
  }

  Future<void> deleteRoutine(String id) async {
    await _storage.deleteRoutine(id);
    _routines.removeWhere((r) => r.id == id);
    notifyListeners();
  }

  // ==================== TARGETS ====================

  Future<void> createTarget({
    required String exerciseId,
    required String type,
    required double targetValue,
  }) async {
    // Get current value from history using Strategy Pattern (Open/Closed Principle)
    double currentValue = _calculateCurrentTargetValue(exerciseId, type);

    // Predict completion date using injected ML service
    DateTime? estimatedDate;
    final growthModel = _growthModels[exerciseId];
    if (growthModel != null) {
      estimatedDate = _mlService.predictTargetCompletion(
        currentValue: currentValue,
        targetValue: targetValue,
        growthModel: growthModel,
      );
    }

    final target = Target(
      id: _uuid.v4(),
      exerciseId: exerciseId,
      targetType: type,
      targetValue: targetValue,
      currentValue: currentValue,
      estimatedCompletionDate: estimatedDate,
      isCompleted: currentValue >= targetValue,
    );

    await _storage.saveTarget(target);
    _targets.add(target);
    notifyListeners();
  }

  /// Recalculate targets for a set of exercises based on full history
  Future<void> _recalculateTargets(Set<String> exerciseIds) async {
    for (var exerciseId in exerciseIds) {
      final relevantTargets = _targets
          .where((t) => t.exerciseId == exerciseId)
          .toList();

      for (var target in relevantTargets) {
        // Recalculate current value from all sessions
        final newValue = _calculateCurrentTargetValue(
          exerciseId,
          target.targetType,
        );

        target.currentValue = newValue;

        // If it was completed but now isn't (e.g. deleted PR session), uncomplete it
        // If it wasn't completed but now is (unlikely on delete, but possible on edit), complete it
        target.isCompleted = newValue >= target.targetValue;

        // Update prediction if not completed using injected ML service
        if (!target.isCompleted) {
          final growthModel = _growthModels[exerciseId];
          if (growthModel != null) {
            target.estimatedCompletionDate = _mlService.predictTargetCompletion(
              currentValue: newValue,
              targetValue: target.targetValue,
              growthModel: growthModel,
            );
          } else {
            target.estimatedCompletionDate = null;
          }
        } else {
          target.estimatedCompletionDate = null;
        }

        await _storage.saveTarget(target);
      }
    }
  }

  /// Calculate the current best value for a target type from all history
  /// Uses Strategy Pattern (Open/Closed Principle) via TargetCalculatorFactory
  double _calculateCurrentTargetValue(String exerciseId, String targetType) {
    // Try to use the strategy pattern first
    final calculator = TargetCalculatorFactory.getCalculator(targetType);
    if (calculator != null) {
      return calculator.calculate(exerciseId, _sessions);
    }

    // Fallback for backward compatibility with unknown types
    double bestValue = 0;

    for (var session in _sessions) {
      for (var log in session.exercises) {
        if (log.exerciseId == exerciseId && log.sets.isNotEmpty) {
          double sessionValue = 0;
          switch (targetType) {
            case 'reps':
              sessionValue = log.sets
                  .map((s) => s.reps)
                  .reduce((a, b) => a > b ? a : b)
                  .toDouble();
              break;
            case 'weight':
              sessionValue = log.sets
                  .map((s) => s.weight)
                  .reduce((a, b) => a > b ? a : b);
              break;
            case 'volume':
              sessionValue = log.totalVolume;
              break;
          }
          if (sessionValue > bestValue) {
            bestValue = sessionValue;
          }
        }
      }
    }
    return bestValue;
  }

  Future<void> _updateTargetsFromSession(WorkoutSession session) async {
    // This is optimzed for adding new sessions, but we can just use the generic recalculate
    // to be safe and consistent, although it's slightly more expensive.
    // Given the scale of mobile data, scanning history is acceptable.
    final exerciseIds = session.exercises.map((e) => e.exerciseId).toSet();
    await _recalculateTargets(exerciseIds);
  }

  Future<void> deleteTarget(String id) async {
    await _storage.deleteTarget(id);
    _targets.removeWhere((t) => t.id == id);
    notifyListeners();
  }

  // ==================== ANALYTICS ====================

  bool get prefersTimedWork =>
      _sessions.any((s) => s.timedWorkSeconds > 0) &&
      !_sessions
          .expand((s) => s.exercises)
          .expand((log) => log.sets)
          .any((set) => !set.isTimeBased && set.volume > 0);

  /// Get volume progression for an exercise
  List<({DateTime date, double volume})> getVolumeProgression(
    String exerciseId,
  ) {
    return comparableExerciseLogs(exerciseId, _sessions)
        .map((entry) => (date: entry.date, volume: entry.log.totalVolume))
        .toList();
  }

  bool hasMixedLoadConventions(String exerciseId) =>
      _sessions
          .expand((session) => session.exercises)
          .where((log) => log.exerciseId == exerciseId)
          .expand((log) => log.sets)
          .map((set) => set.loadConvention)
          .toSet()
          .length >
      1;

  static DateTime weekStartFor(DateTime date) {
    final local = date.toLocal();
    return DateTime(local.year, local.month, local.day - local.weekday + 1);
  }

  /// Muscle volume logged since local Monday midnight, excluding future sessions.
  Map<String, double> getWeeklyVolumeByMuscle({DateTime? asOf}) {
    final volumeByMuscle = <String, double>{};
    final now = asOf ?? DateTime.now();
    final weekAgo = weekStartFor(now);

    // Pre-build exercise map for O(1) lookup
    final exerciseMap = <String, Exercise>{
      for (final e in _allExercises) e.id: e,
    };

    // Iterate directly since _sessions is maintained newest-first.
    // We use continue rather than break in case of external imports
    // that might temporarily violate the newest-first invariant.
    for (final session in _sessions) {
      if (session.date.isBefore(weekAgo) || session.date.isAfter(now)) continue;

      for (final log in session.exercises) {
        final exercise = exerciseMap[log.exerciseId];
        if (exercise == null) continue;

        for (final intensity in exercise.resistanceIntensities.entries) {
          final muscleVolume = log.totalVolume * intensity.value / 10;
          volumeByMuscle[intensity.key] =
              (volumeByMuscle[intensity.key] ?? 0) + muscleVolume;
        }
      }
    }

    return volumeByMuscle;
  }

  bool hasUnknownLoadsSince(DateTime start, {DateTime? asOf}) {
    final now = asOf ?? DateTime.now();
    return _sessions.any(
      (session) =>
          !session.date.isBefore(start) &&
          !session.date.isAfter(now) &&
          session.exercises.any(
            (log) =>
                log.sets.any((set) => set.loadMode == WorkoutLoadMode.unknown),
          ),
    );
  }

  /// Weighted completed sets, kept separate from load volume for bodyweight work.
  Map<String, double> getMuscleTrainingExposure({
    DateTime? since,
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();
    final start = since ?? weekStartFor(now);
    final scores = <String, double>{};
    for (final session in _sessions) {
      if (session.date.isBefore(start) || session.date.isAfter(now)) continue;
      for (final log in session.exercises) {
        final exercise = getExercise(log.exerciseId);
        if (exercise == null) continue;
        final sets = log.sets
            .where((s) => s.reps > 0 || (s.timeTaken ?? 0) > 0)
            .length;
        for (final entry in exercise.resistanceIntensities.entries) {
          if (entry.value > 0 && sets > 0)
            scores[entry.key] =
                (scores[entry.key] ?? 0) + sets * entry.value / 10;
        }
      }
    }
    return scores;
  }

  /// Per-muscle recovery scores using exponential decay (recovery = 1 − e^(−t/τ)).
  Map<String, MuscleRecoveryStatus> getMuscleRecoveryScores() {
    final exerciseMap = {for (final e in _allExercises) e.id: e};
    return _mlService.computeMuscleRecoveryScores(_sessions, exerciseMap);
  }

  /// Per-muscle growth models trained on aggregate weighted volume.
  Map<String, GrowthModel> getMuscleGrowthModels() {
    final exerciseMap = {for (final e in _allExercises) e.id: e};
    final muscleIds = <String>{
      for (final e in _allExercises)
        for (final a in e.muscleActivations) a.muscleGroupId,
    };
    final result = <String, GrowthModel>{};
    for (final id in muscleIds) {
      final points = _mlService.extractMuscleDataPoints(
        id,
        _sessions,
        exerciseMap,
      );
      if (points.length >= 2) {
        result[id] = _mlService.trainGrowthModel(points);
      }
    }
    return result;
  }

  /// Get growth model for an exercise
  GrowthModel? getGrowthModel(String exerciseId) => _growthModels[exerciseId];

  /// Estimate 1RM using Epley formula: weight × (1 + reps / 30).
  static double estimateOneRM(double weight, int reps) {
    if (reps <= 0 || weight <= 0) return 0;
    if (reps == 1) return weight;
    return weight * (1 + reps / 30.0);
  }

  /// Get the best estimated 1RM across all logged sets for an exercise.
  /// Returns null if no sessions exist for the exercise.
  double? getBestOneRM(String exerciseId) {
    double? best;
    for (final entry in comparableExerciseLogs(exerciseId, _sessions)) {
      for (final set in entry.log.sets) {
        final orm = estimateOneRM(set.effectiveWeight, set.reps);
        if (best == null || orm > best) best = orm;
      }
    }
    return best;
  }

  /// Get the longest hold duration across all logged sets for an exercise.
  /// Returns null if no sets with timeTaken exist.
  int? getBestHold(String exerciseId) {
    int? best;
    for (final session in _sessions) {
      for (final log in session.exercises) {
        if (log.exerciseId != exerciseId) continue;
        for (final set in log.sets) {
          if (set.isTimeBased && (best == null || set.timeTaken! > best)) {
            best = set.timeTaken!;
          }
        }
      }
    }
    return best;
  }

  /// Per-exercise contribution to a muscle group's volume within a time window.
  ///
  /// [start]/[end] default to the current calendar week. Results are sorted by contributed
  /// volume (desc). This is a pure, parameterized query intended to double as the
  /// implementation surface for a future Coach agent tool.
  List<({String exerciseId, String name, double volume, GrowthModel? growth})>
  getMuscleExerciseBreakdown(
    String muscleId, {
    DateTime? start,
    DateTime? end,
    bool exposure = false,
  }) {
    final now = DateTime.now();
    final to = end ?? now;
    final from = start ?? weekStartFor(to);
    final exerciseMap = <String, Exercise>{
      for (final e in _allExercises) e.id: e,
    };

    final byExercise = <String, double>{};
    for (final session in _sessions) {
      if (session.date.isBefore(from) || session.date.isAfter(to)) continue;
      for (final log in session.exercises) {
        final exercise = exerciseMap[log.exerciseId];
        if (exercise == null) continue;
        for (final intensity in exercise.resistanceIntensities.entries) {
          if (intensity.key != muscleId) continue;
          byExercise[log.exerciseId] =
              (byExercise[log.exerciseId] ?? 0) +
              (exposure ? log.completedSetCount : log.totalVolume) *
                  intensity.value /
                  10;
        }
      }
    }

    final result =
        byExercise.entries
            .map(
              (e) => (
                exerciseId: e.key,
                name: getExerciseName(e.key),
                volume: e.value,
                growth: exposure ? null : _growthModels[e.key],
              ),
            )
            .toList()
          ..sort((a, b) => b.volume.compareTo(a.volume));
    return result;
  }

  /// Per-session set-by-set progression for an exercise (oldest-first).
  ///
  /// Optionally bounded by [start]/[end]. Each entry holds the working sets
  /// logged for the exercise in that session, so callers can chart weight/reps
  /// per set. Pure & parameterized — also the surface for a future agent tool.
  List<({DateTime date, List<WorkoutSet> sets})> getSetProgression(
    String exerciseId, {
    DateTime? start,
    DateTime? end,
    bool duration = false,
  }) {
    final convention = latestLoadReferences(_sessions)[exerciseId];
    final result = <({DateTime date, List<WorkoutSet> sets})>[];
    // _sessions is maintained newest-first; reverse for oldest-first output.
    for (final session in _sessions.reversed) {
      if (start != null && session.date.isBefore(start)) continue;
      if (end != null && session.date.isAfter(end)) continue;
      if (duration) {
        final timedSets = session.exercises
            .where((log) => log.exerciseId == exerciseId)
            .expand((log) => log.sets)
            .where((set) => set.isTimeBased)
            .toList();
        if (timedSets.isNotEmpty)
          result.add((date: session.date, sets: timedSets));
        continue;
      }
      for (final log in session.exercises) {
        if (log.exerciseId == exerciseId &&
            log.sets.isNotEmpty &&
            log.sets.every(
              (set) => convention?.hasComparableLoad(set) ?? true,
            )) {
          result.add((
            date: session.date,
            sets: log.sets
                .map(
                  (set) => set.loadEncodingVersion == 1
                      ? set.toEffectiveLoad()
                      : set,
                )
                .toList(),
          ));
          break;
        }
      }
    }
    result.sort((a, b) => a.date.compareTo(b.date));
    return result;
  }

  bool tracksDuration(String exerciseId) {
    if (getExercise(exerciseId)?.exerciseType == ExerciseType.timeBased)
      return true;
    final latest = findMostRecentExerciseLog(exerciseId, _sessions);
    return latest?.isTimeBased ?? false;
  }

  /// Last [limit] sessions where [muscleId] was trained (newest-first).
  List<({DateTime date, List<String> exerciseNames, double volume})>
  getRecentMuscleSessionSummaries(
    String muscleId, {
    int limit = 6,
    bool exposure = false,
  }) {
    final exerciseMap = <String, Exercise>{
      for (final e in _allExercises) e.id: e,
    };
    final result =
        <({DateTime date, List<String> exerciseNames, double volume})>[];
    for (final session in _sessions) {
      if (result.length >= limit) break;
      final names = <String>[];
      double vol = 0;
      for (final log in session.exercises) {
        final exercise = exerciseMap[log.exerciseId];
        if (exercise == null) continue;
        final intensity = exercise.resistanceIntensities[muscleId];
        if (intensity == null) continue;
        names.add(exercise.name);
        vol +=
            (exposure ? log.completedSetCount : log.totalVolume) *
            intensity /
            10;
      }
      if (names.isNotEmpty) {
        result.add((date: session.date, exerciseNames: names, volume: vol));
      }
    }
    return result;
  }

  /// Weekly volume for [muscleId] over the last [weeks] weeks, oldest-first.
  List<({DateTime weekStart, double volume})> getMuscleWeeklyVolumeSeries(
    String muscleId, {
    int weeks = 8,
    bool exposure = false,
  }) {
    final now = DateTime.now();
    final exerciseMap = <String, Exercise>{
      for (final e in _allExercises) e.id: e,
    };
    final buckets = <int, double>{};
    final cutoff = now.subtract(Duration(days: weeks * 7));

    for (final session in _sessions) {
      if (session.date.isBefore(cutoff)) continue;
      final weekIndex = now.difference(session.date).inDays ~/ 7;
      if (weekIndex >= weeks) continue;
      for (final log in session.exercises) {
        final exercise = exerciseMap[log.exerciseId];
        if (exercise == null) continue;
        for (final intensity in exercise.resistanceIntensities.entries) {
          if (intensity.key != muscleId) continue;
          buckets[weekIndex] =
              (buckets[weekIndex] ?? 0) +
              (exposure ? log.completedSetCount : log.totalVolume) *
                  intensity.value /
                  10;
        }
      }
    }

    // weekIndex 0 = this week, weeks-1 = oldest; return oldest-first
    return List.generate(weeks, (i) => weeks - 1 - i)
        .map(
          (wi) => (
            weekStart: now.subtract(Duration(days: (wi + 1) * 7)),
            volume: buckets[wi] ?? 0,
          ),
        )
        .toList();
  }

  // ==================== QUICK STATS ====================

  Future<Map<String, dynamic>> getQuickStats() async {
    return await _storage.getQuickStats();
  }

  // ==================== BACKUP ====================

  Future<String> exportAllData() async {
    return await _storage.exportAllData();
  }

  Future<void> importData(String jsonData, {bool refresh = true}) async {
    await _storage.importData(jsonData);
    if (refresh) await refreshAfterImport();
  }

  Future<void> refreshAfterImport() async {
    await _historyManager?.loadSessions();
    await loadAllData();
    await _trainAllGrowthModels();
  }
}
