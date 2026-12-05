import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/data/exercise_database.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/models/sleep_hr_models.dart';
import 'package:repforge/services/ai/coach_tool_service.dart';
import 'package:repforge/services/interfaces/health_connect_service_interface.dart';
import 'package:repforge/services/interfaces/storage_service_interface.dart';
import 'package:repforge/services/managers/health_history_manager.dart';
import 'package:repforge/services/managers/pr_manager.dart';
import 'package:repforge/services/ml_service.dart';
import 'package:repforge/services/managers/program_manager.dart';
import 'package:repforge/services/workout_provider.dart';
import 'package:google_generative_ai/google_generative_ai.dart';

class FakeStorageService implements IStorageService {
  final Map<String, String> _settings = {};
  final Map<String, PersonalRecord> _prs = {};

  // Populated by tests that need WorkoutProvider.load() to actually see
  // data (e.g. muscle-group resolution needs real MuscleGroup/Exercise
  // rows). Left empty for tests that never call load().
  List<WorkoutSession> sessions = [];
  List<Exercise> exercises = [];

  @override
  Future<String?> getSetting(String key) async => _settings[key];

  @override
  Future<void> saveSetting(String key, String value) async {
    _settings[key] = value;
  }

  @override
  Future<List<PersonalRecord>> getAllPersonalRecords() async =>
      _prs.values.toList();

  @override
  Future<PersonalRecord?> getPersonalRecord(String exerciseId) async =>
      PersonalRecord.aggregate(
        _prs.values.where((r) => r.exerciseId == exerciseId),
      );

  @override
  Future<void> savePersonalRecord(PersonalRecord record) async {
    _prs[record.storageKey] = record;
  }

  @override
  Future<List<WorkoutSession>> getAllWorkoutSessions() async =>
      List.from(sessions);

  @override
  Future<List<Routine>> getAllRoutines() async => [];

  @override
  Future<List<Target>> getAllTargets() async => [];

  @override
  Future<List<MuscleGroup>> getAllMuscleGroups() async => MuscleGroups.getAll();

  @override
  Future<List<Exercise>> getAllExercises() async => List.from(exercises);

