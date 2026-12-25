import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:repforge/genui/a2ui.dart';
import 'package:repforge/screens/ai_coach_screen.dart';
import 'package:repforge/screens/mcp/mcp_beta_screen.dart';
import 'package:repforge/services/mcp/mcp_activity.dart';

import '../test_utils/mock_storage_service.dart';
import '../test_utils/test_harness.dart';

class _Controller extends McpBetaController {
  @override
  final activity = McpActivityStore(MockStorageService());
  @override
  String? pairingCode;
  @override
  bool get isActive => pairingCode != null;
  @override
  List<McpApproval> pendingApprovals = [];
  @override
  bool survivesAppSwitch = true;
  final starts = <bool>[];
  final decisions = <(String, bool)>[];

  @override
  Future<void> start({required bool saveActivity}) async {
    starts.add(saveActivity);
    pairingCode = 'private code';
    notifyListeners();
  }

  void refuseBackground() {
    survivesAppSwitch = false;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    pairingCode = null;
    notifyListeners();
  }

  @override
  Future<void> decide(String approvalId, {required bool approve}) async {
    decisions.add((approvalId, approve));
    pendingApprovals = [];
    notifyListeners();
  }
}

Future<void> _mount(WidgetTester tester, _Controller controller) =>
    tester.pumpWidget(
      ChangeNotifierProvider<McpBetaController>.value(
        value: controller,
        child: const MaterialApp(home: McpBetaScreen()),
      ),
    );

void main() {
  testWidgets('pairing starts only after explicit consent', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _Controller();
    addTearDown(controller.dispose);
    await _mount(tester, controller);
    await tester.tap(find.text('Start pairing'));
    await tester.pumpAndSettle();
    expect(controller.starts, isEmpty);
    expect(find.textContaining('model provider'), findsOneWidget);
    await tester.ensureVisible(find.text('Save activity as a chat'));
    await tester.tap(find.text('Save activity as a chat'));
    await tester.tap(find.text('Allow and start'));
    await tester.pumpAndSettle();
    expect(controller.starts, [true]);
    expect(find.text('Copy pairing code'), findsOneWidget);
    await tester.tap(find.text('Stop pairing'));
    await tester.pumpAndSettle();
    expect(controller.isActive, isFalse);
  });

  testWidgets(
    'approvals show the tool payload and require an explicit decision',
    (tester) async {
      final controller = _Controller()
        ..pendingApprovals = [
          McpApproval(
            id: 'one',
            tool: 'create_routine',
            arguments: {'name': 'Pull day'},
          ),
        ];
      addTearDown(controller.dispose);
      await _mount(tester, controller);
      await tester.tap(find.text('Review change'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pull day'), findsOneWidget);
      expect(controller.decisions, isEmpty);
      await tester.tap(find.text('Decline change'));
      await tester.pumpAndSettle();
      expect(controller.decisions, [('one', false)]);
    },
  );

  testWidgets('says when switching apps would end the pairing', (tester) async {
    final controller = _Controller()..pairingCode = 'private code';
    addTearDown(controller.dispose);
    await _mount(tester, controller);
    expect(find.textContaining('Keep RepForge open'), findsNothing);
    controller.refuseBackground();
    await tester.pump();
    expect(find.textContaining('Keep RepForge open'), findsOneWidget);
  });

  testWidgets('an open step updates when its approval changes', (tester) async {
    final controller = _Controller();
    addTearDown(controller.dispose);
    final activity = controller.activity;
    final id = activity.beginSession();
    Future<void> record(String title) => activity.record(
      id,
      title: title,
      tool: 'create_routine',
      details: {'operation_id': 'op-1'},
    );
    await record('Approval requested');
    await _mount(tester, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.text('MCP activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create routine'));
    await tester.pumpAndSettle();
    Finder inSheet(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.textContaining(text),
    );
    expect(inSheet('Waiting for your approval'), findsOneWidget);
    await record('Approval expired');
    await tester.pumpAndSettle();
    expect(inSheet('Waiting for your approval'), findsNothing);
    expect(inSheet('Expired before review'), findsOneWidget);
  });

  testWidgets('an open step updates after its request is trimmed', (
    tester,
  ) async {
    final controller = _Controller();
    addTearDown(controller.dispose);
    final activity = controller.activity;
    final id = activity.beginSession();
    Future<void> record(String title) => activity.record(
      id,
      title: title,
      tool: 'create_routine',
      details: {'operation_id': 'op-1'},
    );
    await record('Approval requested');
    await _mount(tester, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.text('MCP activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create routine'));
    await tester.pumpAndSettle();

    for (var i = 0; i < 249; i++) {
      await activity.record(
        id,
        title: 'Result',
        tool: 'get_all_routines',
        details: const {},
      );
    }
    await record('Approval expired');
    await tester.pumpAndSettle();

    expect(activity.chats.single.messages, hasLength(250));
    Finder inSheet(String text) => find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.textContaining(text),
    );
    expect(inSheet('Waiting for your approval'), findsNothing);
    expect(inSheet('Expired before review'), findsOneWidget);
  });

  testWidgets('saved activity opens as a chat without a composer', (
    tester,
  ) async {
    final controller = _Controller();
    addTearDown(controller.dispose);
    await controller.activity.record(
      controller.activity.beginSession(),
      title: 'Result',
      tool: 'get_training_programs',
      details: {
        'arguments': <String, Object?>{},
        'result': {'name': 'Summer training'},
      },
    );
    await _mount(tester, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.text('MCP activity'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Summer training'), findsNothing);
    await tester.tap(find.text('Read your training programs'));
    await tester.pumpAndSettle();
    expect(find.text('name: Summer training'), findsOneWidget);
    expect(find.textContaining('{'), findsNothing);
    await tester.tap(find.text('Show raw data'));
    await tester.pumpAndSettle();
    expect(find.textContaining('{'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets(
    'AI Coach history opens live desktop reports without a Gemini key',
    (tester) async {
      await TestHarness.prepareTester(tester);
      final controller = _Controller();
      addTearDown(controller.dispose);
      final session = controller.activity.beginSession();

      await controller.activity.recordReport(session, text: 'Analysis');
      await tester.pumpWidget(
        ChangeNotifierProvider<McpBetaController>.value(
          value: controller,
          child: TestHarness.wrap(const AiCoachScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('API Key Required'), findsOneWidget);
      await tester.tap(find.byTooltip('Past conversations'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MCP activity'));
      await tester.pumpAndSettle();

      await controller.activity.recordReport(
        session,
        text: 'Latest report',
        dashboard: {
          'component': 'DynamicChart',
          'props': {
            'title': 'Pull-up progression',
            'labels': ['October', 'November'],
            'values': [7, 9],
          },
        },
      );
      await tester.pumpAndSettle();
      expect(find.text('Desktop AI · Read-only'), findsOneWidget);
      expect(find.text('Pull-up progression'), findsOneWidget);
      expect(find.byType(A2UiRenderer), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    },
  );
}
