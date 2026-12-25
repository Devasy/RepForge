import 'dart:async';
import 'dart:convert';

import 'package:ai_orchestration/ai_orchestration.dart';

const _statusTool = 'repforge_get_operation';
const _reportTool = 'repforge_save_report';

/// One authenticated desktop session. Only the phone can resolve its approvals.
class McpToolSession {
  final ToolRegistry registry;
  final void Function() onApprovalsChanged;
  final void Function(String tool, String title, JsonMap details) onActivity;
  final Duration approvalTimeout;
  final Duration toolTimeout;
  final void Function(String tool, String operationId, bool applied)?
  onLateWriteOutcome;
  final Future<bool> Function(String text, JsonMap? dashboard)? onSaveReport;
  final _sessionId = newIdentifier();
  final _cancellation = CancellationToken();
  final _operations = <String, _Operation>{};
  final _applying = <Future<void>>{};
  int _runningReads = 0;

  McpToolSession({
    required this.registry,
    required this.onApprovalsChanged,
    required this.onActivity,
    this.onLateWriteOutcome,
    this.onSaveReport,
    this.approvalTimeout = const Duration(minutes: 5),
    this.toolTimeout = const Duration(seconds: 15),
  });

  List<ToolCall> get pendingApprovals => [
    for (final operation in _operations.values)
      if (operation.status == _OperationStatus.awaitingApproval) operation.call,
  ];

  Future<void> get writesSettled => Future.wait(_applying.toList());

  List<JsonMap> listTools() {
    if (_cancellation.isCancelled) return [];
    return [
      for (final tool in registry.definitions)
        {
          'name': tool.name,
          'description': tool.effect == ToolEffect.write
              ? '${tool.description} RepForge requires approval on the phone. '
                    'Use repforge_get_operation to check the outcome after the user responds.'
              : tool.description,
          'inputSchema': _toJsonSchema(tool.arguments.definition),
          'annotations': {'readOnlyHint': tool.effect == ToolEffect.read},
        },
      {
        'name': _statusTool,
        'description':
            'Check a RepForge write by operation_id after the user '
            'responds on the phone. Only applied means the update was saved.',
        'inputSchema': {
          'type': 'object',
          'properties': {
            'operation_id': {'type': 'string'},
          },
          'required': ['operation_id'],
          'additionalProperties': false,
        },
        'annotations': {'readOnlyHint': true},
      },
      if (onSaveReport != null)
        {
          'name': _reportTool,
          'description':
              'Save your analysis in the paired phone’s read-only '
              'AI Coach history. Include your explanation in text and, when useful, '
              'a native GenUI dashboard built from real data. Only call when the user '
              'asks to save or show the report on their phone.',
          'inputSchema': {
            'type': 'object',
            'properties': {
              'text': {'type': 'string', 'minLength': 1, 'maxLength': 12000},
              'dashboard': {
                'type': 'object',
                'description':
                    'Optional GenUI {component, props}. Example: '
                    '{"component":"DynamicChart","props":{"title":"Pull-ups",'
                    '"type":"line","labels":["Week 1","Week 2"],"values":[7,9]}}. '
                    'Use GridContainer with props.children for several components.',
              },
            },
            'required': ['text'],
            'additionalProperties': false,
          },
          'annotations': {'readOnlyHint': false, 'destructiveHint': false},
        },
    ];
  }

