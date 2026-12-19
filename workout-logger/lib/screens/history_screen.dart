// history_screen.dart — Workout history with calendar + session list

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';

import '../models/models.dart';
import '../services/workout_provider.dart';
import '../services/managers/history_manager.dart';
import '../services/settings_provider.dart';
import '../theme/app_theme.dart';
import 'edit_workout_session_screen.dart';
import 'widgets/rf_widgets.dart';
import 'widgets/session_details_sheet.dart';
import 'widgets/calendar_grid.dart';
import 'widgets/rf_dialogs.dart';
import 'widgets/rf_shell.dart';

const Color _hcColor = AppColors.health;

String _sessionTitle(WorkoutSession session, WorkoutProvider provider) {
  if (session.routineId != null) {
    return provider.routines
            .cast<Routine?>()
            .firstWhere((r) => r?.id == session.routineId, orElse: () => null)
            ?.name ??
        'Workout';
  }
  final importedTitle =
      (session.importSource?['rawRecord']?['title'] as String?)?.trim();
  if (importedTitle != null && importedTitle.isNotEmpty) return importedTitle;
  return session.importSource != null ? 'Saved workout' : 'Quick Workout';
}

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _showSearch = false;

  // Calendar state
  DateTime _calendarMonth = DateTime(DateTime.now().year, DateTime.now().month);
  int? _selectedDay;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<WorkoutSession> _filtered(
    List<WorkoutSession> sessions,
    WorkoutProvider provider,
  ) {
    if (_query.isEmpty) return sessions;
    final q = _query.toLowerCase();
    return sessions.where((s) {
      final dateStr = DateFormat('EEEE MMM d yyyy')
          .format(s.date)
          .toLowerCase();
      if (dateStr.contains(q)) return true;
      if (_sessionTitle(s, provider).toLowerCase().contains(q)) return true;
      return s.exercises.any((e) {
        final name = provider.getExerciseName(e.exerciseId).toLowerCase();
        return name.contains(q);
      });
    }).toList();
  }

  Map<String, List<WorkoutSession>> _group(List<WorkoutSession> sessions) {
    final map = <String, List<WorkoutSession>>{};
    for (final s in sessions) {
      final key = DateFormat('MMMM yyyy').format(s.date);
      map.putIfAbsent(key, () => []).add(s);
    }
    return map;
  }

  Map<int, CalendarDayData> _buildCalendarData(List<WorkoutSession> sessions) {
    final map = <int, CalendarDayData>{};
    final monthSessions = sessions.where(
      (s) =>
          s.date.year == _calendarMonth.year &&
          s.date.month == _calendarMonth.month,
    );
    final dayVolumes = <int, double>{};
    for (final s in monthSessions) {
      dayVolumes[s.date.day] = (dayVolumes[s.date.day] ?? 0) + s.totalVolume;
    }
    for (final entry in dayVolumes.entries) {
      final vol = entry.value;
      final intensity = vol > 15000
          ? 3
          : vol > 5000
          ? 2
          : 1;
      map[entry.key] = CalendarDayData(intensity: intensity);
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final historyManager = context.watch<HistoryManager>();
    final provider = context.read<WorkoutProvider>();
    final settings = context.watch<SettingsProvider>();
    final all = historyManager.sessions;
    final filtered = _filtered(all, provider);
    final grouped = _group(filtered);
    final months = grouped.keys.toList();

    final totalVolume = all.fold<double>(0, (s, e) => s + e.totalVolume);
    final hasUnsynced =
        settings.healthConnectEnabled &&
        all.any((s) => s.hcSyncedAt == null && s.importSource == null);

    return Stack(
      children: [
        const AmbientGlow(),
        SafeArea(
          bottom: false,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              // Header
              SliverToBoxAdapter(
                child: _buildHeader(
                  context,
                  hasUnsynced: hasUnsynced,
                  historyManager: historyManager,
                ),
              ),

              // Search bar (animated)
              if (_showSearch)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: _SearchBar(
                      controller: _searchController,
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                ),

              // Lifetime summary
              SliverToBoxAdapter(
                child: _buildSummaryCard(
                  all: all,
                  totalVolume: totalVolume,
                  settings: settings,
                ),
              ),

              // Calendar card
              if (_query.isEmpty)
                SliverToBoxAdapter(child: _buildCalendarCard(all)),

              // Session list
              if (filtered.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          size: 48,
                          color: AppColors.textFaint,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _query.isNotEmpty
                              ? 'No results'
                              : 'No Workout History',
                          style: TextStyle(
                            fontFamily: 'Geist',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _query.isNotEmpty
                              ? 'Try a different search term'
                              : 'Complete a workout to see it here',
                          style: TextStyle(
                            fontFamily: 'Geist',
                            fontSize: 13,
                            color: AppColors.textFaint,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, i) {
                      final month = months[i];
                      final sessions = grouped[month]!;
                      return _MonthGroup(
                        month: month,
                        sessions: sessions,
                        provider: provider,
                        historyManager: historyManager,
                        settings: settings,
                      );
                    }, childCount: months.length),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required bool hasUnsynced,
    required HistoryManager historyManager,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'History',
                  style: TextStyle(
                    fontFamily: 'Geist',
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                    letterSpacing: -0.6,
                  ),
                ),
              ],
            ),
          ),
          if (hasUnsynced)
            GestureDetector(
              onTap: () {
                historyManager.syncAllUnsynced();
                context.showRFSnackBar('Syncing all unsynced workouts…');
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: _hcColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.full),
                  border: Border.all(color: _hcColor.withValues(alpha: 0.3)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.favorite_rounded, size: 13, color: _hcColor),
                    SizedBox(width: 5),
                    Text(
                      'Sync',
                      style: TextStyle(
                        color: _hcColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          RFIconButton(
            icon: _showSearch ? Icons.close_rounded : Icons.search_rounded,
            tooltip: _showSearch ? 'Close search' : 'Search workouts',
            color: _showSearch ? AppColors.primarySoft : null,
            onTap: () => setState(() {
              _showSearch = !_showSearch;
              if (!_showSearch) {
                _query = '';
                _searchController.clear();
              }
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard({
    required List<WorkoutSession> all,
    required double totalVolume,
    required SettingsProvider settings,
  }) {
    final displayVol = settings.toDisplay(totalVolume);
    final volStr = displayVol >= 1000000
        ? '${(displayVol / 1000000).toStringAsFixed(1)}M'
        : displayVol >= 1000
        ? '${(displayVol / 1000).toStringAsFixed(0)}k'
        : displayVol.toStringAsFixed(0);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: IntrinsicHeight(
          child: Row(
            children: [
              _SummaryCell(
                label: 'Workouts',
                value: '${all.length}',
                unit: 'total',
              ),
              const _VertDivider(),
              _SummaryCell(
                label: 'Volume',
                value: volStr,
                unit: settings.unitLabel,
              ),
              const _VertDivider(),
              _SummaryCell(
                label: 'This month',
                value:
                    '${all.where((s) => s.date.month == DateTime.now().month && s.date.year == DateTime.now().year).length}',
                unit: 'sessions',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalendarCard(List<WorkoutSession> sessions) {
    final monthLabel = DateFormat('MMMM yyyy').format(_calendarMonth);
    final monthSessions = sessions
        .where(
          (s) =>
              s.date.year == _calendarMonth.year &&
              s.date.month == _calendarMonth.month,
        )
        .length;
    final calData = _buildCalendarData(sessions);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: GlassCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                RFIconButton(
                  icon: Icons.chevron_left_rounded,
                  tooltip: 'Previous month',
                  size: 36,
                  onTap: () => setState(() {
                    _calendarMonth = DateTime(
                      _calendarMonth.year,
                      _calendarMonth.month - 1,
                    );
                    _selectedDay = null;
                  }),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        monthLabel,
                        style: TextStyle(
                          fontFamily: 'Geist',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      Text(
                        '$monthSessions session${monthSessions == 1 ? '' : 's'}',
                        style: TextStyle(
                          fontFamily: 'Geist',
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
                RFIconButton(
                  icon: Icons.chevron_right_rounded,
                  tooltip: 'Next month',
                  size: 36,
                  onTap: () => setState(() {
                    final next = DateTime(
                      _calendarMonth.year,
                      _calendarMonth.month + 1,
                    );
                    if (next.isBefore(DateTime.now()) ||
                        next.month == DateTime.now().month) {
                      _calendarMonth = next;
                      _selectedDay = null;
                    }
                  }),
                ),
              ],
            ),
            const SizedBox(height: 16),
            CalendarMonthGrid(
              year: _calendarMonth.year,
              month: _calendarMonth.month,
              workoutDays: calData,
              selectedDay: _selectedDay,
              onDayTap: (day) => setState(
                () => _selectedDay = _selectedDay == day ? null : day,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Summary cell ───────────────────────────────────────────────────────────────

class _SummaryCell extends StatelessWidget {
  const _SummaryCell({
    required this.label,
    required this.value,
    required this.unit,
  });
  final String label;
  final String value;
  final String unit;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Geist',
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppColors.textSoft,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontFamily: 'GeistMono',
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            unit,
            style: TextStyle(
              fontFamily: 'Geist',
              fontSize: 10,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _VertDivider extends StatelessWidget {
  const _VertDivider();

  @override
  Widget build(BuildContext context) {
    return Container(width: 1, color: AppColors.glassBorder);
  }
}

// ── Search bar ─────────────────────────────────────────────────────────────────

class _SearchBar extends StatelessWidget {
  const _SearchBar({required this.controller, required this.onChanged});
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.glass2,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.glassBorder),
      ),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        autofocus: true,
        style: TextStyle(
          fontFamily: 'Geist',
          color: AppColors.textPrimary,
          fontSize: 14,
        ),
        decoration: InputDecoration(
          hintText: 'Search by date, title or exercise…',
          hintStyle: TextStyle(
            fontFamily: 'Geist',
            color: AppColors.textMuted,
            fontSize: 14,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: AppColors.textMuted,
            size: 18,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }
}

// ── Month group ────────────────────────────────────────────────────────────────

class _MonthGroup extends StatelessWidget {
  const _MonthGroup({
    required this.month,
    required this.sessions,
    required this.provider,
    required this.historyManager,
    required this.settings,
  });
  final String month;
  final List<WorkoutSession> sessions;
  final WorkoutProvider provider;
  final HistoryManager historyManager;
  final SettingsProvider settings;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 10),
          child: Row(
            children: [
              Text(
                month,
                style: TextStyle(
                  fontFamily: 'Geist',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSoft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(height: 1, color: AppColors.glassBorder),
              ),
              const SizedBox(width: 10),
              Text(
                '${sessions.length}',
                style: TextStyle(
                  fontFamily: 'GeistMono',
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
        ...sessions.map(
          (s) => _HistoryCard(
            session: s,
            provider: provider,
            historyManager: historyManager,
            showSync:
                settings.healthConnectEnabled &&
                s.hcSyncedAt == null &&
                s.importSource == null,
          ),
        ),
      ],
    );
  }
}

// ── Per-session card ────────────────────────────────────────────────────────────

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.session,
    required this.provider,
    required this.historyManager,
    required this.showSync,
  });

  final WorkoutSession session;
  final WorkoutProvider provider;
  final HistoryManager historyManager;
  final bool showSync;

  void _openDetails(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, sc) => SessionDetailsSheet(
          session: session,
          provider: provider,
          scrollController: sc,
          onEdit: () {
            Navigator.of(ctx).pop();
            Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => EditWorkoutSessionScreen(session: session),
              ),
            );
          },
          onDelete: () async {
            final confirmed = await _confirmDelete(context);
            if (confirmed && ctx.mounted) Navigator.of(ctx).pop();
          },
        ),
      ),
    );
  }

  Future<bool> _confirmDelete(BuildContext context) async {
    final confirmed = await showRFConfirmDialog(
      context,
      title: 'Delete workout?',
      content:
          'Delete workout from ${DateFormat('MMMM d, yyyy').format(session.date)}? This cannot be undone.',
      confirmText: 'Delete',
      isDanger: true,
    );

    if (confirmed == true && context.mounted) {
      try {
        await provider.deleteWorkoutSession(session.id);
        if (context.mounted) {
          context.showRFSnackBar('Workout deleted');
        }
        return true;
      } catch (e) {
        if (context.mounted) {
          context.showRFSnackBar(
            'Failed to delete workout',
            type: RFSnackBarType.error,
          );
        }
      }
    }
    return false;
  }

  void _handleMenu(BuildContext context, String value) {
    if (value == 'edit') {
      Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => EditWorkoutSessionScreen(session: session),
        ),
      );
    } else if (value == 'sync') {
      historyManager.syncSession(session);
      context.showRFSnackBar('Syncing to Health Connect…');
    } else if (value == 'delete') {
      _confirmDelete(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dayAbbr = DateFormat('EEE').format(session.date);
    final dayNum = session.date.day;
    final exCount = session.exercises.length;
    final setCount = session.exercises.fold(0, (s, e) => s + e.sets.length);
    final settings = context.read<SettingsProvider>();
    final vol = settings.toDisplay(session.totalVolume);
    final volStr = vol >= 1000
        ? '${(vol / 1000).toStringAsFixed(1)}k'
        : vol.toStringAsFixed(0);
    final duration = session.duration;
    final routineName = _sessionTitle(session, provider);

    return GestureDetector(
      onTap: () => _openDetails(context),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: GlassCard(
          padding: EdgeInsets.zero,
          child: Row(
            children: [
              // Date column
              Container(
                width: 56,
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  color: AppColors.glass2,
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(18),
                  ),
                ),
                child: Column(
                  children: [
                    Text(
                      dayAbbr,
                      style: TextStyle(
                        fontFamily: 'Geist',
                        fontSize: 9,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$dayNum',
                      style: TextStyle(
                        fontFamily: 'GeistMono',
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              // Vertical divider
              Container(width: 1, height: 56, color: AppColors.glassBorder),
              const SizedBox(width: 12),
              // Content
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        routineName,
                        style: TextStyle(
                          fontFamily: 'Geist',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$exCount exercises · $setCount sets${duration > 0 ? ' · ${duration}m' : ''}',
                        style: TextStyle(
                          fontFamily: 'Geist',
                          fontSize: 11,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Volume
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      volStr,
                      style: TextStyle(
                        fontFamily: 'GeistMono',
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.secondary,
                      ),
                    ),
                    Text(
                      settings.unitLabel,
                      style: TextStyle(
                        fontFamily: 'Geist',
                        fontSize: 10,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              // Menu
              PopupMenuButton<String>(
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: AppColors.textMuted,
                  size: 18,
                ),
                onSelected: (v) => _handleMenu(context, v),
                itemBuilder: (_) => [
                  _menuItem(
                    value: 'edit',
                    icon: Icons.edit_outlined,
                    label: 'Edit',
                    color: AppColors.primarySoft,
                  ),
                  if (showSync)
                    _menuItem(
                      value: 'sync',
                      icon: Icons.favorite_outlined,
                      label: 'Sync to Health Connect',
                      color: _hcColor,
                    ),
                  _menuItem(
                    value: 'delete',
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    color: AppColors.error,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _menuItem({
    required String value,
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return PopupMenuItem<String>(
      value: value,
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(color: color, fontSize: 14)),
        ],
      ),
    );
  }
}
