// Runs model-submitted SELECTs for the run_sql_query tool on the app's own connection.

import 'package:sqflite/sqflite.dart';

class SqlValidationException implements Exception {
  SqlValidationException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SqlQueryService {
  SqlQueryService(this._database);

  final Database _database;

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

    try {
      final rows = await _database.transaction(
        (txn) => _readOnly(txn, safeQuery, cappedLimit + 1),
      );
      return {
        'row_count': rows.length.clamp(0, cappedLimit),
        'rows': rows.take(cappedLimit).toList(),
        'truncated': rows.length > cappedLimit,
        'row_limit': cappedLimit,
      };
    } catch (e) {
      return {'error': 'Query failed: $e'};
    }
  }

  // A second connection can hit SQLITE_BUSY, and on Android it shares sqflite's one worker thread.
  static Future<List<Map<String, Object?>>> _readOnly(
    Transaction txn,
    String query,
    int limit,
  ) async {
    await txn.execute('PRAGMA query_only = ON');
    try {
      return await txn.rawQuery('SELECT * FROM (\n$query\n) LIMIT ?', [limit]);
    } finally {
      await txn.execute('PRAGMA query_only = OFF');
    }
  }
}
