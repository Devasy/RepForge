import 'package:intl/intl.dart';

import 'csv_table.dart';

enum WorkoutCsvSource {
  hevy('Hevy'),
  strong('Strong');

  const WorkoutCsvSource(this.label);
  final String label;
}

enum WorkoutCsvUnit {
  kg(1),
  lbs(0.45359237);

  const WorkoutCsvUnit(this.kgFactor);
  final double kgFactor;

  double toKg(double weight) => weight * kgFactor;
}

class CsvSet {
  CsvSet({required this.weight, this.reps = 0, this.seconds = 0});
  final double weight;
  final int reps;
  final int seconds;
  final List<CsvSet> drops = [];
}

class CsvExercise {
  CsvExercise(this.name);
  final String name;
  final List<CsvSet> sets = [];
  String? notes;
}

class CsvWorkout {
  CsvWorkout({
    required this.title,
    required this.start,
    required this.minutes,
    this.notes,
  });
  final String title;
  final DateTime start;
  final int minutes;
  final String? notes;
  final Map<String, CsvExercise> _exercises = {};

  List<CsvExercise> get exercises =>
      _exercises.values.where((e) => e.sets.isNotEmpty).toList();

  CsvExercise exercise(String name) =>
      _exercises.putIfAbsent(name.toLowerCase(), () => CsvExercise(name));
}

/// Everything read from an export, in the file's own weight unit.
class WorkoutCsvFile {
  WorkoutCsvFile(this.source);
  final WorkoutCsvSource source;
  List<CsvWorkout> workouts = [];

  /// Null when the export does not say, which older Strong files never do.
  WorkoutCsvUnit? unit;
  int warmupSets = 0;
  int cardioSets = 0;

  /// Sets rated with RPE, which RepForge has no per-set field for.
  int effortSets = 0;
  int unreadableRows = 0;
}

enum _SetKind { working, warmup, drop, notASet, unknown }

/// Reads the workout history exported by Hevy or Strong.
class WorkoutCsvParser {
  WorkoutCsvParser._(this._table, this._file);

  static WorkoutCsvFile parse(String text) {
    final table = CsvTable.parse(text);
    final source = _detect(table);
    if (source == null) {
      throw const FormatException('This is not a Hevy or Strong export.');
    }
    return WorkoutCsvParser._(table, WorkoutCsvFile(source))._read();
  }

  static WorkoutCsvSource? _detect(CsvTable table) {
    if (table.hasAll(['exercise title', 'start time', 'reps'])) {
      return WorkoutCsvSource.hevy;
    }
    if (table.hasAll(['exercise name', 'set order', 'date', 'reps'])) {
      return WorkoutCsvSource.strong;
    }
    return null;
  }

  static const _weightColumns = [
    'weight kg',
    'weight lbs',
    'weight lb',
    'weight',
  ];
  static const _distanceColumns = [
    'distance km',
    'distance miles',
    'distance meters',
    'distance',
  ];

  final CsvTable _table;
  final WorkoutCsvFile _file;
  final Map<String, CsvWorkout> _workouts = {};

  bool get _isHevy => _file.source == WorkoutCsvSource.hevy;

  WorkoutCsvFile _read() {
    if (_table.hasAll(['weight kg'])) {
      _file.unit = WorkoutCsvUnit.kg;
    } else if (_table.hasAll(['weight lbs']) || _table.hasAll(['weight lb'])) {
      _file.unit = WorkoutCsvUnit.lbs;
    }
    _table.rows.forEach(_readRow);
    _file.workouts =
        _workouts.values.where((w) => w.exercises.isNotEmpty).toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    return _file;
  }

  void _readRow(CsvRow row) {
    final start = _date(row[_isHevy ? 'start time' : 'date']);
    final name = row[_isHevy ? 'exercise title' : 'exercise name'];
    final kind = _kind(row[_isHevy ? 'set type' : 'set order']);
    if (start == null || name.isEmpty || kind == _SetKind.unknown) {
      _file.unreadableRows++;
      return;
    }
    final exercise = _workoutFor(row, start).exercise(name);
    _addNote(exercise, row[_isHevy ? 'exercise notes' : 'notes']);
    if (kind == _SetKind.notASet) return;
    if ((_number(row['rpe']) ?? 0) > 0) _file.effortSets++;
    if (kind == _SetKind.warmup) {
      _file.warmupSets++;
      return;
    }
    _addSet(exercise, row, kind);
  }

