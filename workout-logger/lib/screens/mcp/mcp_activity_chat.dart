import 'package:material_ui/material_ui.dart';

import '../../models/models.dart';
import '../../services/mcp/mcp_activity.dart';
import '../../theme/app_theme.dart';
import '../widgets/rf_shell.dart';
import '../widgets/rf_dialogs.dart';
import 'mcp_timeline.dart';
import 'mcp_timeline_details.dart';
import 'mcp_timeline_tile.dart';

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
    final confirmed = await showRFConfirmDialog(
      context,
      title: 'Delete this activity chat?',
      content: 'This removes the saved chat and stops saving activity to it.',
      confirmText: 'Delete chat',
      isDanger: true,
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await activity.delete(chatId);
      if (context.mounted) Navigator.pop(context);
    } catch (_) {
      if (context.mounted) {
        context.showRFSnackBar(
          'Could not delete the activity chat.',
          type: RFSnackBarType.error,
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
      final events = buildMcpTimeline(chat?.messages ?? const <ChatMessage>[]);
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
                  itemCount: events.length,
                  itemBuilder: (_, index) => McpTimelineTile(
                    key: ValueKey(events[index].id),
                    event: events[index],
                    isLast: index == events.length - 1,
                    onOpen: () => showMcpEventDetails(
                      context,
                      event: events[index],
                      activity: activity,
                      chatId: chatId,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
