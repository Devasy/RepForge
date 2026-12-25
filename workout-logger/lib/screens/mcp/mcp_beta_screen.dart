import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/mcp/mcp_activity.dart';
import '../../theme/app_theme.dart';
import '../widgets/agent_change_details.dart';
import '../widgets/agent_change_queue.dart';
import 'mcp_activity_chat.dart';
import '../widgets/rf_shell.dart';
import '../widgets/rf_group.dart';
import '../widgets/rf_widgets.dart';
import '../widgets/rf_dialogs.dart';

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
                  'Read desktop reports, charts, and tool activity in AI Coach.',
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

  void _showMessage(String text) => context.showRFSnackBar(text);

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<McpBetaController>();
    final approvals = controller.pendingApprovals;
    return Scaffold(
      appBar: const RFAppBar(title: 'Desktop AI access (beta)'),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              _McpPairingSection(
                isActive: controller.isActive,
                survivesAppSwitch: controller.survivesAppSwitch,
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
    required this.survivesAppSwitch,
    required this.code,
    required this.busy,
    required this.onStart,
    required this.onCopy,
    required this.onStop,
  });

  final bool isActive;
  final bool survivesAppSwitch;
  final String? code;
  final bool busy;
  final VoidCallback onStart;
  final ValueChanged<String> onCopy;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const RFSectionHeader('Live pairing', bottomPad: false),
      const SizedBox(height: AppSpacing.sm),
      const Text(
        'Use RepForge in Codex, Claude Code, or Antigravity through '
        'the desktop MCP companion. Keep both devices on the same Wi-Fi '
        'network. You can usually switch apps while pairing is on. Swiping RepForge '
        'away or choosing Disconnect in the notification ends it.',
      ),
      const SizedBox(height: AppSpacing.md),
      if (isActive) ...[
        const Text(
          'Pairing is active. Keep the code private. Stop pairing to '
          'disconnect the desktop and revoke its access.',
        ),
        if (!survivesAppSwitch) ...[
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Keep RepForge open. Android did not allow this pairing to run in '
            'the background, so switching apps ends it.',
            style: TextStyle(color: AppColors.warning),
          ),
        ],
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
      const RFSectionHeader('Changes to review'),
      RFGroup(
        children: [
          for (final approval in approvals)
            RFListRow(
              icon: Icons.fact_check_outlined,
              title: agentChangeTitle(approval.tool),
              trailing: TextButton(
                onPressed: () => onReview(approval),
                child: const Text('Review change'),
              ),
            ),
        ],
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
      const RFSectionHeader('Saved activity chats'),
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
          return RFGroup(
            children: [
              for (final chat in chats)
                RFListRow(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: chat.title,
                  subtitle: _formatTimestamp(context, chat.createdAt),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          McpActivityChat(activity: activity, chatId: chat.id),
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

String _formatTimestamp(BuildContext context, DateTime date) {
  final localization = MaterialLocalizations.of(context);
  final localDate = date.toLocal();
  final time = localization.formatTimeOfDay(TimeOfDay.fromDateTime(localDate));
  return '${localization.formatMediumDate(localDate)} · $time';
}
