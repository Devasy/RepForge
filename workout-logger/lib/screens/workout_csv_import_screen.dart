import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/health_workout_import.dart';
import '../services/managers/pr_manager.dart';
import '../services/workout_csv_import.dart';
import '../services/workout_csv_parser.dart';
import '../services/workout_provider.dart';
import '../theme/app_theme.dart';
import 'widgets/csv_import_preview.dart';
import 'widgets/rf_group.dart';
import 'widgets/rf_shell.dart';

/// Brings a Hevy or Strong export into the history, after a preview.
class WorkoutCsvImportScreen extends StatefulWidget {
  const WorkoutCsvImportScreen({super.key});

  @override
  State<WorkoutCsvImportScreen> createState() => _WorkoutCsvImportScreenState();
}

class _WorkoutCsvImportScreenState extends State<WorkoutCsvImportScreen> {
  bool _busy = false;
  String? _error;
  WorkoutCsvFile? _file;
  WorkoutCsvUnit? _unit;
  CsvImportPlan? _plan;
  WorkoutImportReport? _report;

  Future<void> _chooseFile() async {
    final provider = context.read<WorkoutProvider>();
    setState(() => _busy = true);
    try {
      // Android often labels .csv files as plain text, so any type is allowed.
      final picked = await FilePicker.pickFile(type: FileType.any);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      final file = WorkoutCsvParser.parse(
        utf8.decode(bytes, allowMalformed: true),
      );
      if (!mounted) return;
      setState(() {
        _error = null;
        _report = null;
        _file = file;
        _unit = file.unit;
        _plan = _unit == null ? null : provider.planCsvImport(file, _unit!);
      });
    } on FormatException {
      _fail('This is not a Hevy or Strong export. Choose the .csv file.');
    } catch (error, stack) {
      debugPrint('Workout file could not be read: $error\n$stack');
      _fail('Could not read this file. Nothing was imported.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _file = null;
      _plan = null;
      _report = null;
    });
  }

  void _chooseUnit(WorkoutCsvUnit unit) => setState(() {
    _unit = unit;
    _plan = context.read<WorkoutProvider>().planCsvImport(_file!, unit);
  });

  Future<void> _import() async {
    final provider = context.read<WorkoutProvider>();
    final records = context.read<PRManager?>();
    final plan = _plan!;
    setState(() => _busy = true);
    try {
      final report = await provider.importCsvPlan(plan);
      final ids = plan.newSessions.map((s) => s.id).toSet();
      try {
        await records?.backfillFromSessions(
          provider.sessions.where((s) => ids.contains(s.id)).toList(),
        );
      } catch (error, stack) {
        debugPrint('Records did not refresh after import: $error\n$stack');
        report.refreshPending = true;
      }
      if (!mounted) return;
      setState(() {
        _report = report;
        _file = null;
        _plan = null;
      });
    } catch (error, stack) {
      debugPrint('Workout import stopped: $error\n$stack');
      _fail(
        'The import stopped early. Choose the file again to add the rest; saved workouts are not repeated.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: const RFAppBar(title: 'Import from Hevy or Strong'),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          if (_error case final error?) ...[
            RFGroupSurface(
              child: RFListRow(
                icon: Icons.error_outline_rounded,
                iconColor: AppColors.error,
                title: error,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_report case final report?)
            CsvImportResult(report: report)
          else if (_file case final file?)
            CsvImportPreview(
              file: file,
              plan: _plan,
              unit: _unit,
              onUnit: _busy ? null : _chooseUnit,
            )
          else
            const _ImportIntro(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(AppSpacing.md),
        child: _buildActions(),
      ),
    ),
  );

  Widget _buildActions() {
    final count = _plan?.newSessions.length ?? 0;
    if (_report != null) {
      return FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Done'),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (count > 0) ...[
          FilledButton(
            onPressed: _busy ? null : _import,
            child: Text(
              _busy ? 'Importing…' : 'Import ${countOf(count, 'workout')}',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        if (_file == null)
          FilledButton(
            onPressed: _busy ? null : _chooseFile,
            child: const Text('Choose file'),
          )
        else
          TextButton(
            onPressed: _busy ? null : _chooseFile,
            child: const Text('Choose another file'),
          ),
      ],
    );
  }
}

class _ImportIntro extends StatelessWidget {
  const _ImportIntro();

  @override
  Widget build(BuildContext context) => const RFGroup(
    children: [
      RFListRow(
        icon: Icons.ios_share_rounded,
        title: 'Export from your old app',
        subtitle: 'Open settings in Hevy or Strong and export your workouts. You get a .csv file.',
      ),
      RFListRow(
        icon: Icons.fact_check_outlined,
        title: 'Check it here first',
        subtitle: 'You see what was found before anything is saved. The file stays on your phone.',
      ),
    ],
  );
}
