// Executes model-submitted read-only SQL against a dedicated read-only
// connection to the app's live SQLite database. Used only by the coach's
// run_sql_query tool — never the app's own read/write connection. See
// docs/superpowers/specs/2026-08-08-sqlite-migration-and-coach-sql-tool-design.md §7.

import 'package:sqflite/sqflite.dart';

class SqlValidationException implements Exception {
  SqlValidationException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SqlQueryService {
  SqlQueryService(this.databasePath);

  final String databasePath;

  static const _busyRetryDelays = [
    Duration(milliseconds: 50),
    Duration(milliseconds: 100),
    Duration(milliseconds: 200),
    Duration(milliseconds: 400),
  ];
  static const _busyRetryWindow = Duration(seconds: 2);
  static const _sqliteBusy = 5;

  static const _forbiddenKeywords = [
    'INSERT',
    'UPDATE',
    'DELETE',
    'DROP',
    'ALTER',
    'CREATE',
    'ATTACH',
    'DETACH',
    'PRAGMA',
    'VACUUM',
    'REPLACE',
    'TRIGGER',
  ];

  static const _forbiddenIdentifiers = [
    'CONVERSATIONS',
    'MESSAGES_JSON',
    'CONVERSATION_MESSAGE_CHUNKS',
    'REPFORGE_AI_RUNS',
    'REPFORGE_AI_META',
    'REPFORGE_AI_OPERATIONS',
    'SETTINGS',
    'SQLITE_MASTER',
    'SQLITE_TEMP_MASTER',
    'SQLITE_SCHEMA',
    'SQLITE_TEMP_SCHEMA',
    'SQLITE_DBPAGE',
    'SQLITE_STAT1',
    'SQLITE_STAT2',
    'SQLITE_STAT3',
    'SQLITE_STAT4',
  ];

  String _sanitize(String rawQuery) {
    var q = rawQuery.trim();
    if (q.endsWith(';')) {
      q = q.substring(0, q.length - 1).trim();
    }
    if (q.contains(';')) {
      throw SqlValidationException('Only a single SQL statement is allowed.');
    }
    final upper = q.toUpperCase();
    if (!(upper.startsWith('SELECT') || upper.startsWith('WITH'))) {
      throw SqlValidationException('Only SELECT queries are allowed.');
    }
    for (final kw in _forbiddenKeywords) {
      if (RegExp('\\b$kw\\b').hasMatch(upper)) {
        throw SqlValidationException('Query contains a forbidden keyword: $kw');
      }
    }
    for (final id in _forbiddenIdentifiers) {
      if (RegExp('\\b$id\\b').hasMatch(upper)) {
        throw SqlValidationException(
          'Query references a restricted table: $id',
        );
      }
    }
    if (upper.contains('PRAGMA_')) {
      throw SqlValidationException(
        'Query references a restricted table: PRAGMA_*',
      );
    }
    return q;
  }

  /// Runs [rawQuery] read-only and returns {'row_count', 'rows'} on success
  /// or {'error': message} on any validation or execution failure. Never
  /// throws — callers (the coach tool loop) always get a JSON-safe result.
  Future<Map<String, Object?>> runQuery(String rawQuery, {int? limit}) async {
    final cappedLimit = (limit ?? 200).clamp(1, 500);

    final String safeQuery;
    try {
      safeQuery = _sanitize(rawQuery);
    } on SqlValidationException catch (e) {
      return {'error': e.message};
    }

    final elapsed = Stopwatch()..start();
    try {
      for (var retry = 0; ; retry++) {
        Database? db;
        try {
          // sqflite's shared instances are keyed by path, even for read-only
          // opens. Use a separate instance so closing it leaves the writer open.
          db = await openReadOnlyDatabase(databasePath, singleInstance: false);
          final rows = await db.rawQuery(
            'SELECT * FROM (\n$safeQuery\n) LIMIT ?',
            [cappedLimit + 1],
          );
          final returned = rows.take(cappedLimit).toList();
          return {
            'row_count': returned.length,
            'rows': returned,
            'truncated': rows.length > cappedLimit,
            'row_limit': cappedLimit,
          };
        } on DatabaseException catch (e) {
          final code = e.getResultCode();
          // SQLite extended result codes store the primary code in the low byte.
          if (code == null || (code & 0xff) != _sqliteBusy) rethrow;
        } finally {
          await db?.close();
        }

        if (retry == _busyRetryDelays.length ||
            elapsed.elapsed + _busyRetryDelays[retry] >= _busyRetryWindow) {
          return {'error': 'The database is busy. Try the query again.'};
        }
        await Future<void>.delayed(_busyRetryDelays[retry]);
      }
    } catch (e) {
      return {'error': 'Query failed: $e'};
    }
  }
}
