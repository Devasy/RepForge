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

  setUp(() {
    read = _Tool('read', ToolEffect.read);
    write = _Tool('write', ToolEffect.write);
    events = [];
    session = McpToolSession(
      registry: ToolRegistry([read, write]),
      onApprovalsChanged: () {},
      onActivity: (tool, title, _) => events.add('$tool:$title'),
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
    expect(read.runs, 0);
    expect(_data(await session.call('read', {'value': 'ok'})), {'value': 'ok'});
    expect(read.runs, 1);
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
}