  Future<JsonMap> call(String name, JsonMap arguments) async {
    if (_cancellation.isCancelled) return _error('This pairing has ended.');
    if (name == _reportTool) return _saveReport(arguments);
    if (name == _statusTool) {
      final operation = _operations[arguments['operation_id']];
      if (arguments.length != 1 || operation == null) {
        return _error('Operation not found in this pairing.');
      }
      return operation.response;
    }

    final AgentTool tool;
    final ToolCall call;
    try {
      tool = registry.require(name);
      call = ToolCall(id: newIdentifier(), name: name, arguments: arguments);
      tool.definition.arguments.validate(call.arguments);
    } on OrchestrationException catch (error) {
      return _error(error.message);
    } catch (_) {
      return _error('Invalid tool arguments.');
    }

    if (tool.definition.effect == ToolEffect.write) {
      return _requestApproval(tool, call);
    }
    if (_runningReads >= 8) {
      return _error('Earlier reads are still running. Try again shortly.');
    }
    _runningReads++;
    // Persist a single summary after executing the read. An activity write
    // at dispatch can contend with the same read's SQLite connection.
    final execution = _execute(tool, call).whenComplete(() => _runningReads--);
    final result = await execution.timeout(
      toolTimeout,
      onTimeout: () => {'error': 'RepForge tool timed out.'},
    );
    if (_cancellation.isCancelled) return _error('This pairing has ended.');
    onActivity(name, result['error'] == null ? 'Result' : 'Failed', {
      'arguments': call.arguments,
      'result': result,
    });
    return _response(result, isError: result['error'] != null);
  }

  Future<JsonMap> _saveReport(JsonMap arguments) async {
    final save = onSaveReport;
    if (save == null) return _error('This pairing is not saving a chat.');
    final text = arguments['text'];
    final dashboard = arguments['dashboard'];
    if (text is! String ||
        text.trim().isEmpty ||
        text.length > 12000 ||
        (arguments.containsKey('dashboard') && dashboard is! JsonMap) ||
        arguments.length != (arguments.containsKey('dashboard') ? 2 : 1)) {
      return _error('Provide report text and an optional GenUI dashboard.');
    }
    try {
      final saved = await save(text.trim(), dashboard as JsonMap?);
      return saved
          ? _response({'status': 'saved'})
          : _error('This pairing is no longer saving a chat.');
    } on FormatException catch (error) {
      return _error(error.message);
    } catch (_) {
      return _error('RepForge could not save the report.');
    }
  }

  JsonMap _requestApproval(AgentTool tool, ToolCall call) {
    for (final previous in _operations.values) {
      if (previous.call.name == call.name &&
          _sameWrite(previous.status) &&
          canonicalJson(previous.call.arguments) ==
              canonicalJson(call.arguments)) {
        return previous.response;
      }
    }
    if (_operations.length >= 64) {
      return _error(
        'This pairing reached its write limit. Start a new pairing.',
      );
    }
    if (pendingApprovals.length >= 4) {
      return _error(
        'Review the pending changes in RepForge before proposing more.',
      );
    }
    final operation = _Operation(tool, call);
    _operations[call.id] = operation;
    operation.timer = Timer(approvalTimeout, () {
      operation.status = _OperationStatus.expired;
      onActivity(call.name, 'Approval expired', {'operation_id': call.id});
      onApprovalsChanged();
    });
    onActivity(call.name, 'Approval requested', {
      'operation_id': call.id,
      'arguments': call.arguments,
    });
    onApprovalsChanged();
    return operation.response;
  }

  Future<void> decide(String id, {required bool approve}) async {
    final operation = _operations[id];
    if (_cancellation.isCancelled ||
        operation == null ||
        operation.status != _OperationStatus.awaitingApproval) {
      return;
    }
    final call = operation.call;
    operation.timer?.cancel();
    operation.status = approve
        ? _OperationStatus.applying
        : _OperationStatus.declined;
    onActivity(call.name, approve ? 'Approved' : 'Declined', {
      'operation_id': id,
    });
    onApprovalsChanged();
    if (!approve) return;

    final write = _apply(operation);
    _applying.add(write);
    write.whenComplete(() => _applying.remove(write)).ignore();
    await write.timeout(
      toolTimeout,
      onTimeout: () {
        operation.status = _OperationStatus.outcomePending;
        onActivity(call.name, 'Outcome pending', {'operation_id': id});
        if (!_cancellation.isCancelled) onApprovalsChanged();
      },
    );
  }

