// Health History Manager
//
// Serves arbitrary-range sleep & heart-rate data for the detail screens.
// Stateless w.r.t. UI (not a ChangeNotifier) — screens drive it via
// FutureBuilder. The Health Connect service already reads any date range;
// this manager owns the windowing, bucketing and light caching on top.
//
// Performance: Day/Week use full HR samples (heavy, cached per immutable past
// day). Month/Year use restingHeartRate records (one/day, light) so a year
// never fans out into 365 sample queries.

import 'dart:convert';

import '../../models/models.dart';
import '../../models/sleep_hr_models.dart';
import '../../models/workout_hr_models.dart';
import '../interfaces/health_connect_service_interface.dart';
import '../interfaces/storage_service_interface.dart';
import '../utils/sleep_hr_builder.dart';
import '../utils/workout_hr_builder.dart';

class HealthHistoryManager {
  final IHealthConnectService _hc;
  final IStorageService _storage;

  HealthHistoryManager(this._hc, this._storage);

  // ── Date helpers ────────────────────────────────────────────────────────────

  static String dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static DateTime _midnight(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The [start, end) window covered by [g] anchored at [anchor].
  /// Day → that day. Week → 7 days ending on anchor. Month/Year → calendar unit.
  static ({DateTime start, DateTime end}) rangeFor(
    DateTime anchor,
    HealthGranularity g,
  ) {
    final day = _midnight(anchor);
    switch (g) {
      case HealthGranularity.day:
        return (start: day, end: DateTime(day.year, day.month, day.day + 1));
      case HealthGranularity.week:
        return (
          start: DateTime(day.year, day.month, day.day - 6),
          end: DateTime(day.year, day.month, day.day + 1),
        );
      case HealthGranularity.month:
        final start = DateTime(day.year, day.month, 1);
        final end = DateTime(day.year, day.month + 1, 1);
        return (start: start, end: end);
      case HealthGranularity.year:
        return (start: DateTime(day.year, 1, 1), end: DateTime(day.year + 1, 1, 1));
    }
  }

  /// Steps the anchor by one unit of [g] in [dir] (+1 forward, -1 back).
  static DateTime stepBy(DateTime anchor, HealthGranularity g, int dir) {
    final day = _midnight(anchor);
    switch (g) {
      case HealthGranularity.day:
        return day.add(Duration(days: dir));
      case HealthGranularity.week:
        return day.add(Duration(days: 7 * dir));
      case HealthGranularity.month:
        return DateTime(day.year, day.month + dir, day.day);
      case HealthGranularity.year:
        return DateTime(day.year + dir, day.month, day.day);
    }
  }

  Future<Set<HealthReadType>> _granted() => _hc.grantedReadTypes();

  /// HR breakdown for one recorded workout: curve, peak/avg/min, exercise
  /// sections, and per-rest HR recovery. Null when no HR data covers the window.
  Future<WorkoutHrAnalysis?> workoutHr(WorkoutSession session) async {
    final granted = await _granted();
    return buildWorkoutHrAnalysis(_hc, session, granted);
  }

  // ── Day detail ──────────────────────────────────────────────────────────────

  /// Overnight HR snapshot for the night ending the morning of [morning].
  Future<SleepHrSnapshot?> sleepNight(DateTime morning) async {
    final granted = await _granted();
    return buildSleepHrSnapshot(_hc, morning, granted);
  }

  /// All-day HR snapshot for [day]. Immutable past days are cached permanently;
  /// today is always rebuilt (data is still accumulating).
  Future<HrDaySnapshot?> hrDay(DateTime day) async {
    final d = _midnight(day);
    final isPast = d.isBefore(_midnight(DateTime.now()));
    final cacheKey = 'hr.day.${dateKey(d)}';

    if (isPast) {
      final cached = await _readCachedHrDay(cacheKey);
      if (cached != null) return cached;
    }

    final granted = await _granted();
    final snap = await buildHrDaySnapshot(_hc, d, granted);
    if (snap != null && isPast) {
      try {
        await _storage.saveSetting(cacheKey, jsonEncode(snap.toJson()));
      } catch (_) {/* cache best-effort */}
    }
    return snap;
  }

  Future<HrDaySnapshot?> _readCachedHrDay(String key) async {
    try {
      final raw = await _storage.getSetting(key);
      if (raw == null) return null;
      return HrDaySnapshot.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  // ── Sleep aggregation ─────────────────────────────────────────────────────────

  /// Observed nightly totals ordered by local sleep end in [start, end).
  Future<List<SleepDayBar>> sleepBarsInRange(
    DateTime start,
    DateTime end, {
    DateTime? completedBy,
  }) async {
    if (!start.isBefore(end)) return const [];
    final granted = await _granted();
    if (!granted.contains(HealthReadType.sleep)) return const [];
    return _readSleepBarsInRange(
      start.toLocal(),
      end.toLocal(),
      completedBy: completedBy,
    );
  }

  Future<List<SleepDayBar>> _readSleepBarsInRange(
    DateTime start,
    DateTime end, {
    DateTime? completedBy,
  }) async {
    final periods = await _readSleepPeriods(start, end);
    final byNight = _tallySleepPeriods(
      periods,
      start: start,
      end: end,
      completedBy: completedBy,
    );
    final dates = byNight.keys.toList()..sort();
    return [for (final date in dates) byNight[date]!.toBar(date)];
  }

  /// Sleep on the local date of each workout, through the workout's start.
  Future<Map<DateTime, SleepDayBar>> sleepBeforeWorkouts({
    required DateTime start,
    required DateTime end,
    required Iterable<DateTime> workoutStarts,
  }) async {
    final workouts = workoutStarts.where((workout) {
      return !workout.isBefore(start) && workout.isBefore(end);
    }).toList();
    if (workouts.isEmpty) return const {};
    final granted = await _granted();
    if (!granted.contains(HealthReadType.sleep)) return const {};

    final periods = await _readSleepPeriods(start.toLocal(), end.toLocal());
    final periodsByDate = <DateTime, List<SleepPeriod>>{};
    for (final period in periods) {
      final date = _midnight(period.end.toLocal());
      periodsByDate.putIfAbsent(date, () => []).add(period);
    }

    final results = <DateTime, SleepDayBar>{};
    for (final workout in workouts) {
      final date = _midnight(workout.toLocal());
      final sameDay = periodsByDate[date];
      if (sameDay == null) continue;
      final tally = _tallySleepPeriods(
        sameDay,
        start: start,
        end: end,
        completedBy: workout,
      )[date];
      if (tally != null) results[workout] = tally.toBar(date);
    }
    return results;
  }

  Future<List<SleepPeriod>> _readSleepPeriods(
    DateTime start,
    DateTime end,
  ) async {
    // Include intervals that started the evening before the first date.
    final records = await _hc.readSleepSessions(
      DateTime(start.year, start.month, start.day - 1),
      DateTime(end.year, end.month, end.day + 1),
    );
    return records.where((period) => period.start.isBefore(period.end)).toList()
      ..sort((a, b) {
        final byDetail = _sleepDetail(b).compareTo(_sleepDetail(a));
        if (byDetail != 0) return byDetail;
        final byStart = a.start.compareTo(b.start);
        return byStart == 0 ? b.end.compareTo(a.end) : byStart;
      });
  }

  static Map<DateTime, _StageTally> _tallySleepPeriods(
    Iterable<SleepPeriod> periods, {
    required DateTime start,
    required DateTime end,
    DateTime? completedBy,
  }) {
    final byNight = <DateTime, _StageTally>{};
    final covered = <_TimeSpan>[];
    for (final period in periods) {
      final endedAt = period.end.toLocal();
      if (endedAt.isBefore(start) ||
          !endedAt.isBefore(end) ||
          (completedBy != null && endedAt.isAfter(completedBy))) {
        continue;
      }
      final uncovered = _uncoveredSleepSpan(period, covered);
      if (uncovered.isEmpty) continue;
      covered.addAll(uncovered);
      covered.sort((a, b) => a.start.compareTo(b.start));

      final tally = byNight.putIfAbsent(_midnight(endedAt), _StageTally.new);
      tally.add(period, spans: uncovered, endedAt: endedAt);
    }

    return byNight;
  }

  static int _sleepDetail(SleepPeriod period) {
    if (period.stageTimeline.isNotEmpty) return 2;
    return period.hasStages ? 1 : 0;
  }

  static List<_TimeSpan> _uncoveredSleepSpan(
    SleepPeriod period,
    List<_TimeSpan> covered,
  ) {
    final end = period.end;
    var cursor = period.start;
    final uncovered = <_TimeSpan>[];
    for (final span in covered) {
      if (!span.end.isAfter(cursor)) continue;
      if (!span.start.isBefore(end)) break;
      if (span.start.isAfter(cursor)) {
        uncovered.add((start: cursor, end: span.start));
      }
      cursor = span.end;
      if (!cursor.isBefore(end)) break;
    }
    if (cursor.isBefore(end)) uncovered.add((start: cursor, end: end));
    return uncovered;
  }

  /// Aggregated sleep-duration bars for [g] anchored at [anchor].
  /// Day/Week/Month → one bar per night; Year → 12 monthly averages.
  /// Bars are emitted for every calendar slot in range (zero-filled) so the
  /// chart axis stays stable.
  Future<List<SleepDayBar>> sleepBars(
    DateTime anchor,
    HealthGranularity g,
  ) async {
    final granted = await _granted();
    if (!granted.contains(HealthReadType.sleep)) return const [];

    final r = rangeFor(anchor, g);
    final nights = await _readSleepBarsInRange(r.start, r.end);

    if (g == HealthGranularity.year) {
      // Average each month's nightly totals.
      final byMonth = <int, List<SleepDayBar>>{};
      for (final night in nights) {
        byMonth.putIfAbsent(night.date.month, () => []).add(night);
      }
      return List.generate(12, (i) {
        final month = i + 1;
        final tallies = byMonth[month] ?? const [];
        final date = DateTime(_midnight(anchor).year, month, 1);
        if (tallies.isEmpty) {
          return _emptySleepBar(date);
        }
        final n = tallies.length;
        return SleepDayBar(
          date: date,
          hasStageData: tallies.every((night) => night.hasStageData),
          totalMinutes: tallies.fold(0, (s, t) => s + t.totalMinutes) ~/ n,
          deepMin: tallies.fold(0, (s, t) => s + t.deepMin) ~/ n,
          remMin: tallies.fold(0, (s, t) => s + t.remMin) ~/ n,
          lightMin: tallies.fold(0, (s, t) => s + t.lightMin) ~/ n,
          awakeMin: tallies.fold(0, (s, t) => s + t.awakeMin) ~/ n,
        );
      });
    }

    // Per-night bars for each day in the range.
    final byDate = {for (final night in nights) night.date: night};
    return [
      for (
        var d = r.start;
        d.isBefore(r.end);
        d = DateTime(d.year, d.month, d.day + 1)
      )
        byDate[d] ?? _emptySleepBar(d),
    ];
  }

  static SleepDayBar _emptySleepBar(DateTime date) => SleepDayBar(
    date: date,
    totalMinutes: 0,
    deepMin: 0,
    remMin: 0,
    lightMin: 0,
    awakeMin: 0,
  );

  // ── HR aggregation ────────────────────────────────────────────────────────────

  /// Aggregated HR range bars for [g] anchored at [anchor].
  /// Week → per-day min/max from full samples (cached). Month/Year → daily /
  /// monthly min–max of resting-HR records (light query path).
  Future<List<HrRangeBar>> hrBars(
    DateTime anchor,
    HealthGranularity g,
  ) async {
    final granted = await _granted();
    if (!granted.contains(HealthReadType.heartRate) &&
        !granted.contains(HealthReadType.restingHeartRate)) {
      return const [];
    }
    final r = rangeFor(anchor, g);

    if (g == HealthGranularity.week) {
      final bars = <HrRangeBar>[];
      for (
        var d = r.start;
        d.isBefore(r.end);
        d = DateTime(d.year, d.month, d.day + 1)
      ) {
        final snap = await hrDay(d);
        bars.add(HrRangeBar(
          date: d,
          label: _weekdayLabel(d),
          minBpm: snap?.minBpm ?? 0,
          maxBpm: snap?.maxBpm ?? 0,
          avgBpm: snap?.avgBpm ?? 0,
          restingBpm: snap?.restingBpm,
        ));
      }
      return bars;
    }

    // Month / Year → resting-HR records only.
    final rhr = granted.contains(HealthReadType.restingHeartRate)
        ? await _hc.readRestingHeartRate(r.start, r.end)
        : <HealthSample>[];

    final byDay = <String, List<double>>{};
    for (final s in rhr) {
      byDay.putIfAbsent(dateKey(s.time), () => []).add(s.value);
    }

    if (g == HealthGranularity.month) {
      final bars = <HrRangeBar>[];
      for (
        var d = r.start;
        d.isBefore(r.end);
        d = DateTime(d.year, d.month, d.day + 1)
      ) {
        final vals = byDay[dateKey(d)] ?? const [];
        bars.add(_rangeBar(d, '${d.day}', vals));
      }
      return bars;
    }

    // Year → 12 monthly bars.
    final byMonth = <int, List<double>>{};
    byDay.forEach((key, vals) {
      final m = DateTime.parse(key).month;
      byMonth.putIfAbsent(m, () => []).addAll(vals);
    });
    return List.generate(12, (i) {
      final month = i + 1;
      final date = DateTime(_midnight(anchor).year, month, 1);
      return _rangeBar(date, _monthLabel(month), byMonth[month] ?? const []);
    });
  }

  HrRangeBar _rangeBar(DateTime date, String label, List<double> vals) {
    if (vals.isEmpty) {
      return HrRangeBar(
          date: date, label: label, minBpm: 0, maxBpm: 0, avgBpm: 0, restingBpm: null);
    }
    final mn = vals.reduce((a, b) => a < b ? a : b);
    final mx = vals.reduce((a, b) => a > b ? a : b);
    final avg = vals.reduce((a, b) => a + b) / vals.length;
    return HrRangeBar(
      date: date,
      label: label,
      minBpm: mn.round(),
      maxBpm: mx.round(),
      avgBpm: avg,
      restingBpm: avg.round(),
    );
  }

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'];
  String _weekdayLabel(DateTime d) => _weekdays[d.weekday - 1];
  String _monthLabel(int month) => _months[month - 1];
}

typedef _TimeSpan = ({DateTime start, DateTime end});

/// Accumulates stage minutes for one night across disjoint sleep spans.
class _StageTally {
  int total = 0;
  int deep = 0;
  int rem = 0;
  int light = 0;
  int awake = 0;
  DateTime? latestEnd;
  bool hasStageData = true;

  void add(
    SleepPeriod period, {
    required List<_TimeSpan> spans,
    required DateTime endedAt,
  }) {
    if (latestEnd == null || endedAt.isAfter(latestEnd!)) latestEnd = endedAt;
    final uncovered = spans.fold(0, (sum, span) {
      return sum + span.end.difference(span.start).inMicroseconds;
    });
    final duration = period.end.difference(period.start).inMicroseconds;

    if (period.stageTimeline.isNotEmpty) {
      final stages = period.stageTimeline.toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      final stageMicros = {'deep': 0, 'rem': 0, 'light': 0, 'awake': 0};
      for (final span in spans) {
        var cursor = span.start;
        for (final stage in stages) {
          final previous = stageMicros[stage.stage];
          if (previous == null || !stage.end.isAfter(cursor)) continue;
          if (!stage.start.isBefore(span.end)) break;
          final start = cursor.isAfter(stage.start) ? cursor : stage.start;
          final end = span.end.isBefore(stage.end) ? span.end : stage.end;
          if (!start.isBefore(end)) continue;
          stageMicros[stage.stage] =
              previous + end.difference(start).inMicroseconds;
          cursor = end;
        }
      }
      int minutes(int micros) => Duration(microseconds: micros).inMinutes;
      final staged = stageMicros.values.fold(0, (sum, micros) => sum + micros);
      final awakeMicros = stageMicros['awake']!;
      hasStageData = hasStageData && staged == uncovered;
      deep += minutes(stageMicros['deep']!);
      rem += minutes(stageMicros['rem']!);
      light += minutes(stageMicros['light']!);
      awake += minutes(awakeMicros);
      // Count unstaged time as the recorded span, minus any observed awake time.
      total += minutes(uncovered - awakeMicros);
      return;
    }

    // Keep stage totals for complete periods. When a partial record only has
    // stage totals, its overlap cannot be assigned to any specific stage.
    int prorate(int? minutes) => (minutes ?? 0) * uncovered ~/ duration;
    final addedDeep = prorate(period.deepMinutes);
    final addedRem = prorate(period.remMinutes);
    final addedLight = prorate(period.lightMinutes);
    hasStageData = hasStageData && period.hasStages;
    deep += addedDeep;
    rem += addedRem;
    light += addedLight;
    awake += prorate(period.awakeMinutes);
    total += period.hasStages
        ? addedDeep + addedRem + addedLight
        : Duration(microseconds: uncovered).inMinutes;
  }

  SleepDayBar toBar(DateTime date) => SleepDayBar(
    date: date,
    endedAt: latestEnd,
    hasStageData: hasStageData,
    totalMinutes: total,
    deepMin: deep,
    remMin: rem,
    lightMin: light,
    awakeMin: awake,
  );
}
