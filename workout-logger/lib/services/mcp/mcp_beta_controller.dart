import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../ai/coach_tool_service.dart';
import '../ai/orchestration/repforge_tools.dart';
import 'mcp_activity.dart';
import 'mcp_background.dart';
import 'mcp_pairing_server.dart';
import 'mcp_tool_session.dart';

/// The phone owns the tool registry and the decision to execute writes.
class LiveMcpBetaController extends McpBetaController
    with WidgetsBindingObserver {
  final CoachToolService _coach;
  final Future<InternetAddress> Function()? resolveAddress;
  final McpBackground _background;
  @override
  final McpActivityStore activity;
  McpPairingServer? _server;
  McpToolSession? _session;
  Future<void>? _finishActivity;
  String? _activitySession;
  Uri? _pairing;
  bool _disposed = false;
  bool _survivesBackground = false;
  bool _enteringBackground = false;
  bool _pausedWhileEntering = false;
  int _notifiedPending = 0;

  LiveMcpBetaController(
    this._coach,
    this.activity, {
    this.resolveAddress,
    McpBackground? background,
  }) : _background = background ?? McpBackground() {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  String? get pairingCode => _pairing?.toString();

  @override
  bool get isActive => _pairing != null;

  @override
  bool get survivesAppSwitch => _survivesBackground || _enteringBackground;

  @override
  List<McpApproval> get pendingApprovals => [
    for (final call in _session?.pendingApprovals ?? [])
      McpApproval(id: call.id, tool: call.name, arguments: call.arguments),
  ];

  @override
  Future<void> start({required bool saveActivity}) async {
    if (_disposed || _server != null) return;
    String? activityId;
    final session = McpToolSession(
      registry: repforgeTools(_coach, optimizer: false),
      onApprovalsChanged: _approvalsChanged,
      onSaveReport: saveActivity
          ? (text, dashboard) async {
              final id = activityId;
              return id != null &&
                  await activity.recordReport(
                    id,
                    text: text,
                    dashboard: dashboard,
                  );
            }
          : null,
      onActivity: (tool, title, details) {
        final id = activityId;
        if (id != null) unawaited(_saveActivity(id, tool, title, details));
      },
      onLateWriteOutcome: (tool, operationId, applied) {
        final id = activityId;
        if (id != null) {
          activity
              .recordLateWriteOutcome(
                id,
                tool: tool,
                operationId: operationId,
                applied: applied,
              )
              .onError((Object _, StackTrace _) {
                debugPrint('RepForge could not save a late MCP write outcome.');
              });
        }
      },
    );
    late final McpPairingServer server;
    server = McpPairingServer(
      listTools: session.listTools,
      callTool: session.call,
      onStopped: () => _endSession(server),
      resolveAddress: resolveAddress,
    );
    _session = session;
    _server = server;
    try {
      final pairing = await server.start();
      if (!identical(_server, server)) return;
      if (saveActivity) {
        _activitySession = activityId = activity.beginSession(
          secrets: [pairing.queryParameters['token']!],
        );
        unawaited(
          _saveActivity(activityId, 'Desktop AI', 'Pairing started', const {}),
        );
      }
      _pairing = pairing;
      _enteringBackground = true;
      _changed();
      await _enterBackgroundMode(server);
    } catch (_) {
      if (!identical(_server, server)) return;
      await server.stop();
      _endSession(server);
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    final server = _server;
    if (server == null) return;
    _endSession(server);
    await server.stop();
  }

  void _endSession(McpPairingServer server) {
    if (!identical(_server, server)) return;
    _pairing = null;
    _server = null;
    final session = _session;
    _session = null;
    session?.close();
    _survivesBackground = false;
    _enteringBackground = _pausedWhileEntering = false;
    _notifiedPending = 0;
    unawaited(_background.stop());
    final activitySession = _activitySession;
    _activitySession = null;
    if (session != null && activitySession != null) {
      final finish = Future.wait([?_finishActivity, session.writesSettled])
          .then((_) => activity.endSession(activitySession));
      _finishActivity = finish;
    }
    _changed();
  }

  @override
  Future<void> decide(String approvalId, {required bool approve}) async {
    await _session?.decide(approvalId, approve: approve);
  }

  Future<void> _saveActivity(
    String id,
    String tool,
    String title,
    Map<String, Object?> details,
  ) async {
    try {
      await activity.record(id, title: title, tool: tool, details: details);
    } catch (_) {
      // Optional chat persistence cannot change the outcome of a tool call.
    }
  }

  Future<void> _enterBackgroundMode(McpPairingServer server) async {
    final survives = await _background.start(
      onDisconnect: () => unawaited(stop()),
    );
    if (identical(_server, server)) {
      final leftMeanwhile = _pausedWhileEntering;
      _enteringBackground = _pausedWhileEntering = false;
      _survivesBackground = survives;
      if (leftMeanwhile && !survives) await stop();
      _changed();
    } else if (_server == null) {
      await _background.stop();
    }
  }

  void _approvalsChanged() {
    final count = pendingApprovals.length;
    if (count != _notifiedPending) {
      _notifiedPending = count;
      unawaited(_background.showPending(count));
    }
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_enteringBackground && state != AppLifecycleState.detached) {
      // Decide once the service has started or been refused.
      if (state == AppLifecycleState.paused) _pausedWhileEntering = true;
      if (state == AppLifecycleState.resumed) _pausedWhileEntering = false;
      return;
    }
    final suspended = state == AppLifecycleState.paused && !_survivesBackground;
    if (suspended || state == AppLifecycleState.detached) {
      unawaited(stop());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(stop());
    final finish = _finishActivity;
    if (finish == null) {
      activity.dispose();
    } else {
      unawaited(finish.whenComplete(activity.dispose));
    }
    super.dispose();
  }
}