  Future<void> _apply(_Operation operation) async {
    final call = operation.call;
    final result = await _execute(operation.tool, call);
    final wasTimedOut = operation.status == _OperationStatus.outcomePending;
    final applied = result['error'] == null;
    operation.result = result;
    operation.status = applied
        ? _OperationStatus.applied
        : _OperationStatus.failed;
    if (wasTimedOut && onLateWriteOutcome != null) {
      onLateWriteOutcome!(call.name, call.id, applied);
    } else {
      onActivity(call.name, applied ? 'Applied' : 'Failed', {
        'operation_id': call.id,
        'result': result,
      });
    }
    if (!_cancellation.isCancelled) onApprovalsChanged();
  }

  Future<JsonMap> _execute(AgentTool tool, ToolCall call) async {
    try {
      _cancellation.check();
      final outcome = await tool.execute(
        ToolContext(
          threadId: _sessionId,
          runId: call.id,
          call: call,
          cancellation: _cancellation,
          deadline: DateTime.now().add(toolTimeout),
        ),
      );
      if (outcome is ToolSuccess) return outcome.data;
      return {'error': 'This tool could not complete from a desktop session.'};
    } catch (_) {
      return {'error': 'RepForge could not complete this tool call.'};
    }
  }

  void close() {
    if (_cancellation.isCancelled) return;
    final pending = pendingApprovals;
    _cancellation.cancel();
    for (final operation in _operations.values) {
      operation.timer?.cancel();
      if (operation.status == _OperationStatus.applying) {
        onActivity(operation.call.name, 'Disconnected during apply', {
          'operation_id': operation.call.id,
        });
      }
    }
    _operations.clear();
    for (final call in pending) {
      onActivity(call.name, 'Disconnected', {'operation_id': call.id});
    }
    if (pending.isNotEmpty) onApprovalsChanged();
  }
}

enum _OperationStatus {
  awaitingApproval,
  applying,
  outcomePending,
  applied,
  declined,
  expired,
  failed,
}

bool _sameWrite(_OperationStatus status) => switch (status) {
  _OperationStatus.awaitingApproval ||
  _OperationStatus.applying ||
  _OperationStatus.outcomePending ||
  _OperationStatus.applied => true,
  _ => false,
};

class _Operation {
  final AgentTool tool;
  final ToolCall call;
  _OperationStatus status = _OperationStatus.awaitingApproval;
  Timer? timer;
  JsonMap? result;

  _Operation(this.tool, this.call);

  JsonMap get response => _response({
    'operation_id': call.id,
    'status': switch (status) {
      _OperationStatus.awaitingApproval => 'awaiting_approval',
      _OperationStatus.outcomePending => 'outcome_pending',
      _ => status.name,
    },
    if (status == _OperationStatus.outcomePending) 'message': 'The result is still unknown. Check this operation again before requesting another write.',
    'result': ?result,
  }, isError: status == _OperationStatus.failed);
}

JsonMap _error(String message) => _response({'error': message}, isError: true);

JsonMap _response(JsonMap data, {bool isError = false}) => {
  'content': [
    {'type': 'text', 'text': jsonEncode(data)},
  ],
  'structuredContent': data,
  if (isError) 'isError': true,
};

// Coach schemas use OpenAPI's nullable annotation. MCP uses JSON Schema.
Object? _toJsonSchema(Object? value) {
  if (value is List<Object?>) return value.map(_toJsonSchema).toList();
  if (value is! JsonMap) return value;
  final nullable = value['nullable'] == true;
  return {
    for (final entry in value.entries)
      if (entry.key != 'nullable')
        entry.key: switch (entry.key) {
          'type' when nullable => [entry.value, 'null'],
          'enum' when nullable => [...(entry.value! as List<Object?>), null],
          'properties' => {
            for (final property in (entry.value! as JsonMap).entries)
              property.key: _toJsonSchema(property.value),
          },
          'items' => _toJsonSchema(entry.value),
          _ => entry.value,
        },
  };
}
