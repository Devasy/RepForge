import '../data/exercise_database.dart';
import '../models/models.dart';

/// Finds the RepForge exercise another app's exercise name refers to.
///
/// Returns null rather than guessing: filing sets under the wrong lift is worse
/// than keeping them under their own name.
class ExerciseNameMatcher {
  ExerciseNameMatcher(Iterable<Exercise> exercises) {
    for (final exercise in exercises) {
      _byId[exercise.id] = exercise;
      _byName.putIfAbsent(_plain(exercise.name), () => exercise);
      (_byWords[_wordKey(exercise.name)] ??= []).add(exercise);
    }
  }

  final Map<String, Exercise> _byId = {};
  final Map<String, Exercise> _byName = {};
  final Map<String, List<Exercise>> _byWords = {};

  static Iterable<String> get aliasTargets => _aliases.keys;

  Exercise? match(String name) {
    final sameName = _byName[_plain(name)];
    if (sameName != null) return sameName;
    final words = _wordKey(name);
    final alias = _byId[_aliasIndex[words]];
    if (alias != null) return alias;
    final sameWords = _byWords[words];
    return sameWords?.length == 1 ? sameWords!.single : null;
  }

  static String _plain(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Word order, punctuation and plurals differ between apps.
  static String _wordKey(String name) {
    final words = _plain(name)
        .replaceAll('skullcrusher', 'skull crusher')
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((word) => word.isNotEmpty)
        .map(_singular)
        .toList();
    return (words..sort()).join(' ');
  }

  static String _singular(String word) =>
      word.length > 2 && word.endsWith('s') && !word.endsWith('ss')
      ? word.substring(0, word.length - 1)
      : word;

  static final Map<String, String> _aliasIndex = {
    for (final MapEntry(key: id, value: names) in _aliases.entries)
      for (final name in names) _wordKey(name): id,
  };

  static const Map<String, List<String>> _aliases = {
    'bench_press': ['Bench Press (Barbell)', 'Flat Bench Press (Barbell)'],
    'incline_bench_press': ['Incline Bench Press (Barbell)'],
    'dumbbell_bench_press': ['Bench Press (Dumbbell)'],
    'incline_dumbbell_press': ['Incline Bench Press (Dumbbell)'],
    'close_grip_bench': ['Bench Press Close Grip (Barbell)'],
    'cable_fly': [
      'Cable Crossover',
      'Cable Fly Crossovers',
      'Chest Fly (Cable)',
    ],
    'pec_deck': [
      'Pec Deck',
      'Pec Deck (Machine)',
      'Butterfly (Pec Deck)',
      'Chest Fly (Machine)',
    ],
    'push_ups': ['Push Up (Bodyweight)', 'Push Up (Weighted)'],
    'dips': [
      'Dip',
      'Chest Dip',
      'Chest Dip (Weighted)',
      'Chest Dip (Assisted)',
      'Triceps Dip',
      'Triceps Dip (Weighted)',
      'Triceps Dip (Assisted)',
    ],
    'pull_ups': [
      'Pull Up (Bodyweight)',
      'Pull Up (Weighted)',
      'Pull Up (Assisted)',
    ],
    'chin_ups': [
      'Chin Up (Bodyweight)',
      'Chin Up (Weighted)',
      'Chin Up (Assisted)',
    ],
    'lat_pulldown': ['Lat Pulldown (Cable)', 'Lat Pulldown (Machine)'],
    'barbell_row': ['Bent Over Row (Barbell)'],
    'dumbbell_row': [
      'Bent Over One Arm Row (Dumbbell)',
      'Single Arm Row (Dumbbell)',
    ],
    'seated_cable_row': [
      'Seated Row (Cable)',
      'Seated Cable Row V Grip (Cable)',
    ],
    'deadlift': ['Deadlift (Barbell)'],
    'romanian_deadlift': ['Romanian Deadlift (Barbell)'],
    'face_pull': ['Face Pull (Cable)'],
    'overhead_press': [
      'Overhead Press (Barbell)',
      'Standing Military Press (Barbell)',
      'Strict Military Press (Barbell)',
    ],
    'dumbbell_shoulder_press': [
      'Shoulder Press (Dumbbell)',
      'Overhead Press (Dumbbell)',
      'Seated Overhead Press (Dumbbell)',
    ],
    'lateral_raise': ['Lateral Raise (Dumbbell)'],
    'front_raise': ['Front Raise (Dumbbell)'],
    'rear_delt_fly': [
      'Reverse Fly (Dumbbell)',
      'Rear Delt Reverse Fly (Dumbbell)',
    ],
    'shrugs': ['Shrug (Barbell)'],
    'squat': ['Squat (Barbell)', 'Back Squat (Barbell)'],
    'leg_press': ['Leg Press (Machine)'],
    'leg_extension': ['Leg Extension (Machine)'],
    'leg_curl': ['Leg Curl (Machine)', 'Lying Leg Curl (Machine)'],
    'lunges': ['Lunge (Dumbbell)'],
    'hip_thrust': ['Hip Thrust (Barbell)'],
    'calf_raise': ['Standing Calf Raise', 'Standing Calf Raise (Machine)'],
    'bicep_curl': ['Bicep Curl (Dumbbell)'],
    'hammer_curl': ['Hammer Curl (Dumbbell)'],
    'preacher_curl': ['Preacher Curl (Barbell)'],
    'concentration_curl': ['Concentration Curl (Dumbbell)'],
    'tricep_pushdown': [
      'Triceps Pushdown (Cable)',
      'Triceps Pushdown (Cable Straight Bar)',
    ],
    'skull_crushers': ['Skullcrusher (Barbell)'],
    'overhead_tricep_extension': ['Overhead Triceps Extension (Cable)'],
  };
}

/// The main muscle an unknown exercise's name plainly points to, or null.
String? guessPrimaryMuscle(String name) {
  final text = name.toLowerCase();
  for (final (pattern, muscle) in _muscleRules) {
    if (pattern.hasMatch(text)) return muscle;
  }
  return null;
}

// Order matters: "leg curl" must be tried before "curl".
final _muscleRules = [
  (r'wrist|forearm', MuscleGroups.forearms),
  (r'tricep|skull ?crusher|push ?down|bench dip', MuscleGroups.triceps),
  (
    r'leg curl|hamstring|nordic|romanian|stiff.leg|good morning',
    MuscleGroups.hamstrings,
  ),
  (r'calf|calves', MuscleGroups.calves),
  (r'abduct', MuscleGroups.abductors),
  (r'adduct', MuscleGroups.adductors),
  (r'hip thrust|glute|kickback', MuscleGroups.glutes),
  (r'squat|leg press|leg extension|lunge|step.up', MuscleGroups.quads),
  (r'bicep|curl', MuscleGroups.biceps),
  (r'shrug', MuscleGroups.traps),
  (r'rear delt|reverse (cable )?fl[yi]|face pull', MuscleGroups.rearDelts),
  (r'lateral raise|side raise', MuscleGroups.sideDelts),
  (
    r'front raise|overhead press|shoulder press|military press',
    MuscleGroups.frontDelts,
  ),
  (r'pull ?down|pull.?up|chin.?up|pullover', MuscleGroups.lats),
  (r'\brows?\b', MuscleGroups.back),
  (r'deadlift|back extension', MuscleGroups.lowerBack),
  (
    r'bench press|chest|push.?up|pec deck|\bfl(y|ies|yes)\b',
    MuscleGroups.chest,
  ),
  (r'crunch|sit.?up|leg raise|knee raise|\babs?\b', MuscleGroups.abs),
  (r'plank', MuscleGroups.core),
].map((rule) => (RegExp(rule.$1), rule.$2)).toList();
