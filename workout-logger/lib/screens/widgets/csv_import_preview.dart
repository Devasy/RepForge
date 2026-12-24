import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/health_workout_import.dart';
import '../../services/workout_csv_import.dart';
import '../../services/workout_csv_parser.dart';
import '../../services/workout_provider.dart';
import '../../theme/app_theme.dart';
import 'rf_group.dart';
import 'rf_shell.dart';
import 'rf_widgets.dart';

String countOf(int count, String noun) =>
    '${NumberFormat.decimalPattern().format(count)} $noun${count == 1 ? '' : 's'}';

/// What a Hevy or Strong file holds and what importing it would change.
class CsvImportPreview extends StatelessWidget {
  const CsvImportPreview({
    super.key,
    required this.file,
    required this.plan,
    required this.unit,
    required this.onUnit,
  });

  final WorkoutCsvFile file;

  /// Null until the weight unit is known.
  final CsvImportPlan? plan;
  final WorkoutCsvUnit? unit;
  final ValueChanged<WorkoutCsvUnit>? onUnit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (file.unit == null) ...[
        _UnitChoice(unit: unit, onUnit: onUnit),
        const SizedBox(height: AppSpacing.lg),
      ],
      if (plan case final plan?) ...[
        _Summary(plan: plan),
        const SizedBox(height: AppSpacing.lg),
        _LeftOut(file: file),
        if (plan.newExercises.isNotEmpty) _NewExercises(plan.newExercises),
        if (plan.matches.isNotEmpty) _MatchedExercises(plan.matches),
      ],
    ],
  );
}

class _UnitChoice extends StatelessWidget {
  const _UnitChoice({required this.unit, required this.onUnit});
  final WorkoutCsvUnit? unit;
  final ValueChanged<WorkoutCsvUnit>? onUnit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Which unit did you use in Strong? This file does not say.',
        style: TextStyle(color: AppColors.textPrimary, fontSize: 15),
      ),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final (value, label) in const [
            (WorkoutCsvUnit.kg, 'Kilograms (kg)'),
            (WorkoutCsvUnit.lbs, 'Pounds (lbs)'),
          ])
            RFOptionChip(
              label: label,
              selected: unit == value,
              inMutuallyExclusiveGroup: true,
              onTap: onUnit == null ? null : () => onUnit!(value),
            ),
        ],
      ),
    ],
  );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.plan});
  final CsvImportPlan plan;

  @override
  Widget build(BuildContext context) {
    final sessions = plan.newSessions;
    final month = DateFormat('MMM yyyy');
    final saved = plan.alreadySaved;
    return RFGroup(
      children: [
        RFListRow(
          icon: Icons.fitness_center_rounded,
          title: sessions.isEmpty
              ? 'No new workouts in this file'
              : '${countOf(sessions.length, 'new workout')} from ${plan.file.source.label}',
          subtitle: sessions.isEmpty
              ? null
              : '${countOf(plan.setCount, 'set')} · ${month.format(sessions.first.date)} to ${month.format(sessions.last.date)}',
        ),
        if (saved > 0)
          RFListRow(
            icon: Icons.done_all_rounded,
            title: '${countOf(saved, 'workout')} already in your history',
            subtitle: 'These are not added again.',
          ),
      ],
    );
  }
}

class _LeftOut extends StatelessWidget {
  const _LeftOut({required this.file});
  final WorkoutCsvFile file;

  @override
  Widget build(BuildContext context) {
    final items = [
      if (file.warmupSets > 0)
        '${countOf(file.warmupSets, 'warm-up set')}, so they do not count as working volume',
      if (file.cardioSets > 0)
        '${countOf(file.cardioSets, 'cardio set')} with distance, such as running or cycling',
      if (file.effortSets > 0)
        'Effort ratings on ${countOf(file.effortSets, 'set')}; RepForge rates the whole workout',
      if (file.unreadableRows > 0)
        '${countOf(file.unreadableRows, 'row')} with no usable reps, time or date',
    ];
    if (items.isEmpty) return const SizedBox.shrink();
    return _Section(
      title: 'Left out',
      children: [for (final item in items) RFListRow(title: item)],
    );
  }
}

class _NewExercises extends StatelessWidget {
  const _NewExercises(this.exercises);
  final List<Exercise> exercises;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<WorkoutProvider>();
    return _Section(
      title: 'Added to your exercises',
      children: [
        for (final exercise in exercises)
          RFListRow(
            title: exercise.name,
            subtitle: exercise.muscleActivations.isEmpty
                ? 'No muscle set. You can choose one later.'
                : provider.getMuscleGroupName(exercise.primaryMuscle),
          ),
      ],
    );
  }
}

class _MatchedExercises extends StatelessWidget {
  const _MatchedExercises(this.matches);
  final Map<String, Exercise> matches;

  @override
  Widget build(BuildContext context) => _Section(
    title: 'Matched to RepForge exercises',
    children: [
      for (final MapEntry(key: name, value: exercise) in matches.entries)
        RFListRow(title: exercise.name, subtitle: 'From “$name”'),
    ],
  );
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.lg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RFSectionHeader(title),
        RFGroup(children: children),
      ],
    ),
  );
}

/// Shown once the import has finished.
class CsvImportResult extends StatelessWidget {
  const CsvImportResult({super.key, required this.report});
  final WorkoutImportReport report;

  @override
  Widget build(BuildContext context) => RFGroup(
    children: [
      RFListRow(
        icon: Icons.check_rounded,
        iconColor: AppColors.success,
        title: '${countOf(report.added, 'workout')} imported',
        subtitle: report.refreshPending
            ? 'They are saved in your history.'
            : 'Your history, charts and records now include them.',
      ),
      if (report.refreshPending)
        const RFListRow(
          icon: Icons.refresh_rounded,
          iconColor: AppColors.warning,
          title: 'Some charts or records did not refresh',
          subtitle: 'Your workouts are saved. Restart the app to update them.',
        ),
      for (final issue in report.issues)
        RFListRow(
          icon: Icons.error_outline_rounded,
          iconColor: AppColors.warning,
          title: issue,
          subtitle: 'Import the same file again to retry.',
        ),
    ],
  );
}
