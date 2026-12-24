import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/managers/program_manager.dart';
import 'package:repforge/services/workout_csv_import.dart';
import 'package:repforge/services/workout_csv_parser.dart';
import 'package:repforge/services/workout_provider.dart';

import 'test_utils/mock_ml_service.dart';
import 'test_utils/mock_storage_service.dart';

const header =
    'title,start_time,end_time,description,exercise_title,exercise_notes,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe';

String row(
  String exercise, {
  String day = '1',
  String weight = '80',
  String reps = '5',
  String seconds = '',
}) =>
    'Push,"$day Jul 2025, 08:00","$day Jul 2025, 09:00",,$exercise,,0,normal,$weight,$reps,,$seconds,';

WorkoutCsvFile hevy(List<String> rows) =>
    WorkoutCsvParser.parse([header, ...rows].join('\n'));

void main() {
  late MockStorageService storage;
  late WorkoutProvider provider;

  Future<WorkoutProvider> open() async {
    final opened = WorkoutProvider(
      storage,
      mlService: MockMLService(),
      programManager: ProgramManager(storage),
    );
    await opened.init();
    addTearDown(opened.dispose);
    return opened;
  }

  setUp(() async {
    storage = MockStorageService();
    provider = await open();
  });

  CsvImportPlan plan(WorkoutCsvFile file, [WorkoutCsvUnit? unit]) =>
      provider.planCsvImport(file, unit ?? file.unit!);

  test('planning saves nothing', () async {
    final result = plan(hevy([row('Bench Press (Barbell)')]));
    expect(result.newSessions, hasLength(1));
    expect(await storage.getAllWorkoutSessions(), isEmpty);
    expect(provider.sessions, isEmpty);
  });

  test(
    'saves workouts under the matching exercise with title and length',
    () async {
      final report = await provider.importCsvPlan(
        plan(hevy([row('Bench Press (Barbell)')])),
      );
      expect(report.added, 1);
      final saved = (await storage.getAllWorkoutSessions()).single;
      expect(saved.date, DateTime(2025, 7, 1, 8));
      expect(saved.duration, 60);
      expect(saved.importSource!['origin'], 'hevy');
      expect(saved.importSource!['rawRecord']['title'], 'Push');
      expect(saved.exercises.single.exerciseId, 'bench_press');
      expect(saved.exercises.single.sets.single.weight, 80);
      expect(provider.sessions.single.id, saved.id);
    },
  );

  test('importing the same file twice adds nothing the second time', () async {
    final file = hevy([row('Bench Press (Barbell)'), row('Zercher Carry')]);
    await provider.importCsvPlan(plan(file));
    final exercises = provider.allExercises.length;
    final again = plan(file);
    expect(again.newSessions, isEmpty);
    expect(again.alreadySaved, 1);
    await provider.importCsvPlan(again);
    expect(await storage.getAllWorkoutSessions(), hasLength(1));
    expect(provider.allExercises, hasLength(exercises));
  });

  test('leaves out a workout already saved from somewhere else', () async {
    await storage.saveWorkoutSession(
      WorkoutSession(
        id: 'hc:1',
        date: DateTime(2025, 7, 1, 8, 0, 40),
        exercises: const [],
        duration: 60,
      ),
    );
    await provider.loadAllData();
    expect(plan(hevy([row('Squat')])).alreadySaved, 1);
  });

  test(
    'creates unknown exercises once and keeps them after a restart',
    () async {
      final result = plan(
        hevy([
          row('Bicep Curl (Barbell)'),
          row('Bicep Curl (Barbell)', day: '2'),
        ]),
      );
      expect(result.newExercises.single.name, 'Bicep Curl (Barbell)');
      await provider.importCsvPlan(result);
      final reopened = await open();
      final id = reopened.sessions.first.exercises.single.exerciseId;
      final exercise = reopened.getExercise(id)!;
      expect(exercise.name, 'Bicep Curl (Barbell)');
      expect(exercise.isCustom, isTrue);
      expect(exercise.primaryMuscle, 'biceps');
    },
  );

  test('a blank title and "Workout" at the same time are one workout', () async {
    final report = await provider.importCsvPlan(
      plan(
        hevy([
          row('Squat').replaceFirst('Push', ''),
          row('Bench Press (Barbell)').replaceFirst('Push', 'Workout'),
        ]),
      ),
    );
    expect(report.added, 1);
    final saved = (await storage.getAllWorkoutSessions()).single;
    expect(saved.exercises, hasLength(2));
  });

  test('a restart brings targets up to date with imported workouts', () async {
    await provider.importCsvPlan(plan(hevy([row('Bench Press (Barbell)')])));
    await storage.saveTarget(
      Target(
        id: 'stale',
        exerciseId: 'bench_press',
        targetType: 'weight',
        targetValue: 100,
        currentValue: 0,
      ),
    );
    final reopened = await open();
    expect(reopened.targets.single.currentValue, 80);
  });

  test('leaves out a workout saved while the preview was open', () async {
    final stale = plan(hevy([row('Zercher Carry')]));
    await storage.saveWorkoutSession(
      WorkoutSession(
        id: 'hc:1',
        date: DateTime(2025, 7, 1, 8, 0, 40),
        exercises: const [],
        duration: 60,
      ),
    );
    await provider.loadAllData();
    final exercises = provider.allExercises.length;
    final report = await provider.importCsvPlan(stale);
    expect((report.added, report.current), (0, 1));
    expect(provider.sessions, hasLength(1));
    expect(provider.allExercises, hasLength(exercises));
  });

  test('a hold becomes a timed exercise', () async {
    final result = plan(
      hevy([row('Wall Sit', weight: '', reps: '', seconds: '45')]),
    );
    expect(result.newExercises.single.exerciseType, ExerciseType.timeBased);
    expect(
      result.newSessions.single.exercises.single.sets.single.isTimeBased,
      isTrue,
    );
  });

  test('converts pounds, including drops, to kilograms', () {
    final file = hevy([
      row('Squat', weight: '100'),
      row('Squat', weight: '50').replaceFirst('normal', 'dropset'),
    ]);
    final set = plan(
      file,
      WorkoutCsvUnit.lbs,
    ).newSessions.single.exercises.single.sets.single;
    expect(set.weight, closeTo(45.36, 0.01));
    expect(set.isDropset, isTrue);
    expect(set.drops!.single.weight, closeTo(22.68, 0.01));
  });

  test('never counts help from an assisted machine as weight lifted', () {
    final set = plan(hevy([row('Pull Up (Assisted)', weight: '30')]))
        .newSessions
        .single
        .exercises
        .single
        .sets
        .single;
    expect(set.loadMode, WorkoutLoadMode.unknown);
    expect(set.weight, 30);
    expect(set.volume, 0);
  });

  test('joins two names for one exercise into a single log', () {
    final session = plan(
      hevy([
        row('Pull Up', weight: ''),
        row('Pull Up (Weighted)', weight: '10'),
      ]),
    ).newSessions.single;
    expect(session.exercises.single.exerciseId, 'pull_ups');
    expect(session.exercises.single.sets, hasLength(2));
  });
}
