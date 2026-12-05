import 'dart:async';

import 'package:ai_orchestration/ai_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/services/mcp/mcp_tool_session.dart';

class _Tool implements AgentTool {
  int runs = 0;
  Future<void>? waitToFinish;

  @override
  final ToolDefinition definition;

  _Tool(String name, ToolEffect effect)
    : definition = ToolDefinition(
        name: name,
        description: 'A test tool.',
        effect: effect,
        arguments: ValueSchema.object(
          properties: {'value': ValueSchema.string()},
          required: ['value'],
        ),
      );

  @override
  Future<ToolOutcome> execute(ToolContext context) async {
    runs++;
    await waitToFinish;
    return ToolSuccess(context.call.arguments);
  }
}

Map<String, Object?> _data(JsonMap result) =>
    result['structuredContent']! as JsonMap;

void main() {
  late _Tool read;
  late _Tool write;
  late McpToolSession session;
  late List<String> events;
  late List<JsonMap> activityDetails;

  setUp(() {
    read = _Tool('read', ToolEffect.read);
    write = _Tool('write', ToolEffect.write);
    events = [];
    activityDetails = [];
    session = McpToolSession(
      registry: ToolRegistry([read, write]),
      onApprovalsChanged: () {},
      onActivity: (tool, title, details) {
        events.add('$tool:$title');
        activityDetails.add(details);
      },
      toolTimeout: const Duration(milliseconds: 30),
    );
    addTearDown(session.close);
  });

  test('discovery and validation use the Coach tool registry', () async {
    expect(session.listTools().map((item) => item['name']), [
      'read',
      'write',
      'repforge_get_operation',
    ]);
    expect((await session.call('read', {}))['isError'], isTrue);
    expect(
      (await session.call('repforge_save_report', {
        'text': 'Private',
      }))['isError'],
      isTrue,
    );
    expect(read.runs, 0);
    expect(_data(await session.call('read', {'value': 'ok'})), {'value': 'ok'});
    expect(read.runs, 1);
  });

  test('a read logs its arguments and result once after execution', () async {
    final blocked = Completer<void>();
    read.waitToFinish = blocked.future;
    final reply = session.call('read', {'value': 'audit'});
    expect(events, isEmpty);
    blocked.complete();

    expect(_data(await reply), {'value': 'audit'});
    expect(events, ['read:Result']);
    expect(activityDetails.single, {
      'arguments': {'value': 'audit'},
      'result': {'value': 'audit'},
    });
  });

  test('write waits for a phone decision and can apply only once', () async {
    final result = _data(await session.call('write', {'value': 'plan'}));
    final id = result['operation_id']! as String;
    expect(result['status'], 'awaiting_approval');
    expect(write.runs, 0);
    expect(session.pendingApprovals.single.arguments, {'value': 'plan'});
    expect(
      _data(await session.call('write', {'value': 'plan'}))['operation_id'],
      id,
    );
    await Future.wait([
      session.decide(id, approve: true),
      session.decide(id, approve: true),
    ]);
    expect(session.pendingApprovals, isEmpty);
    expect(write.runs, 1);
    final status = _data(
      await session.call('repforge_get_operation', {'operation_id': id}),
    );
    expect(status['status'], 'applied');
    expect(status['result'], {'value': 'plan'});
    expect(
      events,
      containsAllInOrder([
        'write:Approval requested',
        'write:Approved',
        'write:Applied',
      ]),
    );
  });

  test('decline and disconnect leave writes unapplied', () async {
    await session.call('write', {'value': 'decline'});
    await session.decide(session.pendingApprovals.single.id, approve: false);
    await session.call('write', {'value': 'disconnect'});
    final id = session.pendingApprovals.single.id;
    session.close();
    await session.decide(id, approve: true);
    expect(write.runs, 0);
    expect(session.listTools(), isEmpty);
    expect(
      (await session.call('read', {'value': 'secret'}))['isError'],
      isTrue,
    );
    expect(events, containsAll(['write:Declined', 'write:Disconnected']));
  });

  test('a write already executing is audited after disconnect', () async {
    final blocked = Completer<void>();
    write.waitToFinish = blocked.future;
    await session.call('write', {'value': 'running'});
    final id = session.pendingApprovals.single.id;
    final decision = session.decide(id, approve: true);
    session.close();
    expect(write.runs, 1);
    expect(events, contains('write:Disconnected during apply'));
    expect(events, isNot(contains('write:Applied')));

    blocked.complete();
    await session.writesSettled;
    await decision;
    expect(events, contains('write:Applied'));
  });

  test('a stalled read returns a timeout error', () async {
    final blocked = Completer<void>();
    read.waitToFinish = blocked.future;
    final reply = await session.call('read', {'value': 'waiting'});
    expect(reply['isError'], isTrue);
    expect(_data(reply)['error'], contains('timed out'));
    expect(events, ['read:Failed']);
    expect(activityDetails.single['arguments'], {'value': 'waiting'});
    blocked.complete();
  });

  test(
    'a timed out write stays deduplicated and records its late result',
    () async {
      final blocked = Completer<void>();
      write.waitToFinish = blocked.future;
      const arguments = {'value': 'slow'};
      final proposal = _data(await session.call('write', arguments));
      final id = proposal['operation_id']! as String;
      await session.decide(id, approve: true);
      final status = _data(await session.call('write', arguments));
      expect(status['status'], 'outcome_pending');
      expect(status['operation_id'], id);
      expect(write.runs, 1);
      session.close();

      var settled = false;
      final shutdown = session.writesSettled.then((_) {
        settled = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(settled, isFalse);

      blocked.complete();
      await shutdown;
      expect(
        events,
        containsAllInOrder(['write:Outcome pending', 'write:Applied']),
      );
      expect(events, isNot(contains('write:Failed')));
    },
  );
}
