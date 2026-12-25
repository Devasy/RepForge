import 'package:material_ui/material_ui.dart';

import '../../services/mcp/mcp_activity.dart';
import '../../theme/app_theme.dart';
import 'mcp_timeline.dart';

/// Opens what one step asked for and found.
Future<void> showMcpEventDetails(
  BuildContext context, {
  required McpTimelineEvent event,
  required McpActivityStore activity,
  required String chatId,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (context) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.6,
    maxChildSize: 0.95,
    builder: (_, controller) => ListenableBuilder(
      listenable: activity,
      builder: (_, _) {
        final current = _latest(activity, chatId, event);
        return ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.lg,
          ),
          children: [
            _SheetHeader(event: current),
            const SizedBox(height: AppSpacing.md),
            _Details(event: current),
          ],
        );
      },
    ),
  ),
);

/// Falls back to the opened step once its chat is deleted or trimmed.
McpTimelineEvent _latest(
  McpActivityStore activity,
  String chatId,
  McpTimelineEvent opened,
) {
  final chat = activity.chats.where((chat) => chat.id == chatId).firstOrNull;
  return buildMcpTimeline(chat?.messages ?? const [])
          .where((event) => event.id == opened.id)
          .firstOrNull ??
      opened;
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.event});

  final McpTimelineEvent event;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final time = MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(event.time.toLocal()));
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.close_rounded),
            ),
            Expanded(
              child: Text(
                event.headline,
                textAlign: TextAlign.center,
                style: text.titleMedium,
              ),
            ),
            const SizedBox(width: 48),
          ],
        ),
        Text(
          [if (event.summary.isNotEmpty) event.summary, time].join(' · '),
          textAlign: TextAlign.center,
          style: text.bodySmall?.copyWith(color: AppColors.textMuted),
        ),
      ],
    );
  }
}

class _Details extends StatefulWidget {
  const _Details({required this.event});

  final McpTimelineEvent event;

  @override
  State<_Details> createState() => _DetailsState();
}

class _DetailsState extends State<_Details> {
  bool _raw = false;

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Fields(title: 'Asked for', values: event.request),
        _Fields(title: 'Found', values: event.result),
        if (event.request.isEmpty && event.result.isEmpty)
          const Text('This entry was too long to summarize.'),
        if (event.raw.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _raw = !_raw),
              child: Text(_raw ? 'Hide raw data' : 'Show raw data'),
            ),
          ),
        if (_raw) SelectableText(event.raw.join('\n\n')),
      ],
    );
  }
}

class _Fields extends StatelessWidget {
  const _Fields({required this.title, required this.values});

  final String title;
  final Map<String, Object?> values;

  static const _maxItems = 5;

  @override
  Widget build(BuildContext context) {
    final fields = values.entries.where((e) => e.value != null).toList();
    if (fields.isEmpty) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: text.labelMedium?.copyWith(color: AppColors.textMuted),
          ),
          for (final field in fields) ...[
            const SizedBox(height: AppSpacing.xs),
            ..._field(field.key, field.value, text),
          ],
        ],
      ),
    );
  }

  Iterable<Widget> _field(String key, Object? value, TextTheme text) sync* {
    final label = key.replaceAll('_', ' ');
    if (value is! List) {
      yield Text('$label: ${_inline(value)}', style: text.bodyMedium);
      return;
    }
    yield Text('$label (${value.length})', style: text.bodyMedium);
    for (final item in value.take(_maxItems)) {
      yield Padding(
        padding: const EdgeInsets.only(left: AppSpacing.sm, top: AppSpacing.xs),
        child: Text(
          _inline(item),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: text.bodySmall?.copyWith(color: AppColors.textSoft),
        ),
      );
    }
    if (value.length > _maxItems) {
      yield Text(
        'and ${value.length - _maxItems} more',
        style: text.bodySmall?.copyWith(color: AppColors.textMuted),
      );
    }
  }

  static String _inline(Object? value) => switch (value) {
    final Map<Object?, Object?> map =>
      map.entries
          .where((e) => e.value != null)
          .map((e) => '${'${e.key}'.replaceAll('_', ' ')} ${_inline(e.value)}')
          .join(' · '),
    final List<Object?> list when list.any((v) => v is Map || v is List) =>
      '${list.length} items',
    final List<Object?> list => list.join(', '),
    true => 'yes',
    false => 'no',
    _ => '$value',
  };
}
