// program_detail_screen.dart — Full training program view

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/workout_provider.dart';
import '../../theme/app_theme.dart';
import 'program_designer_screen.dart';
import 'program_workout_navigation.dart';
import '../widgets/program_week_tile.dart';
import '../widgets/rf_shell.dart';
import '../widgets/rf_dialogs.dart';

class ProgramDetailScreen extends StatefulWidget {
  const ProgramDetailScreen({super.key, required this.program});
  final TrainingProgram program;

  @override
  State<ProgramDetailScreen> createState() => _ProgramDetailScreenState();
}

class _ProgramDetailScreenState extends State<ProgramDetailScreen> {
  late TrainingProgram _program;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _program = widget.program;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.read<WorkoutProvider>();
    context.select<WorkoutProvider, int>((p) => p.sessions.length);

    return ListenableBuilder(
      listenable: provider.programManager,
      builder: (context, _) => AbsorbPointer(
        absorbing: _deleting,
        child: Scaffold(
          backgroundColor: AppColors.background,
          appBar: RFAppBar(
            title: _program.name,
            actions: [
              PopupMenuButton<String>(
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: AppColors.textSoft,
                ),
                tooltip: 'Program options',
                onSelected: _handleMenuAction,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit program')),
                  PopupMenuItem(value: 'export', child: Text('Export JSON')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      'Delete',
                      style: TextStyle(color: AppColors.error),
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _buildHeader()),
              if (provider.programManager.followedProgram?.id != _program.id)
                SliverToBoxAdapter(
                  child: _FollowButton(onFollow: _followProgram),
                ),
              if (_program.phases.isNotEmpty)
                SliverToBoxAdapter(child: _buildPhaseTimeline()),
              const SliverToBoxAdapter(child: _WeeksHeading()),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) => ProgramWeekTile(
                    key: ValueKey('week_$index'),
                    week: _program.weeks[index],
                    weekIndex: index,
                    program: _program,
                    provider: provider,
                    onStartDay: _startProgramDayWorkout,
                  ),
                  childCount: _program.weeks.length,
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xxl)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startProgramDayWorkout(ProgramDay day, ProgramWeek week) async {
    await startProgramWorkout(
      context,
      programId: _program.id,
      day: day,
      week: week,
    );
  }

  Future<void> _editProgram() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ProgramDesignerScreen(existing: _program),
      ),
    );
    if (!mounted) return;
    final saved = context.read<WorkoutProvider>().programManager.getProgramById(
      _program.id,
    );
    if (saved != null) setState(() => _program = saved);
  }

  Future<void> _followProgram() async {
    try {
      await context.read<WorkoutProvider>().programManager.followProgram(
        _program.id,
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        context.showRFSnackBar(
          'Could not follow program. Please try again.',
          type: RFSnackBarType.error,
        );
      }
    }
  }

  // ── Header ───────────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    final deloadCount = _program.weeks.where((w) => w.isDeload).length;

    return Container(
      margin: const EdgeInsets.all(AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_program.description != null) ...[
            Text(
              _program.description!,
              style: const TextStyle(color: AppColors.textSoft, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              _statChip(
                icon: Icons.calendar_today_rounded,
                label: '${_program.totalWeeks} weeks',
                color: AppColors.primary,
              ),
              _statChip(
                icon: Icons.bolt_rounded,
                label: '${_program.phases.length} phases',
                color: AppColors.secondary,
              ),
              if (deloadCount > 0)
                _statChip(
                  icon: Icons.battery_charging_full_rounded,
                  label: '$deloadCount deload${deloadCount > 1 ? 's' : ''}',
                  color: AppColors.warning,
                ),
            ],
          ),
          if (_program.author != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'by ${_program.author}',
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
            ),
          ],
          if (_program.isImported) ...[
            const SizedBox(height: AppSpacing.xs),
            const Row(
              children: [
                Icon(
                  Icons.download_done_rounded,
                  size: 12,
                  color: AppColors.textMuted,
                ),
                SizedBox(width: 4),
                Text(
                  'Imported',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _statChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.full),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ── Phase Timeline ───────────────────────────────────────────────────────────

  Widget _buildPhaseTimeline() {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.md,
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const RFLabel('Phases'),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 8,
            child: Row(
              children: _program.phases.asMap().entries.map((entry) {
                final phase = entry.value;
                final fraction =
                    (phase.endWeek - phase.startWeek + 1) / _program.totalWeeks;
                final color =
                    kProgramPhaseColors[entry.key % kProgramPhaseColors.length];
                return Expanded(
                  flex: ((fraction * 100).round()).clamp(1, 100),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: 4,
            children: _program.phases.asMap().entries.map((entry) {
              final phase = entry.value;
              final color =
                  kProgramPhaseColors[entry.key % kProgramPhaseColors.length];
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${phase.name} (W${phase.startWeek}–${phase.endWeek})',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSoft,
                    ),
                  ),
                ],
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // ── Actions ──────────────────────────────────────────────────────────────────

  void _handleMenuAction(String action) {
    switch (action) {
      case 'edit':
        _editProgram();
        break;
      case 'export':
        _exportProgram();
        break;
      case 'delete':
        _confirmDelete();
        break;
    }
  }

  void _exportProgram() {
    final provider = context.read<WorkoutProvider>();
    final json = provider.programManager.exportToJson(_program);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Export program'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              json,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                color: AppColors.textSoft,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: json));
              Navigator.pop(context);
              context.showRFSnackBar('JSON copied to clipboard');
            },
            child: const Text('Copy'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showRFConfirmDialog(
      context,
      title: 'Delete program?',
      content: 'Delete "${_program.name}"? This cannot be undone.',
      confirmText: 'Delete',
      isDanger: true,
    );
    if (confirmed != true || !mounted) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    setState(() => _deleting = true);
    try {
      await context.read<WorkoutProvider>().programManager.deleteProgram(
        _program.id,
      );
      // Close this page only, never whatever was opened on top of it.
      if (route != null && route.isActive) {
        route.isCurrent ? navigator.pop() : navigator.removeRoute(route);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _deleting = false);
      context.showRFSnackBar(
        'Could not delete program. Please try again.',
        type: RFSnackBarType.error,
      );
    }
  }
}

class _FollowButton extends StatelessWidget {
  const _FollowButton({required this.onFollow});
  final VoidCallback onFollow;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.md,
      0,
      AppSpacing.md,
      AppSpacing.md,
    ),
    child: FilledButton.icon(
      onPressed: onFollow,
      icon: const Icon(Icons.play_arrow_rounded),
      label: const Text('Follow program'),
    ),
  );
}

class _WeeksHeading extends StatelessWidget {
  const _WeeksHeading();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.fromLTRB(
      AppSpacing.md,
      AppSpacing.md,
      AppSpacing.md,
      AppSpacing.sm,
    ),
    child: RFLabel('Weeks'),
  );
}
