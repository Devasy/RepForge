import '../../models/models.dart';

enum CoachSetLoad { external, unassisted, assisted, weighted, unknown }

/// Classifies the recorded load for Coach metrics without estimating bodyweight.
CoachSetLoad classifyCoachSetLoad(String exerciseId, WorkoutSet set) {
  final mode = set.loadMode;
  if (mode == WorkoutLoadMode.unknown) return CoachSetLoad.unknown;

  final enteredLoad = mode == WorkoutLoadMode.assisted
      ? (set.assistWeight ?? set.weight)
      : set.weight;
  if (!enteredLoad.isFinite || enteredLoad < 0) return CoachSetLoad.unknown;

  if (mode == WorkoutLoadMode.external && !isBodyweightExercise(exerciseId)) {
    return CoachSetLoad.external;
  }

  final extraWeight = set.extraWeight ?? 0;
  if (!extraWeight.isFinite || extraWeight < 0) return CoachSetLoad.unknown;
  if (set.loadEncodingVersion == 0) {
    // Explicit assistance is meaningful even without a bodyweight snapshot.
    if (mode == WorkoutLoadMode.assisted && set.assistWeight != null &&
        enteredLoad > 0) {
      return CoachSetLoad.assisted;
    }
    // Legacy raw positive weights do not establish a comparable convention.
    return set.weight == 0 && enteredLoad == 0 && extraWeight == 0
        ? CoachSetLoad.unassisted
        : CoachSetLoad.unknown;
  }

  if (set.loadEncodingVersion != 1) return CoachSetLoad.unknown;
  return switch (mode) {
    WorkoutLoadMode.assisted when enteredLoad > 0 => CoachSetLoad.assisted,
    WorkoutLoadMode.assisted when extraWeight > 0 => CoachSetLoad.weighted,
    WorkoutLoadMode.weighted when enteredLoad > 0 => CoachSetLoad.weighted,
    _ when enteredLoad == 0 && extraWeight == 0 => CoachSetLoad.unassisted,
    _ => CoachSetLoad.unknown,
  };
}
