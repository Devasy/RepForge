import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../services/mcp/mcp_activity.dart';
import '../../theme/app_theme.dart';
import '../widgets/agent_change_details.dart';
import '../widgets/agent_change_queue.dart';

class McpBetaScreen extends StatefulWidget {
  const McpBetaScreen({super.key});

  @override
  State<McpBetaScreen> createState() => _McpBetaScreenState();
}

class _McpBetaScreenState extends State<McpBetaScreen> {
  bool _busy = false;
  final _reviewing = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  Future<void> _loadHistory() async {
    try {
      await context.read<McpBetaController>().activity.load();
    } catch (_) {
      if (mounted) _showMessage('Could not load saved MCP activity.');
    }
  }

  Future<void> _start(McpBetaController controller) async {
    var saveActivity = false;
    final consent = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Allow desktop Coach access?'),
          scrollable: true,
          insetPadding: const EdgeInsets.all(AppSpacing.md),
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 520),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Anyone with the pairing code can use RepForge Coach tools. '
                'That includes the workout and connected health data the Coach can access. '
                'Your desktop assistant may send tool results to its model provider. '
                'Review proposed changes in RepForge before they are applied.',
              ),
              const SizedBox(height: AppSpacing.sm),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Save activity as a chat'),
                subtitle: const Text(
                  'Keep tool calls, decisions, and result previews in RepForge.',
                ),
                value: saveActivity,
                onChanged: (checked) =>
                    setDialogState(() => saveActivity = checked ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, saveActivity),
              child: const Text('Allow and start'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || consent == null) return;
    await _runConnectionAction(
      () => controller.start(saveActivity: consent),
      'Could not start pairing. Check local network permission and Wi-Fi.',
    );
  }

  Future<void> _runConnectionAction(
    Future<void> Function() action,
    String error,
  ) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) _showMessage(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String code) async {
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (mounted) _showMessage('Pairing code copied.');
    } catch (_) {
      if (mounted) _showMessage('Could not copy the pairing code.');
    }
  }

  Future<void> _review(
    McpBetaController controller,
    McpApproval approval,
  ) async {
    if (!_reviewing.add(approval.id)) return;
    try {
      final decision = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(agentChangeTitle(approval.tool)),
          scrollable: true,
          insetPadding: const EdgeInsets.all(AppSpacing.md),
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 520),
          content: AgentChangeDetails(
            tool: approval.tool,
            arguments: approval.arguments,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Decline change'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Approve change'),
            ),
          ],
        ),
      );
      if (decision != null) {
        await controller.decide(approval.id, approve: decision);
      }
    } catch (_) {
      if (mounted) _showMessage('Could not record this decision.');
    } finally {
      _reviewing.remove(approval.id);
    }
  }

  void _showMessage(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<McpBetaController>();
    final approvals = controller.pendingApprovals;
    return Scaffold(
      appBar: AppBar(title: const Text('Desktop AI access (beta)')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              _McpPairingSection(
                isActive: controller.isActive,
                code: controller.pairingCode,
                busy: _busy,
                onStart: () => _start(controller),
                onCopy: _copy,
                onStop: () => _runConnectionAction(
                  controller.stop,
                  'Could not stop pairing. Try again.',
                ),
              ),
              if (approvals.isNotEmpty)
                _McpApprovalsSection(
                  approvals: approvals,
                  onReview: (approval) => _review(controller, approval),
                ),
              _McpActivitySection(activity: controller.activity),
            ],
          ),
        ),
      ),
    );
  }
}

class _McpPairingSection extends StatelessWidget {
  const _McpPairingSection({
    required this.isActive,
    required this.code,
    required this.busy,
    required this.onStart,
    required this.onCopy,
    required this.onStop,
  });

  final bool isActive;
  final String? code;
  final bool busy;
  final VoidCallback onStart;
  final ValueChanged<String> onCopy;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Live pairing', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Use RepForge in Codex, Claude Code, or Antigravity through '
        'the desktop MCP companion. Keep RepForge open, the phone '
        'screen awake, and both devices on the same Wi-Fi network.',
      ),
      const SizedBox(height: AppSpacing.md),
      if (isActive) ...[
        const Text(
          'Pairing is active. Keep the code private. Stop pairing to '
          'disconnect the desktop and revoke its access.',
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            if (code != null)
              FilledButton.icon(
                onPressed: busy ? null : () => onCopy(code!),
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Copy pairing code'),
              ),
            OutlinedButton(
              onPressed: busy ? null : onStop,
              child: const Text('Stop pairing'),
            ),
          ],
        ),
        if (code != null)
          const Padding(
            padding: EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              'On your desktop, set REPFORGE_MCP_PAIRING to the '
              'copied code before starting the MCP client.',
            ),
          ),
      ] else
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: busy ? null : onStart,
            icon: const Icon(Icons.link),
            label: Text(busy ? 'Starting pairing…' : 'Start pairing'),
          ),
        ),
    ],
  );
}

class _McpApprovalsSection extends StatelessWidget {
  const _McpApprovalsSection({required this.approvals, required this.onReview});

  final List<McpApproval> approvals;
  final ValueChanged<McpApproval> onReview;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: AppSpacing.lg),
      Text('Changes to review', style: Theme.of(context).textTheme.titleLarge),
      for (final approval in approvals)
        ListTile(
          leading: const Icon(Icons.fact_check_outlined),
          contentPadding: EdgeInsets.zero,
          title: Text(agentChangeTitle(approval.tool)),
          trailing: TextButton(
            onPressed: () => onReview(approval),
            child: const Text('Review change'),
          ),
        ),
    ],
  );
}

class _McpActivitySection extends StatelessWidget {
  const _McpActivitySection({required this.activity});

  final McpActivityStore activity;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: AppSpacing.lg),
      Text(
        'Saved activity chats',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      ListenableBuilder(
        listenable: activity,
        builder: (context, _) {
          final chats = activity.chats;
          if (chats.isEmpty) {
            return const Padding(
              padding: EdgeInsets.only(top: AppSpacing.sm),
              child: Text('No saved MCP chats.'),
            );
          }
          return Column(
            children: [
              for (final chat in chats)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.chat_bubble_outline),
                  title: Text(chat.title),
                  subtitle: Text(_formatTimestamp(context, chat.createdAt)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          _McpActivityChat(activity: activity, chatId: chat.id),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class _McpActivityChat extends StatelessWidget {
  const _McpActivityChat({required this.activity, required this.chatId});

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
      final messages = chat?.messages ?? const <ChatMessage>[];
      return Scaffold(
        appBar: AppBar(
          title: Text(chat?.title ?? 'MCP activity'),
          actions: [
            if (chat != null)
              IconButton(
                tooltip: 'Delete activity chat',
                onPressed: () => _delete(context),
                icon: const Icon(Icons.delete_outline),
              ),
          ],
        ),
        body: ListView.builder(
          padding: const EdgeInsets.all(AppSpacing.md),
          itemCount: messages.length,
          itemBuilder: (context, index) {
            final message = messages[index];
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.toolCalls?.firstOrNull ?? 'Desktop tool',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(_formatTimestamp(context, message.timestamp)),
                    const SizedBox(height: AppSpacing.sm),
                    SelectableText(message.text),
                  ],
                ),
              ),
            );
          },
        ),
      );
    },
  );
}

String _formatTimestamp(BuildContext context, DateTime date) {
  final localization = MaterialLocalizations.of(context);
  final localDate = date.toLocal();
  final time = localization.formatTimeOfDay(TimeOfDay.fromDateTime(localDate));
  return '${localization.formatMediumDate(localDate)} · $time';
}
