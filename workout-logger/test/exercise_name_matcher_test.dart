import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/data/exercise_database.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/exercise_name_matcher.dart';

void main() {
  final matcher = ExerciseNameMatcher(ExerciseDatabase.getAll());

  final expected = {
    'Bench Press (Barbell)': 'bench_press',
    'Bench Press (Dumbbell)': 'dumbbell_bench_press',
    'Incline Bench Press (Dumbbell)': 'incline_dumbbell_press',
    'Bench Press - Close Grip (Barbell)': 'close_grip_bench',
    'Squat (Barbell)': 'squat',
    'Deadlift (Barbell)': 'deadlift',
    'Overhead Press (Barbell)': 'overhead_press',
    'Pull Up': 'pull_ups',
    'Pull Up (Weighted)': 'pull_ups',
    'Pull Up (Assisted)': 'pull_ups',
    'Push Up': 'push_ups',
    'Triceps Pushdown': 'tricep_pushdown',
    'Triceps Extension (Cable)': null,
    'Bicep Curl (Dumbbell)': 'bicep_curl',
    'Lat Pulldown (Cable)': 'lat_pulldown',
    'Skullcrusher (Barbell)': 'skull_crushers',
    'Bench Press (Smith Machine)': null,
    'Squat (Smith Machine)': null,
    'Front Squat (Barbell)': null,
    'Bicep Curl (Barbell)': null,
    'Zercher Carry': null,
  };
  for (final entry in expected.entries) {
    test('${entry.key} matches ${entry.value ?? 'nothing'}', () {
      expect(matcher.match(entry.key)?.id, entry.value);
    });
  }

  test('prefers an exercise the lifter already named the same way', () {
    const mine = Exercise(
      id: 'custom_1',
      name: 'Squat (Smith Machine)',
      category: 'compound',
      isCustom: true,
    );
    final own = ExerciseNameMatcher([...ExerciseDatabase.getAll(), mine]);
    expect(own.match('squat (smith machine)')?.id, 'custom_1');
  });

  test('every built-in alias points at a real exercise', () {
    final ids = ExerciseDatabase.getAll().map((e) => e.id).toSet();
    expect(ids.containsAll(ExerciseNameMatcher.aliasTargets), isTrue);
  });

  test('guesses the main muscle only when the name makes it clear', () {
    expect(guessPrimaryMuscle('Seated Leg Curl (Machine)'), 'hamstrings');
    expect(guessPrimaryMuscle('Bicep Curl (Barbell)'), 'biceps');
    expect(guessPrimaryMuscle('Triceps Kickback'), 'triceps');
    expect(guessPrimaryMuscle('Reverse Wrist Curl'), 'forearms');
    expect(guessPrimaryMuscle('Hack Squat'), 'quads');
    expect(guessPrimaryMuscle('Zercher Carry'), isNull);
  });
}
