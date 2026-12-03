import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../models/models.dart';
import '../interfaces/storage_service_interface.dart';

abstract class McpBetaController extends ChangeNotifier {
  String? get pairingCode;
  bool get isActive;
  List<McpApproval> get pendingApprovals;
  McpActivityStore get activity;

  Future<void> start({required bool saveActivity});
  Future<void> stop();
  Future<void> decide(String approvalId, {required bool approve});
}

class McpApproval {
  McpApproval({
    required this.id,
    required this.tool,
    required Map<String, Object?> arguments,
  }) : arguments = Map.unmodifiable(arguments);

  final String id;
  final String tool;
  final Map<String, Object?> arguments;
}

/// Stores opted-in desktop tool activity using RepForge's local chat storage.
class McpActivityStore extends ChangeNotifier {
  McpActivityStore(this._storage);

  static const kind = 'mcp';
  static const _maxMessages = 250;
  static const _maxPreview = 12000;
  static final _pairingUri = RegExp(r'repforge-mcp://[^\s<>"\x27]+');
  static final _bearer = RegExp(
    r'\bBearer\s+[\w.~+/-]+=*',
    caseSensitive: false,
  );
  static final _credentialKey = RegExp(
    r'^(authorization|bearer|token|access.?token|refresh.?token|secret|password|api.?key|pairing.?code|fingerprint)$',
    caseSensitive: false,
  );

  final IStorageService _storage;
  final _sessions = <String, List<String>>{};
  final _chats = <String, Conversation>{};
  Future<void> _writes = Future.value();
  bool _disposed = false;

  List<Conversation> get chats =>
      _chats.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Future<void> load() => _serialize(() async {
    final saved = await _storage.getAllConversations();
    _chats
      ..clear()
      ..addEntries(
        saved
            .where((chat) => chat.kind == kind)
            .map((chat) => MapEntry(chat.id, chat)),
      );
    _changed();
  });

  String beginSession({Iterable<String> secrets = const []}) {
    final id = const Uuid().v4();
    _sessions[id] = secrets.where((secret) => secret.isNotEmpty).toList();
    return id;
  }

  Future<void> endSession(String id) => _serialize(() {
    _sessions.remove(id);
  });

  Future<void> record(
    String sessionId, {
    required String title,
    required String tool,
    Object? details,
  }) => _record(sessionId, title: title, tool: tool, details: details);

  Future<void> recordLateWriteOutcome(
    String sessionId, {
    required String tool,
    required String operationId,
    required bool applied,
  }) => _record(
    sessionId,
    title: applied ? 'Applied' : 'Failed',
    tool: tool,
    details: {'operation_id': operationId},
    allowClosed: true,
  );

  Future<void> _record(
    String sessionId, {
    required String title,
    required String tool,
    Object? details,
    bool allowClosed = false,
  }) => _serialize(() async {
    final secrets = _sessions[sessionId];
    final existing = _chats[sessionId];
    if (_disposed || (secrets == null && (!allowClosed || existing == null))) {
      return;
    }
    final now = DateTime.now();
    final current =
        existing ??
        Conversation(
          id: sessionId,
          kind: kind,
          title: 'MCP activity',
          createdAt: now,
        );
    final safeTitle = _redact(title, secrets ?? const []);
    final preview = details == null
        ? ''
        : const JsonEncoder.withIndent('  ')
              .convert(_safeValue(details, secrets ?? const []));
    final message = ChatMessage(
      role: 'model',
      text: preview.isEmpty
          ? safeTitle
          : '$safeTitle\n${_limit(preview, _maxPreview)}',
      toolCalls: [_redact(tool, secrets ?? const [])],
      timestamp: now,
    );
    final updated = current.copyWith(
      updatedAt: now,
      messages: [
        ...current.messages.reversed.take(_maxMessages - 1).toList().reversed,
        message,
      ],
    );
    await _storage.saveConversation(updated);
    _chats[sessionId] = updated;
    _changed();
  });

  Future<void> delete(String sessionId) => _serialize(() async {
    if (!_chats.containsKey(sessionId)) return;
    await _storage.deleteConversation(sessionId);
    _sessions.remove(sessionId);
    _chats.remove(sessionId);
    _changed();
  });

  Future<void> _serialize(FutureOr<void> Function() operation) {
    final next = _writes.then((_) => operation());
    _writes = next.then<void>(
      (_) => null,
      onError: (Object _, StackTrace _) => null,
    );
    return next;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  static Object? _safeValue(
    Object? value,
    List<String> secrets, [
    int depth = 0,
  ]) {
    if (depth >= 8) return '[Nested data omitted]';
    return switch (value) {
      final String text => _limit(_redact(text, secrets), 2000),
      final num number => number.isFinite ? number : null,
      bool() || null => value,
      final Map<Object?, Object?> map => {
        for (final entry in map.entries.take(30))
          if (entry.key is String)
            _limit(
              _redact(entry.key! as String, secrets),
              120,
            ): _credentialKey.hasMatch(entry.key! as String)
                ? '[Private]'
                : _safeValue(entry.value, secrets, depth + 1),
        if (map.length > 30) '…': 'Additional fields omitted',
      },
      final List<Object?> list => [
        for (final item in list.take(30)) _safeValue(item, secrets, depth + 1),
        if (list.length > 30) '[Additional items omitted]',
      ],
      _ => '[Data omitted]',
    };
  }

  static String _redact(String text, List<String> secrets) {
    var redacted = text
        .replaceAll(_pairingUri, '[Private pairing code]')
        .replaceAll(_bearer, 'Bearer [Private]');
    for (final secret in secrets) {
      redacted = redacted.replaceAll(secret, '[Private]');
    }
    return redacted;
  }

  static String _limit(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max)}…';

  @override
  void dispose() {
    _disposed = true;
    _sessions.clear();
    super.dispose();
  }
}
