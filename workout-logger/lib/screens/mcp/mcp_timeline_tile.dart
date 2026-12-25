import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';

import '../../genui/a2ui.dart';
import '../../models/models.dart';
import '../../theme/app_theme.dart';
import 'mcp_timeline.dart';
import 'mcp_timeline_details.dart';

const _iconBox = 28.0;

/// One step on the session's line. Tapping a tool step opens its details.
class McpTimelineTile extends StatelessWidget {
  const McpTimelineTile({super.key, required this.event, required this.isLast});

  final McpTimelineEvent event;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final report = event.report;
    return InkWell(
      onTap: event.hasDetails
          ? () => showMcpEventDetails(context, event)
          : null,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Stack(
        children: [
          if (!isLast)
            Positioned(
              left: _iconBox / 2 - 0.5,
              top: _iconBox + AppSpacing.sm,
              bottom: 0,
              width: 1,
              child: ColoredBox(
                color: event.state == McpEventState.waiting
                    ? AppColors.warning
                    : AppColors.glassBorderStrong,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: SizedBox.square(
              dimension: _iconBox,
              child: _StepIcon(event: event),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(
              left: _iconBox + AppSpacing.lg,
              top: AppSpacing.xs,
              bottom: AppSpacing.lg,
            ),
            child: report == null
                ? _StepLabel(event: event)
                : _Report(message: report),
          ),
        ],
      ),
    );
  }
}

class _StepIcon extends StatelessWidget {
  const _StepIcon({required this.event});

  final McpTimelineEvent event;

  @override
  Widget build(BuildContext context) {
    if (event.report != null || event.tool == 'Desktop AI') {
      return const Center(
        child: Icon(Icons.circle, size: 12, color: AppColors.textMuted),
      );
    }
    final icon = event.isWrite
        ? Icons.edit_outlined
        : event.tool == 'run_sql_query'
        ? Icons.terminal_rounded
        : Icons.work_outline_rounded;
    return Icon(
      icon,
      size: 24,
      color: event.state == McpEventState.failed
          ? AppColors.error
          : AppColors.textPrimary,
    );
  }
}

class _StepLabel extends StatelessWidget {
  const _StepLabel({required this.event});

  final McpTimelineEvent event;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final isNote = event.tool == 'Desktop AI';
    // Successful lookups stay to one title. Changes and failures need their outcome.
    final showOutcome =
        event.summary.isNotEmpty &&
        (event.isWrite || event.state == McpEventState.failed);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.headline,
                style: text.bodyLarge?.copyWith(
                  color: isNote ? AppColors.textSoft : AppColors.textPrimary,
                  fontWeight: isNote ? FontWeight.w400 : FontWeight.w600,
                ),
              ),
              if (showOutcome)
                Text(
                  event.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: _outcomeColor),
                ),
            ],
          ),
        ),
        if (event.hasDetails)
          const Padding(
            padding: EdgeInsets.only(left: AppSpacing.sm),
            child: Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
            ),
          ),
      ],
    );
  }

  Color get _outcomeColor => switch (event.state) {
    McpEventState.failed => AppColors.error,
    McpEventState.waiting => AppColors.warning,
    McpEventState.done => AppColors.success,
    _ => AppColors.textSoft,
  };
}

class _Report extends StatelessWidget {
  const _Report({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final dashboard = message.dashboardJson;
    final node = dashboard == null
        ? null
        : A2UiParser(defaultA2UiRegistry).parse(dashboard);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SelectionArea(
          child: GptMarkdown(
            message.text,
            style: const TextStyle(fontSize: 14, height: 1.55),
            imageBuilder: (_, _, _, _) => const SizedBox.shrink(),
          ),
        ),
        if (node != null) ...[
          const SizedBox(height: AppSpacing.md),
          A2UiRenderer(node: node),
        ],
      ],
    );
  }
}