  CsvWorkout _workoutFor(CsvRow row, DateTime start) {
    final named = row[_isHevy ? 'title' : 'workout name'];
    final title = named.isEmpty ? 'Workout' : named;
    return _workouts.putIfAbsent('$start|$title', () {
      final notes = row[_isHevy ? 'description' : 'workout notes'];
      return CsvWorkout(
        title: title,
        start: start,
        minutes: _minutes(row, start),
        notes: notes.isEmpty ? null : notes,
      );
    });
  }

  void _addNote(CsvExercise exercise, String note) {
    final current = exercise.notes;
    if (note.isEmpty || (current?.split('\n').contains(note) ?? false)) return;
    if (current == note) return;
    exercise.notes = current == null ? note : '$current\n$note';
  }

  void _addSet(CsvExercise exercise, CsvRow row, _SetKind kind) {
    final weight = _number(row.first(_weightColumns));
    final reps = _number(row['reps']);
    final seconds = _number(row.first(['duration seconds', 'seconds']));
    final distance = _number(row.first(_distanceColumns));
    if ([weight, reps, seconds, distance].any((v) => v == null || v < 0)) {
      _file.unreadableRows++;
      return;
    }
    if (reps! < 1 && distance! > 0) {
      _file.cardioSets++;
      return;
    }
    if (reps < 1 && seconds! < 1) {
      _file.unreadableRows++;
      return;
    }
    final set = CsvSet(
      weight: _inFileUnit(weight!, row['weight unit']),
      reps: reps.round(),
      seconds: reps < 1 ? seconds!.round() : 0,
    );
    final canDrop = set.reps > 0 && (exercise.sets.lastOrNull?.reps ?? 0) > 0;
    if (kind == _SetKind.drop && canDrop) {
      exercise.sets.last.drops.add(set);
    } else {
      exercise.sets.add(set);
    }
  }

  double _inFileUnit(double weight, String unitText) {
    final rowUnit = switch (unitText.toLowerCase()) {
      'kg' || 'kgs' => WorkoutCsvUnit.kg,
      'lb' || 'lbs' => WorkoutCsvUnit.lbs,
      _ => null,
    };
    if (rowUnit == null) return weight;
    final fileUnit = _file.unit ??= rowUnit;
    if (rowUnit == fileUnit) return weight;
    return rowUnit.toKg(weight) / fileUnit.kgFactor;
  }

  static _SetKind _kind(String text) {
    final value = text.toLowerCase();
    return switch (value) {
      'warmup' || 'w' => _SetKind.warmup,
      'dropset' || 'd' => _SetKind.drop,
      '' || 'normal' || 'failure' || 'f' => _SetKind.working,
      'rest timer' || 'note' => _SetKind.notASet,
      _ when int.tryParse(value) != null => _SetKind.working,
      _ => _SetKind.unknown,
    };
  }

  static final _hevyDate = DateFormat('d MMM yyyy, HH:mm', 'en_US');

  static DateTime? _date(String text) =>
      DateTime.tryParse(text)?.toLocal() ?? _hevyDate.tryParse(text);

  /// Blank means "not recorded", so it reads as zero; null means unreadable.
  static double? _number(String text) {
    if (text.isEmpty) return 0;
    final plain = text.contains('.')
        ? text.replaceAll(',', '')
        : text.replaceAll(',', '.');
    final value = double.tryParse(plain);
    return value != null && value.isFinite ? value : null;
  }

  int _minutes(CsvRow row, DateTime start) {
    final int seconds;
    if (_isHevy) {
      final end = _date(row['end time']);
      seconds = end == null ? 0 : end.difference(start).inSeconds;
    } else {
      seconds = _durationSeconds(
        row.first(['duration sec', 'workout duration', 'duration']),
      );
    }
    if (seconds <= 0 || seconds > Duration.secondsPerDay) return 0;
    return (seconds / 60).round().clamp(1, 1440);
  }

  static int _durationSeconds(String text) {
    final plain = int.tryParse(text);
    if (plain != null) return plain;
    const units = {'h': 3600, 'm': 60, 's': 1};
    return RegExp(r'(\d+)\s*([hms])')
        .allMatches(text.toLowerCase())
        .fold(0, (sum, m) => sum + int.parse(m[1]!) * units[m[2]]!);
  }
}
