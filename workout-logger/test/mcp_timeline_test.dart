import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/screens/mcp/mcp_timeline.dart';

ChatMessage _entry(String tool, String text) =>
    ChatMessage(role: 'model', text: text, toolCalls: [tool]);

void main() {
  test('a read becomes one plain-language step', () {
    final event = buildMcpTimeline([
      _entry(
        'get_exercise_performance',
        'Result\n{"arguments":{"exercise_name":"Pull-ups"},"result":{"session_count":9}}',
      ),
    ]).single;
    expect(event.headline, 'Checked Pull-ups');
    expect(event.summary, '9 workouts');
    expect(event.state, McpEventState.done);
  });

  test('older saved chats fold separate request and result entries', () {
    final events = buildMcpTimeline([
      _entry('run_sql_query', 'Called\n{"query":"SELECT 1"}'),
      _entry('run_sql_query', 'Result\n{"row_count":1,"rows":[]}'),
    ]);
    expect(events.single.request['query'], 'SELECT 1');
    expect(events.single.summary, '1 row');
  });

  test('a change moves through approval as one step', () {
    final requested = _entry(
      'create_routine',
      'Approval requested\n{"operation_id":"a","arguments":{"name":"Pull day"}}',
    );
    final waiting = buildMcpTimeline([requested]).single;
    expect(waiting.state, McpEventState.waiting);

    final events = buildMcpTimeline([
      requested,
      _entry('create_routine', 'Approved\n{"operation_id":"a"}'),
      _entry(
        'create_routine',
        'Applied\n{"operation_id":"a","result":{"id":"r1"}}',
      ),
      _entry('create_routine', 'Declined\n{"operation_id":"b"}'),
    ]);
    expect(events, hasLength(2));
    expect(events.first.headline, 'Create routine');
    expect(events.first.summary, 'Pull day · Saved');
    expect(events.last.state, McpEventState.declined);
  });

  test('failures explain themselves and cut-off previews stay available', () {
    final events = buildMcpTimeline([
      _entry(
        'run_sql_query',
        'Failed\n{"arguments":{},"result":{"error":"no such table: x"}}',
      ),
      _entry('get_all_routines', 'Result\n{"result":{"routines":[{"na…'),
    ]);
    expect(events.first.summary, 'no such table: x');
    expect(events.last.headline, 'Read your routines');
    expect(events.last.raw, hasLength(1));
  });
}
