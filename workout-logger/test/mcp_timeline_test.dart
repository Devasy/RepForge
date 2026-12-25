import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/screens/mcp/mcp_timeline.dart';
import 'package:repforge/services/mcp/mcp_activity.dart';

import 'test_utils/mock_storage_service.dart';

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

  test('overlapping older reads are never matched by guesswork', () {
    const tool = 'get_exercise_performance';
    final events = buildMcpTimeline([
      _entry(tool, 'Called\n{"exercise_name":"Pull-ups"}'),
      _entry(tool, 'Called\n{"exercise_name":"Squat"}'),
      _entry(tool, 'Result\n{"exercise":"Squat"}'),
      _entry(tool, 'Result\n{"exercise":"Pull-ups"}'),
      _entry(tool, 'Called\n{"exercise_name":"Dips"}'),
      _entry(tool, 'Result\n{"session_count":2}'),
    ]);
    expect(events, hasLength(5));
    expect(events.first.result, isEmpty);
    expect(events[2].headline, 'Checked Squat');
    expect(events.last.headline, 'Checked Dips');
    expect(events.last.summary, '2 workouts');
  });

  test('a change too long to preview stays one step', () async {
    final storage = MockStorageService();
    final activity = McpActivityStore(storage);
    addTearDown(activity.dispose);
    final id = activity.beginSession();
    const tool = 'create_training_program';
    await activity.record(
      id,
      title: 'Approval requested',
      tool: tool,
      details: {
        'operation_id': 'op-1',
        'arguments': {
          'weeks': [for (var i = 0; i < 12; i++) 'x' * 1900],
        },
      },
    );
    await activity.record(
      id,
      title: 'Applied',
      tool: tool,
      details: {'operation_id': 'op-1'},
    );

    final messages = [
      for (final m in activity.chats.single.messages)
        ChatMessage.fromJson(m.toJson()),
    ];
    expect(messages.first.text, endsWith('…'));
    final event = buildMcpTimeline(messages).single;
    expect(event.state, McpEventState.done);
    expect(event.summary, 'Saved');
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
