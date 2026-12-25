import 'dart:convert';

import '../../models/models.dart';
import '../widgets/agent_change_queue.dart';

enum McpEventState { done, failed, waiting, declined, info }

/// One readable step in a desktop session, folded from its stored messages.
class McpTimelineEvent {
  McpTimelineEvent({required this.id, required this.time, required this.tool});

  final String id;
  final DateTime time;
  final String tool;
  McpEventState state = McpEventState.info;
  String status = '';
  Map<String, Object?> request = const {};
  Map<String, Object?> result = const {};
  final raw = <String>[];

  /// Set for reports, which render as full content instead of a tool step.
  ChatMessage? report;

  bool get isWrite => agentChangeTitle(tool) != agentChangeTitle('');

  bool get hasDetails =>
      request.isNotEmpty || result.isNotEmpty || raw.isNotEmpty;

  String get headline {
    if (report != null) return 'Report';
    if (isWrite) return agentChangeTitle(tool);
    final exercise = request['exercise_name'] ?? result['exercise'];
    return switch (tool) {
      'Desktop AI' => status,
      'run_sql_query' => 'Searched your training data',
      'get_exercise_performance' => 'Checked ${exercise ?? 'an exercise'}',
      'get_workouts_in_range' => 'Looked through your workouts',
      'get_training_programs' => 'Read your training programs',
      'get_program_exercises' => 'Read the exercise list',
      'get_progress_overview' => 'Checked your overall progress',
      'get_muscle_group_volume' => 'Compared muscle volume',
      'get_logged_exercises' => 'Listed exercises you have logged',
      'get_routine_performance' =>
        'Checked ${request['routine_name'] ?? 'a routine'}',
      'get_personal_records' => 'Checked personal records',
      'get_goal_progress' => 'Checked your goals',
      'get_muscle_recovery' => 'Checked muscle recovery',
      'get_all_routines' => 'Read your routines',
      'get_health_metrics' => 'Read your sleep',
      'get_sleeping_hr_analytics' => 'Read your sleeping heart rate',
      'analyze_health_workout_correlation' => 'Compared sleep with training',
      _ => _sentence(tool),
    };
  }

  String get summary {
    if (state == McpEventState.failed) {
      return result['error']?.toString() ?? status;
    }
    if (isWrite) {
      final program = request['program'];
      final name =
          request['name'] ??
          request['routine_name'] ??
          request['exercise_name'] ??
          (program is Map ? program['name'] : null);
      return name == null ? status : '$name · $status';
    }
    if (tool == 'Desktop AI') return '';
    final count = _count();
    final start = result['start_date'];
    final end = result['end_date'];
    return [
      ?count,
      if (start != null && end != null) '$start to $end',
    ].join(' · ');
  }

  String? _count() {
    for (final (key, noun) in const [
      ('row_count', 'row'),
      ('session_count', 'workout'),
      ('record_count', 'night'),
      ('valid_nights_count', 'night'),
    ]) {
      final value = result[key];
      if (value is num) return _plural(value.toInt(), noun);
    }
    for (final entry in result.entries) {
      final value = entry.value;
      if (value is List && value.isNotEmpty) {
        return '${value.length} ${entry.key.replaceAll('_', ' ')}';
      }
    }
    return null;
  }
}

String _plural(int count, String noun) =>
    '$count $noun${count == 1 ? '' : 's'}';

String _sentence(String tool) {
  final words = tool.replaceAll('_', ' ').trim();
  return words.isEmpty
      ? 'Used a tool'
      : words[0].toUpperCase() + words.substring(1);
}

