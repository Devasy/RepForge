import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/services/workout_csv_parser.dart';

const hevyHeader =
    '"title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"';
const strongOldHeader =
    'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE';
const strongNewHeader =
    'Workout #;Date;Workout Name;Duration (sec);Exercise Name;Set Order;Weight (kg);Reps;RPE;Distance (meters);Seconds;Notes;Workout Notes';

String hevy(List<String> rows) => [hevyHeader, ...rows].join('\n');

void main() {
  group('Hevy', () {
    test('reads the workout, its length and each set', () {
      final file = WorkoutCsvParser.parse(
        hevy([
          '"Push, heavy","30 Jun 2025, 19:56","30 Jun 2025, 20:58","Felt good","Bench Press (Barbell)",,"Paused",0,"normal",80,5,,,8',
          '"Push, heavy","30 Jun 2025, 19:56","30 Jun 2025, 20:58","Felt good","Bench Press (Barbell)",,"Paused",1,"normal",82.5,4,,,',
        ]),
      );
      expect(file.source, WorkoutCsvSource.hevy);
      final workout = file.workouts.single;
      expect(workout.title, 'Push, heavy');
      expect(workout.start, DateTime(2025, 6, 30, 19, 56));
      expect(workout.minutes, 62);
      expect(workout.notes, 'Felt good');
      final exercise = workout.exercises.single;
      expect(exercise.name, 'Bench Press (Barbell)');
      expect(exercise.notes, 'Paused');
      expect(exercise.sets.map((s) => (s.weight, s.reps)), [
        (80.0, 5),
        (82.5, 4),
      ]);
      expect(file.unit, WorkoutCsvUnit.kg);
      expect(file.effortSets, 1);
    });

    test('keeps supersets as two exercises in first-seen order', () {
      final file = WorkoutCsvParser.parse(
        hevy([
          for (final name in ['Row', 'Curl', 'Row', 'Curl'])
            '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","$name",1,"",0,"normal",10,8,,,',
        ]),
      );
      final exercises = file.workouts.single.exercises;
      expect(exercises.map((e) => e.name), ['Row', 'Curl']);
      expect(exercises.map((e) => e.sets.length), [2, 2]);
    });

    test('leaves warm-ups out and counts them', () {
      final file = WorkoutCsvParser.parse(
        hevy([
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Squat",,"",0,"warmup",40,8,,,',
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Squat",,"",1,"normal",100,5,,,',
        ]),
      );
      expect(file.workouts.single.exercises.single.sets.single.weight, 100);
      expect(file.warmupSets, 1);
    });

    test('attaches a drop set to the set before it', () {
      final file = WorkoutCsvParser.parse(
        hevy([
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Curl",,"",0,"normal",20,8,,,',
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Curl",,"",1,"dropset",15,6,,,',
        ]),
      );
      final set = file.workouts.single.exercises.single.sets.single;
      expect(set.drops.map((d) => (d.weight, d.reps)), [(15.0, 6)]);
    });

    test('reads a pounds export as pounds', () {
      final file = WorkoutCsvParser.parse(
        [
          hevyHeader.replaceAll('weight_kg', 'weight_lbs'),
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Curl",,"",0,"normal",45,8,,,',
        ].join('\n'),
      );
      expect(file.unit, WorkoutCsvUnit.lbs);
    });

    test('keeps timed holds, and leaves cardio out with a count', () {
      final file = WorkoutCsvParser.parse(
        hevy([
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Plank",,"",0,"normal",,,,60,',
          '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Treadmill",,"",0,"normal",,,2.5,900,',
        ]),
      );
      final exercise = file.workouts.single.exercises.single;
      expect(exercise.name, 'Plank');
      expect(exercise.sets.single.seconds, 60);
      expect(file.cardioSets, 1);
    });
  });

  group('Strong', () {
    test('reads the comma layout and reports that the unit is unknown', () {
      final file = WorkoutCsvParser.parse(
        [
          strongOldHeader,
          '2024-03-05 07:30:00,"Leg Day",1h 5m,"Squat (Barbell)",1,100,5,0,0,"","Tired",8',
          '2024-03-05 07:30:00,"Leg Day",1h 5m,"Squat (Barbell)",Rest Timer,0,0,0,120,"","",',
          '2024-03-05 07:30:00,"Leg Day",1h 5m,"Squat (Barbell)",W,60,5,0,0,"","",',
          '2024-03-05 07:30:00,"Leg Day",1h 5m,"Squat (Barbell)",D,80,6,0,0,"","",',
        ].join('\r\n'),
      );
      expect(file.source, WorkoutCsvSource.strong);
      expect(file.unit, isNull);
      final workout = file.workouts.single;
      expect(workout.start, DateTime(2024, 3, 5, 7, 30));
      expect(workout.minutes, 65);
      expect(workout.notes, 'Tired');
      final set = workout.exercises.single.sets.single;
      expect(set.weight, 100);
      expect(set.drops.single.weight, 80);
      expect(file.warmupSets, 1);
      expect(file.unreadableRows, 0);
    });

    test('reads the semicolon layout with decimal commas and a byte mark', () {
      final file = WorkoutCsvParser.parse(
        [
          '\uFEFF$strongNewHeader',
          '7;2025-01-02 18:00:00;"Push";3000;"Bench Press (Barbell)";1;82,5;5;;;0;"";""',
        ].join('\n'),
      );
      expect(file.unit, WorkoutCsvUnit.kg);
      expect(file.workouts.single.minutes, 50);
      expect(file.workouts.single.exercises.single.sets.single.weight, 82.5);
    });

    test('uses the unit column when there is one', () {
      final file = WorkoutCsvParser.parse(
        'Date;Workout Name;Exercise Name;Set Order;Weight;Weight Unit;Reps\n'
        '2021-05-01 10:00:00;"Full";"Deadlift (Barbell)";1;225;lbs;5',
      );
      expect(file.unit, WorkoutCsvUnit.lbs);
    });
  });

  test('counts effort ratings on the sets it leaves out', () {
    final file = WorkoutCsvParser.parse(
      hevy([
        '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Squat",,"",0,"warmup",40,8,,,5',
        '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Run",,"",0,"normal",,,2.5,900,6',
        '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Squat",,"",1,"normal",100,5,,,8',
      ]),
    );
    expect(file.effortSets, 3);
  });

  test('skips a broken row and still reads the rest', () {
    final file = WorkoutCsvParser.parse(
      hevy([
        '"A","not a date","","","Squat",,"",0,"normal",100,5,,,',
        '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Squat",,"",0,"normal",-5,5,,,',
        '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","","Squat",,"",1,"normal",100,5,,,',
      ]),
    );
    expect(file.unreadableRows, 2);
    expect(file.workouts.single.exercises.single.sets, hasLength(1));
  });

  test('reads notes that contain quotes and line breaks', () {
    final file = WorkoutCsvParser.parse(
      hevy([
        '"A","1 Jul 2025, 08:00","1 Jul 2025, 08:30","Line ""one""\nline two","Squat",,"",0,"normal",100,5,,,',
      ]),
    );
    expect(file.workouts.single.notes, 'Line "one"\nline two');
  });

  test('rejects a file that is not a Hevy or Strong export', () {
    for (final text in ['', 'a,b,c\n1,2,3', '{"sessions":[]}']) {
      expect(() => WorkoutCsvParser.parse(text), throwsFormatException);
    }
  });
}