  @override
  Future<List<TrainingProgram>> getAllTrainingPrograms() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeHealthConnectService implements IHealthConnectService {
  FakeHealthConnectService({this.sleep = const []});
  final List<SleepPeriod> sleep;

  @override
  Future<List<SleepPeriod>> readSleepSessions(
    DateTime start,
    DateTime end,
  ) async => sleep
      .where((p) => p.end.isAfter(start) && p.start.isBefore(end))
      .toList();
  @override
  Future<Set<HealthReadType>> grantedReadTypes() async => {
    HealthReadType.sleep,
    HealthReadType.heartRate,
    HealthReadType.restingHeartRate,
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeHealthHistoryManager extends HealthHistoryManager {
  FakeHealthHistoryManager(super.hc, super.storage);

  @override
  Future<SleepHrSnapshot?> sleepNight(DateTime morning) async {
    return SleepHrSnapshot(
      sleepStart: morning.subtract(const Duration(hours: 8)),
      sleepEnd: morning,
      p5Bpm: 52 + (morning.day % 4),
      p95Bpm: 70,
      segments: [
        SleepHrSegment(
          windowStart: morning.subtract(const Duration(hours: 7)),
          minBpm: 50,
          maxBpm: 65,
          avgBpm: 55.0,
          stage: 'deep',
        ),
        SleepHrSegment(
          windowStart: morning.subtract(const Duration(hours: 5)),
          minBpm: 52,
          maxBpm: 68,
          avgBpm: 58.0,
          stage: 'light',
        ),
      ],
      stageStats: [],
    );
  }
}

class FakeWorkoutProvider extends WorkoutProvider {
  FakeWorkoutProvider(super.storage)
    : super(mlService: MLService(), programManager: ProgramManager(storage));
}

void main() {
  group('Pullups Volume Calculation', () {
    test('standard exercise volume defaults to weight * reps', () {
      final set = WorkoutSet(weight: 80.0, reps: 8);
      expect(
        set.calculateVolume(userBodyWeight: 75.0, isAssistedBW: false),
        640.0,
      );
    });

    test('assisted pullups volume uses (BW - assist + extra) * reps', () {
      // weight and assistWeight are deliberately DIFFERENT here: weight is
      // set to a value (99 kg) that would never plausibly be used as the
      // assist amount, so this test can only pass if calculateVolume
      // actually reads assistWeight (15 kg) rather than weight.
      // 75 kg bodyweight, 15 kg assist weight, 8 reps
      // Effective load = 75 - 15 = 60 kg -> 60 * 8 = 480 kg volume
      // (Using `weight` instead of `assistWeight` would instead give
      // max(0, 75 - 99) * 8 = 0 kg volume.)
      final set = WorkoutSet(weight: 99.0, reps: 8, assistWeight: 15.0);
      expect(
        set.calculateVolume(userBodyWeight: 75.0, isAssistedBW: true),
        480.0,
      );
    });

    test('weighted pullups with assist=0 and extraWeight', () {
      // 75 kg bodyweight, 0 kg assist, +10 kg extra, 5 reps
      // Effective load = 75 - 0 + 10 = 85 kg -> 85 * 5 = 425 kg volume
      final set = WorkoutSet(
        weight: 0.0,
        reps: 5,
        assistWeight: 0.0,
        extraWeight: 10.0,
      );
      expect(
        set.calculateVolume(userBodyWeight: 75.0, isAssistedBW: true),
        425.0,
      );
    });
  });

  group('MLService - Past 3 Sessions Trend & Deload Protection', () {
    final mlService = MLService();

    test('recommends double progression based on last session when normal', () {
      final s0 = [WorkoutSet(weight: 50.0, reps: 10)];
      final recs = mlService.recommendSets(lastSession: s0, maxReps: 12);
      expect(recs.first.weight, 50.0);
      expect(recs.first.reps, 11);
    });

    test('recovers correctly from deload week using pre-deload baseline', () {
      // Session 1 (pre-deload): 60kg x 10
      final s1 = [WorkoutSet(weight: 60.0, reps: 10)];
      // Session 0 (deload week): 40kg x 8 (significant drop in load)
      final s0 = [WorkoutSet(weight: 40.0, reps: 8)];

      final recs = mlService.recommendSets(
        lastSession: s0,
        pastSessions: [s0, s1],
        maxReps: 12,
      );

      // Should anchor on pre-deload 60kg baseline instead of 40kg deload
      expect(recs.first.weight, 60.0);
      expect(recs.first.reps, 10);
      expect(recs.first.reasoning, contains('Resuming training after deload'));
    });

    // The recency window is 21 days. Duration.inDays truncates, so comparing
    // it would keep a deload 21 days and 23 hours old inside the window.
    group('deload recency window boundary', () {
      final asOf = DateTime(2026, 8, 1, 12);

      List<SetRecommendation> recsAged(Duration age) {
        final deloadAt = asOf.subtract(age);
        final s1 = [
          WorkoutSet(
            weight: 60.0,
            reps: 10,
            timestamp: deloadAt.subtract(const Duration(days: 3)),
          ),
        ];
        final s0 = [WorkoutSet(weight: 40.0, reps: 8, timestamp: deloadAt)];
        return mlService.recommendSets(
          lastSession: s0,
          pastSessions: [s0, s1],
          maxReps: 12,
          asOf: asOf,
        );
      }

      test('exactly 21 days old still counts as recent', () {
        expect(
          recsAged(const Duration(days: 21)).first.reasoning,
          contains('Resuming training after deload'),
        );
      });

      test('21 days and 23 hours old is outside the window', () {
        expect(
          recsAged(const Duration(days: 21, hours: 23)).first.reasoning,
          isNot(contains('Resuming training after deload')),
        );
      });
    });
  });

  group('PRManager - Handle Variations Scoping', () {
    late FakeStorageService fakeStorage;
    late PRManager prManager;

    setUp(() {
      fakeStorage = FakeStorageService();
      prManager = PRManager(fakeStorage);
    });

    test('tracks PRs separately for Rope vs Bar handles', () async {
      await prManager.load();

      final ropeSession = WorkoutSession(
        id: 's1',
        date: DateTime.now(),
        exercises: [
          ExerciseLog(
            exerciseId: 'tricep_pushdown',
            handle: 'Rope',
            sets: [WorkoutSet(weight: 30.0, reps: 10, handle: 'Rope')],
          ),
        ],
        duration: 30,
      );

      final barSession = WorkoutSession(
        id: 's2',
        date: DateTime.now(),
        exercises: [
          ExerciseLog(
            exerciseId: 'tricep_pushdown',
            handle: 'Bar',
            sets: [WorkoutSet(weight: 40.0, reps: 10, handle: 'Bar')],
          ),
        ],
        duration: 30,
      );

      await prManager.checkAndUpdatePRs(ropeSession);
      await prManager.checkAndUpdatePRs(barSession);

      final ropePR = prManager.getRecord('tricep_pushdown', handle: 'Rope');
      final barPR = prManager.getRecord('tricep_pushdown', handle: 'Bar');

      expect(ropePR?.bestWeight, 30.0);
      expect(barPR?.bestWeight, 40.0);
    });
  });

  group('CoachToolService - Sleeping HR Analytics Tool', () {
    late FakeStorageService storage;
    late FakeWorkoutProvider wp;
    late FakeHealthConnectService hc;
    late FakeHealthHistoryManager hh;
    late PRManager pr;
    late CoachToolService coachToolService;

    setUp(() {
      storage = FakeStorageService();
      wp = FakeWorkoutProvider(storage);
      hc = FakeHealthConnectService();
      hh = FakeHealthHistoryManager(hc, storage);
      pr = PRManager(storage);
      coachToolService = CoachToolService(
        workoutProvider: wp,
        prManager: pr,
        healthHistory: hh,
      );
    });

    test(
      'get_sleeping_hr_analytics computes p5, p25, mean, stdev, variance and chart series',
      () async {
        final call = FunctionCall('get_sleeping_hr_analytics', {'days': 14});
        final res = await coachToolService.handleCall(call);

        expect(res.containsKey('error'), isFalse);
        expect(res['days_analyzed'], 14);
        expect(res['valid_nights_count'], 14);

        final summary = res['overall_summary'] as Map<String, dynamic>;
        expect(summary.containsKey('mean_p5_sleeping_hr'), isTrue);
        expect(summary.containsKey('stdev_p5_sleeping_hr'), isTrue);
        expect(summary.containsKey('variance_p5_sleeping_hr'), isTrue);
        expect(summary.containsKey('trend_direction'), isTrue);

        expect(res['labels'], isA<List<String>>());
        final series = res['series']! as List;
        expect(series, hasLength(3)); // P5, P25, Mean
        expect((series[0] as Map)['name'], 'P5 Sleeping HR');
        expect((series[0] as Map)['values'], hasLength(14));
        expect(res.containsKey('genui_chart_props'), isFalse);
      },
    );
  });

  group('CoachToolService - health/muscle-group tool correctness fixes', () {
    late FakeStorageService storage;
    late FakeWorkoutProvider wp;
    late PRManager pr;

    setUp(() {
      storage = FakeStorageService();
      wp = FakeWorkoutProvider(storage);
      pr = PRManager(storage);
    });

    test('get_health_metrics returns an error when no HealthHistoryManager '
        'is wired up (_hh == null), instead of throwing', () async {
      final coachToolService = CoachToolService(
        workoutProvider: wp,
        prManager: pr,
      ); // no healthHistory
      final call = FunctionCall('get_health_metrics', {'days': 14});
      final res = await coachToolService.handleCall(call);

      expect(res.containsKey('error'), isTrue);
      expect(res['error'], contains('Health Connect'));
    });

    test(
      'health metrics return observed nights in the rolling range',
      () async {
        final now = DateTime.now();
        final morning = DateTime(now.year, now.month, now.day - 1, 8);
        final hh = HealthHistoryManager(
          FakeHealthConnectService(
            sleep: [
              SleepPeriod(
                start: morning.subtract(const Duration(hours: 7)),
                end: morning,
              ),
              SleepPeriod(
                start: morning.add(const Duration(hours: 41)),
                end: morning.add(const Duration(days: 2)),
              ),
            ],
          ),
          storage,
        );
        final result = await CoachToolService(
          workoutProvider: wp,
          prManager: pr,
          healthHistory: hh,
        ).handleCall(FunctionCall('get_health_metrics', {'days': 14}));
        expect(result['record_count'], 1);
        expect(result['missing_nights'], 13);
        final night = (result['sleep_records'] as List).single as Map;
        expect(night['date'], HealthHistoryManager.dateKey(morning));
        expect(night['total_hours'], 7);
      },
    );

    test('correlation pairs prior sleep and selected pull-up load', () async {
      final now = DateTime.now();
      final mornings = [
        for (var i = 6; i >= 4; --i)
          DateTime(now.year, now.month, now.day - i, 8),
      ];
      storage.exercises = [
        ExerciseDatabase.getAll().firstWhere((e) => e.id == 'pull_ups'),
      ];
      storage.sessions = [
        for (var i = 0; i < mornings.length; ++i)
          WorkoutSession(
            id: 'pull-$i',
            date: mornings[i].add(Duration(hours: i == 0 ? -1 : 1)),
            duration: 30,
            exercises: [
              ExerciseLog(
                exerciseId: 'pull_ups',
                sets: [
                  WorkoutSet(weight: 5, assistWeight: 5, reps: 13),
                  WorkoutSet(weight: 0, assistWeight: 0, reps: 5 + i),
                ],
              ),
            ],
          ),
      ];
      await wp.loadAllData();
      final hh = HealthHistoryManager(
        FakeHealthConnectService(
          sleep: [
            for (var i = 0; i < mornings.length; ++i)
              SleepPeriod(
                start: mornings[i].subtract(Duration(hours: 6 + i)),
                end: mornings[i],
              ),
            SleepPeriod(
              start: mornings[1].add(const Duration(hours: 6)),
              end: mornings[1].add(const Duration(hours: 7)),
            ),
          ],
        ),
        storage,
      );
      final service = CoachToolService(
        workoutProvider: wp,
        prManager: pr,
        healthHistory: hh,
      );
      final result = await service.handleCall(
        FunctionCall('analyze_health_workout_correlation', {
          'days': 14,
          'x_metric': 'sleep_hours',
          'y_metric': 'exercise_max_reps',
          'exercise_name': 'Pull-ups',
          'load_scope': 'unassisted',
        }),
      );
      expect(result['sample_count'], 2, reason: result.toString());
      final points = result['points'] as List;
      expect(points.map((p) => p['y']), [6, 7]);
      expect(points.map((p) => p['x']), [7, 8]);

      final rawWeight = await service.handleCall(
        FunctionCall('analyze_health_workout_correlation', {
          'days': 14,
          'x_metric': 'sleep_hours',
          'y_metric': 'exercise_max_weight',
          'exercise_name': 'Pull-ups',
        }),
      );
      expect(rawWeight['error'], contains('Insufficient paired data'));

      final unknownDeep = await service.handleCall(
        FunctionCall('analyze_health_workout_correlation', {
          'days': 14,
          'x_metric': 'deep_sleep_min',
          'y_metric': 'exercise_max_reps',
          'exercise_name': 'Pull-ups',
          'load_scope': 'unassisted',
        }),
      );
      expect(unknownDeep['sample_count'], 0);
    });

    test('constant sleep has no numerical correlation or trendline', () async {
      final now = DateTime.now();
      final days = [
        for (var i = 6; i >= 4; --i)
          DateTime(now.year, now.month, now.day - i, 8),
      ];
      storage.sessions = [
        for (var i = 0; i < days.length; i++)
          WorkoutSession(
            id: 'constant-$i',
            date: days[i].add(const Duration(hours: 1)),
            duration: 10 * (i + 1),
            exercises: [],
          ),
      ];
      await wp.loadAllData();
      final service = CoachToolService(
        workoutProvider: wp,
        prManager: pr,
        healthHistory: HealthHistoryManager(
          FakeHealthConnectService(
            sleep: [
              for (final end in days)
                SleepPeriod(
                  start: end.subtract(const Duration(minutes: 6)),
                  end: end,
                ),
            ],
          ),
          storage,
        ),
      );
      final result = await service.handleCall(
        FunctionCall('analyze_health_workout_correlation', {
          'y_metric': 'session_duration',
        }),
      );
      expect(result['sample_count'], 3);
      expect(result['pearson_r'], isNull);
      expect(result['trendline'], isNull);
    });

    test('fixed assistance excludes legacy and mixed-load sets', () async {
      final now = DateTime.now();
      final days = [
        for (var i = 6; i >= 5; --i)
          DateTime(now.year, now.month, now.day - i, 8),
      ];
      storage.exercises = [
        ExerciseDatabase.getAll().firstWhere(
          (exercise) => exercise.id == 'pull_ups',
        ),
      ];
      storage.sessions = [
        for (var i = 0; i < days.length; i++)
          WorkoutSession(
            id: 'assisted-$i',
            date: days[i].add(const Duration(hours: 1)),
            duration: 30,
            exercises: [
              ExerciseLog(
                exerciseId: 'pull_ups',
                sets: [
                  WorkoutSet(
                    weight: 15,
                    assistWeight: 15,
                    bodyWeightAtLog: 70,
                    reps: 5 + i,
                  ),
                  WorkoutSet(
                    weight: 15,
                    assistWeight: 15,
                    bodyWeightAtLog: 70,
                    extraWeight: 4,
                    reps: 15,
                  ),
                  WorkoutSet(weight: 15, assistWeight: 15, reps: 17),
                ],
              ),
            ],
          ),
      ];
      await wp.loadAllData();
      final service = CoachToolService(
        workoutProvider: wp,
        prManager: pr,
        healthHistory: HealthHistoryManager(
          FakeHealthConnectService(
            sleep: [
              for (var i = 0; i < days.length; i++)
                SleepPeriod(
                  start: days[i].subtract(Duration(hours: 7 + i)),
                  end: days[i],
                ),
            ],
          ),
          storage,
        ),
      );
      final result = await service.handleCall(
        FunctionCall('analyze_health_workout_correlation', {
          'y_metric': 'exercise_max_reps',
          'exercise_name': 'Pull-ups',
          'load_scope': 'assisted',
          'load_kg': 15,
        }),
      );
      expect(result['sample_count'], 2);
      expect((result['points'] as List).map((point) => point['y']), [5, 6]);
    });

    test('analyze_health_workout_correlation returns an error for '
        'insufficient paired data instead of fabricating a result', () async {
      // Regression test: this tool used to fall back to synthetic data when
      // there weren't enough real (sleep, workout) pairs on the same day.
      // With no HealthHistoryManager wired up, no x (sleep) values are ever
      // collected, so even a real logged workout session yields zero valid
      // (x, y) pairs — the tool must report that honestly rather than
      // inventing a correlation.
      storage.sessions = [
        WorkoutSession(
          id: 's1',
          date: DateTime.now(),
          exercises: [
            ExerciseLog(
              exerciseId: 'squat',
              sets: [WorkoutSet(weight: 100.0, reps: 5)],
            ),
          ],
          duration: 30,
        ),
      ];
      await wp.loadAllData();

      final coachToolService = CoachToolService(
        workoutProvider: wp,
        prManager: pr,
      ); // no healthHistory
      final call = FunctionCall('analyze_health_workout_correlation', {
        'days': 60,
      });
      final res = await coachToolService.handleCall(call);

      expect(res.containsKey('error'), isTrue);
      expect(res['error'], contains('Insufficient paired data'));
    });

    test(
      'get_muscle_group_volume resolves a multi-word display name '
      '("Quadriceps") to its muscle-group id and aggregates real volume',
      () async {
        // Regression test: resolution used to compare the raw group name
        // against Exercise.primaryMuscle (an id like "quads") via substring
        // matching, which false-missed "Quadriceps". With ID-based resolution
        // via _resolveMuscleGroup, a squat session's volume must actually show
        // up under the "Quadriceps" total, not silently stay at zero.
        storage.exercises = [
          Exercise(
            id: 'squat',
            name: 'Squat',
            category: 'compound',
            muscleActivations: [
              MuscleActivation(
                muscleGroupId: 'quads',
                activationPercentage: 100,
              ),
            ],
          ),
        ];
        storage.sessions = [
          WorkoutSession(
            id: 's1',
            date: DateTime.now(),
            exercises: [
              ExerciseLog(
                exerciseId: 'squat',
                sets: [WorkoutSet(weight: 100.0, reps: 5)],
              ),
            ],
            duration: 30,
          ),
        ];
        await wp.loadAllData();

        final coachToolService = CoachToolService(
          workoutProvider: wp,
          prManager: pr,
        ); // no healthHistory
        final call = FunctionCall('get_muscle_group_volume', {
          'muscle_groups': ['Quadriceps'],
          'days': 60,
        });
        final res = await coachToolService.handleCall(call);

        expect(res.containsKey('error'), isFalse);
        final totals = res['totals'] as Map;
        expect(totals['Quadriceps'], 500.0); // 100kg * 5 reps
      },
    );
  });
}