/// Folds stored messages into steps. Request and result entries share one step.
List<McpTimelineEvent> buildMcpTimeline(List<ChatMessage> messages) {
  final events = <McpTimelineEvent>[];
  final writes = <String, McpTimelineEvent>{};
  final reads = <String, McpTimelineEvent>{};
  final legacy = _legacyReads(messages);
  for (final message in messages) {
    final tool = message.toolCalls?.firstOrNull;
    if (tool == null) {
      events.add(
        McpTimelineEvent(id: message.id, time: message.timestamp, tool: '')
          ..report = message
          ..state = McpEventState.done,
      );
      continue;
    }
    final split = message.text.indexOf('\n');
    final title = split < 0 ? message.text : message.text.substring(0, split);
    final body = split < 0 ? '' : message.text.substring(split + 1);
    final details = _decode(body);
    final operation = message.operationId ?? details['operation_id'];

    var event = operation is String
        ? writes[operation]
        : reads[legacy[message.id]];
    if (event == null) {
      event = McpTimelineEvent(
        // Old messages are trimmed, so a change keeps its operation's ID.
        id: operation is String ? operation : message.id,
        time: message.timestamp,
        tool: tool,
      );
      events.add(event);
      if (operation is String) writes[operation] = event;
      if (title == 'Called') reads[message.id] = event;
    }
    _apply(event, title, body, details);
  }
  return events;
}

/// Older chats stored requests and results without a call ID.
/// Maps a result to its request only when no other read of that tool was open.
Map<String, String> _legacyReads(List<ChatMessage> messages) {
  final pairs = <String, String>{};
  final open = <String, List<String>>{};
  final unmatched = <String, int>{};
  for (final message in messages) {
    final tool = message.toolCalls?.firstOrNull;
    if (tool == null) continue;
    final title = message.text.split('\n').first;
    final waiting = open.putIfAbsent(tool, () => []);
    if (title == 'Called') {
      waiting.add(message.id);
    } else if (waiting.isNotEmpty && (title == 'Result' || title == 'Failed')) {
      if (waiting.length == 1) {
        pairs[message.id] = waiting.single;
        waiting.clear();
        continue;
      }
      final count = (unmatched[tool] ?? 0) + 1;
      unmatched[tool] = count == waiting.length ? 0 : count;
      if (count == waiting.length) waiting.clear();
    }
  }
  return pairs;
}

void _apply(
  McpTimelineEvent event,
  String title,
  String body,
  Map<String, Object?> details,
) {
  final (state, status) = switch (title) {
    'Result' || 'Completed' => (McpEventState.done, 'Done'),
    'Applied' => (McpEventState.done, 'Saved'),
    'Failed' => (McpEventState.failed, 'Did not work'),
    'Called' => (McpEventState.info, 'Asked'),
    'Approval requested' => (
      McpEventState.waiting,
      'Waiting for your approval',
    ),
    'Approved' => (McpEventState.waiting, 'Approved, saving'),
    'Outcome pending' => (McpEventState.waiting, 'Still saving'),
    'Declined' => (McpEventState.declined, 'You declined this'),
    'Approval expired' => (McpEventState.declined, 'Expired before review'),
    'Disconnected' => (McpEventState.declined, 'Disconnected before review'),
    'Disconnected during apply' => (
      McpEventState.waiting,
      'Disconnected while saving',
    ),
    'Pairing started' => (McpEventState.info, 'Computer connected'),
    _ => (McpEventState.info, title),
  };
  event
    ..state = state
    ..status = status;
  if (body.isNotEmpty && body != '{}') event.raw.add(body);
  if (title == 'Called') {
    event.request = details;
    return;
  }
  final request = details['arguments'];
  if (request is Map<String, Object?>) event.request = request;
  final result = details['result'];
  if (result is Map<String, Object?>) {
    event.result = result;
  } else if (request == null && !details.containsKey('operation_id')) {
    event.result = details;
  }
}

Map<String, Object?> _decode(String body) {
  try {
    final value = jsonDecode(body);
    return value is Map<String, Object?> ? value : const {};
  } on FormatException {
    // Long previews are cut off when stored, so they stay readable as raw data only.
    return const {};
  }
}
