import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/ai/coach_set_load.dart';

void main() {
  test('positive logged resistance on a barbell lift is external', () {
    final set = WorkoutSet(weight: 60, reps: 5);

    expect(
      classifyCoachSetLoad('barbell_bench_press', set),
      CoachSetLoad.external,
    );
  });

  test('zero legacy load on a known bodyweight movement is unassisted', () {
    final set = WorkoutSet(weight: 0, reps: 5);

    expect(classifyCoachSetLoad('push_ups', set), CoachSetLoad.unassisted);
  });

  test('positive legacy bodyweight load remains ambiguous', () {
    final legacyPullup = WorkoutSet(weight: 15, reps: 5);
    final legacyPushup = WorkoutSet(weight: 15, reps: 5);
    final legacyAssisted = WorkoutSet(weight: 15, reps: 5, assistWeight: 15);
    final legacyWeighted = WorkoutSet(
      weight: 15,
      reps: 5,
      loadMode: WorkoutLoadMode.weighted,
    );

    expect(
      classifyCoachSetLoad('pull_ups', legacyPullup),
      CoachSetLoad.unknown,
    );
    expect(
      classifyCoachSetLoad('push_ups', legacyPushup),
      CoachSetLoad.unknown,
    );
    expect(classifyCoachSetLoad('dips', legacyAssisted), CoachSetLoad.assisted);
    expect(classifyCoachSetLoad('dips', legacyWeighted), CoachSetLoad.unknown);
  });

  test('normalized positive assistance stays separate from added load', () {
    final set = WorkoutSet(
      weight: 5,
      reps: 5,
      assistWeight: 15,
      extraWeight: 4,
      loadMode: WorkoutLoadMode.assisted,
      bodyWeightAtLog: 70,
    );

    expect(classifyCoachSetLoad('pull_ups', set), CoachSetLoad.assisted);
  });

  test('zero normalized assistance without extra load is unassisted', () {
    final set = WorkoutSet(
      weight: 0,
      reps: 5,
      assistWeight: 0,
      loadMode: WorkoutLoadMode.assisted,
      bodyWeightAtLog: 70,
    );

    expect(classifyCoachSetLoad('pull_ups', set), CoachSetLoad.unassisted);
  });

  test('normalized added load is weighted even on a custom exercise', () {
    final set = WorkoutSet(
      weight: 15,
      reps: 5,
      loadMode: WorkoutLoadMode.weighted,
      bodyWeightAtLog: 70,
    );

    expect(classifyCoachSetLoad('custom-pullup', set), CoachSetLoad.weighted);
    expect(
      classifyCoachSetLoad('custom-pullup', set.copyWith(weight: 0.0)),
      CoachSetLoad.unassisted,
    );
  });

  test('normalized zero assistance with extra load is weighted', () {
    final set = WorkoutSet(
      weight: 0,
      reps: 5,
      assistWeight: 0,
      extraWeight: 7,
      loadMode: WorkoutLoadMode.assisted,
      bodyWeightAtLog: 70,
    );

    expect(classifyCoachSetLoad('pull_ups', set), CoachSetLoad.weighted);
  });

  test(
    'unknown imported load takes precedence over a zero bodyweight value',
    () {
      final set = WorkoutSet(
        weight: 0,
        reps: 5,
        loadMode: WorkoutLoadMode.unknown,
      );

      expect(classifyCoachSetLoad('pull_ups', set), CoachSetLoad.unknown);
      expect(
        classifyCoachSetLoad('barbell_bench_press', set),
        CoachSetLoad.unknown,
      );
    },
  );

  test('invalid resistance cannot count toward strength', () {
    final set = WorkoutSet(weight: double.nan, reps: 5);

    expect(
      classifyCoachSetLoad('barbell_bench_press', set),
      CoachSetLoad.unknown,
    );
    expect(
      classifyCoachSetLoad('barbell_bench_press', set.copyWith(weight: -2.0)),
      CoachSetLoad.unknown,
    );
  });
}
