/// A parsed CSV file whose cells are looked up by header name.
///
/// Header names ignore case and punctuation: `weight_kg`, `Weight (kg)` and
/// `weight kg` are the same column.
class CsvTable {
  CsvTable._(this._columns, this._records);

  factory CsvTable.parse(String text) {
    final source = text.startsWith('\uFEFF') ? text.substring(1) : text;
    final records = _split(source, _separatorOf(source));
    if (records.isEmpty) return CsvTable._(const {}, const []);
    final columns = <String, int>{};
    for (final (index, name) in records.first.indexed) {
      columns.putIfAbsent(_normalise(name), () => index);
    }
    return CsvTable._(columns, records.skip(1).toList());
  }

  final Map<String, int> _columns;
  final List<List<String>> _records;

  Iterable<CsvRow> get rows => _records.map((cells) => CsvRow._(this, cells));

  bool hasAll(List<String> names) => names.every(_columns.containsKey);

  static String _normalise(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static String _separatorOf(String text) {
    final header = text.split(RegExp(r'[\r\n]')).first;
    final unquoted = header.replaceAll(RegExp('"[^"]*"'), '');
    int count(String separator) => separator.allMatches(unquoted).length;
    return [',', ';', '\t'].reduce((a, b) => count(b) > count(a) ? b : a);
  }

  static List<List<String>> _split(String text, String separator) {
    final records = <List<String>>[];
    var record = <String>[];
    final cell = StringBuffer();
    var quoted = false;

    void endCell() {
      record.add(cell.toString().trim());
      cell.clear();
    }

    void endRecord() {
      endCell();
      if (record.any((value) => value.isNotEmpty)) records.add(record);
      record = [];
    }

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (quoted) {
        if (char != '"') {
          cell.write(char);
        } else if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else if (char == '"' && cell.isEmpty) {
        quoted = true;
      } else if (char == separator) {
        endCell();
      } else if (char == '\n') {
        endRecord();
      } else if (char != '\r') {
        cell.write(char);
      }
    }
    endRecord();
    return records;
  }
}

class CsvRow {
  CsvRow._(this._table, this._cells);
  final CsvTable _table;
  final List<String> _cells;

  /// The trimmed cell, or an empty string when the column or cell is missing.
  String operator [](String column) {
    final index = _table._columns[column];
    return index == null || index >= _cells.length ? '' : _cells[index];
  }

  /// The first of [columns] that has a value.
  String first(List<String> columns) => columns
      .map((c) => this[c])
      .firstWhere((v) => v.isNotEmpty, orElse: () => '');
}
