import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:material_ui/material_ui.dart';

import '../../genui/a2ui.dart';
import '../../models/models.dart';
import '../../services/mcp/mcp_activity.dart';
import '../../theme/app_theme.dart';
import '../widgets/rf_shell.dart';

/// An AI Coach conversation fed by a paired desktop assistant.
class McpActivityChat extends StatelessWidget {
  const McpActivityChat({
    super.key,
    required this.activity,
    required this.chatId,
  });

  final McpActivityStore activity;
  final String chatId;

  Future<void> _delete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this activity chat?'),
        content: const Text(
          'This removes the saved chat and stops saving activity to it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete chat'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await activity.delete(chatId);
      if (context.mounted) Navigator.pop(context);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not delete the activity chat.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: activity,
    builder: (context, _) {
      final chat = activity.chats
          .where((chat) => chat.id == chatId)
          .firstOrNull;
      final groups = <List<ChatMessage>>[];
      for (final message in chat?.messages ?? const <ChatMessage>[]) {
        if (message.toolCalls?.isNotEmpty == true &&
            groups.isNotEmpty &&
            groups.last.last.toolCalls?.isNotEmpty == true) {
          groups.last.add(message);
        } else {
          groups.add([message]);
        }
      }
      return Scaffold(
        body: Column(
          children: [
            RFScreenHeader(
              title: chat?.title ?? 'MCP activity',
              subtitle: 'Desktop AI · Read-only',
              badgeIcon: Icons.computer_rounded,
              onBack: () => Navigator.pop(context),
              actions: [
                if (chat != null)
                  IconButton(
                    tooltip: 'Delete activity chat',
                    onPressed: () => _delete(context),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ),
            Expanded(
              child: SafeArea(
                top: false,
                child: ListView.builder(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  itemCount: groups.length,
                  itemBuilder: (_, index) {
                    final group = groups[index];
                    final message = group.first;
                    if (group.length > 1) {
                      return ExpansionTile(
                        key: ValueKey(message.id),
                        leading: const Icon(Icons.build_outlined),
                        title: Text('Tool activity (${group.length})'),
                        children: [
                          for (final event in group)
                            _ToolActivity(
                              message: event,
                              tool: event.toolCalls!.first,
                            ),
                        ],
                      );
                    }
                    final tool = message.toolCalls?.firstOrNull;
                    return tool == null
                        ? _Report(message: message)
                        : _ToolActivity(message: message, tool: tool);
                  },
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Column(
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
      ),
    );
  }
}

class _ToolActivity extends StatelessWidget {
  const _ToolActivity({required this.message, required this.tool});

  final ChatMessage message;
  final String tool;

  @override
  Widget build(BuildContext context) {
    final separator = message.text.indexOf('\n');
    final title = separator == -1
        ? message.text
        : message.text.substring(0, separator);
    final toolLabel = tool.replaceAll('_', ' ');
    if (separator == -1) {
      return ListTile(title: Text(title), subtitle: Text(toolLabel));
    }
    return ExpansionTile(
      key: ValueKey(message.id),
      title: Text(title),
      subtitle: Text(toolLabel),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      childrenPadding: const EdgeInsets.all(AppSpacing.md),
      children: [SelectableText(message.text.substring(separator + 1))],
    );
  }
}
