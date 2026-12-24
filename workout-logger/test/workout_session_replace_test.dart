import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/sqlite_storage_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

WorkoutSession session(Map<String, List<int>> repsByExercise) => WorkoutSession(
  id: 's1',
  date: DateTime(2025),
  duration: 60,
  exercises: [
    for (final MapEntry(key: id, value: reps) in repsByExercise.entries)
      ExerciseLog(
        exerciseId: id,
        sets: [for (final r in reps) WorkoutSet(weight: 50, reps: r)],
      ),
  ],
);

void main() {
  test('a failed replacement keeps the old workout, and a retry leaves no old rows', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final storage = SqliteStorageService(
      databasePathOverride: inMemoryDatabasePath,
    );
    await storage.init();
    addTearDown(() => storage.database.close());

    Future<Map<String, List<int>>> saved() async => {
      for (final log in (await storage.getWorkoutSession('s1'))!.exercises)
        log.exerciseId: [for (final set in log.sets) set.reps],
    };
    Future<int> rows(String table) async =>
        (await storage.database.query(table)).length;

    final original = {
      'squat': [5, 6],
      'bench_press': [7, 8],
    };
    await storage.saveWorkoutSession(session(original));
    await storage.database.execute(
      'CREATE TRIGGER reject BEFORE INSERT ON sets WHEN NEW.reps = 99 '
      "BEGIN SELECT RAISE(ABORT, 'rejected'); END",
    );
    await expectLater(
      storage.saveWorkoutSession(
        session({
          'squat': [1, 99],
        }),
      ),
      throwsA(isA<DatabaseException>()),
    );
    expect(await saved(), original);
    expect((await rows('exercise_logs'), await rows('sets')), (2, 4));

    final shorter = {
      'deadlift': [3],
    };
    await storage.saveWorkoutSession(session(shorter));
    expect(await saved(), shorter);
    expect((await rows('exercise_logs'), await rows('sets')), (1, 1));
  });
}
