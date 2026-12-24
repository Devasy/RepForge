import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'exercise_name_matcher.dart';
import 'workout_csv_parser.dart';

/// What importing a Hevy or Strong file would add. Building it saves nothing.
class CsvImportPlan {
  const CsvImportPlan({
    required this.file,
    required this.newSessions,
    required this.alreadySaved,
    required this.matches,
    required this.newExercises,
  });

  final WorkoutCsvFile file;
  final List<WorkoutSession> newSessions;
  final int alreadySaved;

  /// Names in the file, with the existing exercise each one will use.
  final Map<String, Exercise> matches;
  final List<Exercise> newExercises;

  int get setCount => newSessions.fold(
    0,
    (sum, session) =>
        sum + session.exercises.fold(0, (n, log) => n + log.sets.length),
  );
}

class WorkoutCsvImport {
  WorkoutCsvImport({
    required this.file,
    required this.unit,
    required Iterable<Exercise> exercises,
    required this.existing,
  }) : _matcher = ExerciseNameMatcher(exercises),
       _exercisesById = {for (final e in exercises) e.id: e};

  /// Apps round start times differently, so the same workout can be a bit off.
  static const _sameStart = Duration(minutes: 2);

  final WorkoutCsvFile file;
  final WorkoutCsvUnit unit;
  final List<WorkoutSession> existing;
  final ExerciseNameMatcher _matcher;
  final Map<String, Exercise> _exercisesById;
  final Map<String, Exercise> _resolved = {};
  final Set<String> _createdIds = {};

  CsvImportPlan plan() {
    final fresh = file.workouts.where((w) => !_isSaved(w)).toList();
    _resolveExercises(fresh);
    return CsvImportPlan(
      file: file,
      newSessions: fresh.map(_session).toList(),
      alreadySaved: file.workouts.length - fresh.length,
      matches: {
        for (final MapEntry(key: name, value: exercise) in _resolved.entries)
          if (!_createdIds.contains(exercise.id)) name: exercise,
      },
      newExercises: {
        for (final exercise in _resolved.values)
          if (_createdIds.contains(exercise.id)) exercise.id: exercise,
      }.values.toList(),
    );
  }

  String _sessionId(CsvWorkout workout) =>
      '${file.source.name}:${workout.start.toIso8601String()}:${workout.title}';

  bool _isSaved(CsvWorkout workout) =>
      isSaved(_sessionId(workout), workout.start, existing);

  static bool isSaved(
    String id,
    DateTime start,
    Iterable<WorkoutSession> sessions,
  ) => sessions.any(
    (session) =>
        session.id == id || session.date.difference(start).abs() < _sameStart,
  );

  void _resolveExercises(List<CsvWorkout> workouts) {
    final byName = <String, List<CsvExercise>>{};
    for (final exercise in workouts.expand((w) => w.exercises)) {
      (byName[exercise.name] ??= []).add(exercise);
    }
    for (final MapEntry(key: name, value: logs) in byName.entries) {
      _resolved[name] = _matcher.match(name) ?? _ownExercise(name, logs);
    }
  }

  /// The ID comes from the name, so a later import reuses the same exercise.
  Exercise _ownExercise(String name, List<CsvExercise> logs) {
    final key = 'repforge:csv-exercise:${name.toLowerCase()}';
    final id = 'custom_${const Uuid().v5(Namespace.url.value, key)}';
    final saved = _exercisesById[id];
    if (saved != null) return saved;
    _createdIds.add(id);
    final muscle = guessPrimaryMuscle(name);
    final timed = logs.expand((log) => log.sets).every((set) => set.reps == 0);
    return Exercise(
      id: id,
      name: name,
      muscleActivations: [
        if (muscle != null)
          MuscleActivation(muscleGroupId: muscle, activationPercentage: 100),
      ],
      category: 'other',
      isCustom: true,
      exerciseType: timed ? ExerciseType.timeBased : ExerciseType.weightAndReps,
    );
  }

  WorkoutSession _session(CsvWorkout workout) {
    final logs = <String, ExerciseLog>{};
    for (final source in workout.exercises) {
      final id = _resolved[source.name]!.id;
      final log = logs[id] ?? ExerciseLog(exerciseId: id, sets: []);
      final notes = [?log.notes, ?source.notes].join('\n');
      logs[id] = log.copyWith(
        sets: [
          ...log.sets,
          for (final set in source.sets) _set(set, id, source.name, workout),
        ],
        notes: notes.isEmpty ? null : notes,
      );
    }
    return WorkoutSession(
      id: _sessionId(workout),
      date: workout.start,
      exercises: logs.values.toList(),
      duration: workout.minutes,
      notes: workout.notes,
      importSource: {
        'origin': file.source.name,
        'rawRecord': {'title': workout.title},
        'timingReconstructed': false,
      },
    );
  }

  WorkoutSet _set(CsvSet set, String id, String name, CsvWorkout workout) {
    final assisted = name.toLowerCase().contains('assisted');
    // Neither app exports body weight, so these loads are not known.
    final unknownLoad =
        assisted || (isBodyweightExercise(id) && set.weight == 0);
    return WorkoutSet(
      weight: unit.toKg(set.weight),
      reps: set.reps,
      timeTaken: set.seconds > 0 ? set.seconds : null,
      timestamp: workout.start,
      isDropset: set.drops.isNotEmpty,
      drops: set.drops.isEmpty
          ? null
          : [
              for (final drop in set.drops)
                DropsetEntry(weight: unit.toKg(drop.weight), reps: drop.reps),
            ],
      loadMode: unknownLoad
          ? WorkoutLoadMode.unknown
          : WorkoutLoadMode.external,
    );
  }
}
