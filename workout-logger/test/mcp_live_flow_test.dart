import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/ai/coach_tool_service.dart';
import 'package:repforge/services/ai/orchestration/repforge_tools.dart';
import 'package:repforge/services/managers/pr_manager.dart';
import 'package:repforge/services/managers/program_manager.dart';
import 'package:repforge/services/mcp/mcp_activity.dart';
import 'package:repforge/services/mcp/mcp_beta_controller.dart';
import 'package:repforge/services/workout_provider.dart';

import 'test_utils/mock_ml_service.dart';
import 'test_utils/mock_storage_service.dart';
import 'test_utils/program_tool_fixture.dart';

class _RealHttpOverrides extends HttpOverrides {}

const _desktopSmoke = bool.fromEnvironment('REPFORGE_MCP_DESKTOP_SMOKE');

Future<InternetAddress> _address() async {
  if (!_desktopSmoke) return InternetAddress.loopbackIPv4;
  final networks = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return networks.expand((network) => network.addresses).firstWhere((address) {
    final bytes = address.rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  });
}

Future<Map<String, Object?>> _requestThroughCompanion(
  Uri code,
  Object? call,
) async {
  final result = await Process.run(
    'node',
    [
      '--input-type=module',
      '-e',
      '''
import { Client } from '@modelcontextprotocol/client';
import { StdioClientTransport } from '@modelcontextprotocol/client/stdio';
const client = new Client({ name: 'repforge-smoke', version: '1.0.0' });
await client.connect(new StdioClientTransport({
  command: process.execPath,
  args: ['index.mjs'],
  env: { ...process.env, REPFORGE_MCP_PAIRING: process.env.REPFORGE_MCP_PAIRING },
}));
try {
  const call = JSON.parse(process.argv[1]);
  const result = call ? await client.callTool(call) : await client.listTools();
  process.stdout.write(JSON.stringify(result));
} finally {
  await client.close();
}
''',
      jsonEncode(call),
    ],
    workingDirectory: '../tools/repforge-mcp',
    environment: {'REPFORGE_MCP_PAIRING': code.toString()},
  );
  expect(result.exitCode, 0, reason: 'Desktop companion: ${result.stderr}');
  return jsonDecode(result.stdout as String) as Map<String, Object?>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final cancelled in [true, false]) {
    test(
      'pairing startup error is ${cancelled ? 'quiet after stop' : 'reported for the active attempt'}',
      () async {
        final resolution = Completer<InternetAddress>();
        final storage = MockStorageService();
        final provider = WorkoutProvider(
          storage,
          mlService: MockMLService(),
          programManager: ProgramManager(storage),
        );
        addTearDown(provider.dispose);
        final controller = LiveMcpBetaController(
          CoachToolService(
            workoutProvider: provider,
            prManager: PRManager(storage),
          ),
          McpActivityStore(storage),
          resolveAddress: () => resolution.future,
        );
        addTearDown(controller.dispose);
        final attempt = controller.start(saveActivity: false);
        final expected = expectLater(
          attempt,
          cancelled ? completes : throwsStateError,
        );
        if (cancelled) await controller.stop();
        resolution.completeError(StateError('Address unavailable'));
        await expected;
        expect(controller.isActive, isFalse);
      },
    );
  }

  for (final serviceStarts in [true, false]) {
    test(
      serviceStarts
          ? 'pairing survives switching apps and stops from the notification'
          : 'pairing stops on switching apps without a background service',
      () async {
        const channel = MethodChannel('repforge/mcp_pairing');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return call.method == 'startBackground' ? serviceStarts : null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final storage = MockStorageService();
        final provider = WorkoutProvider(
          storage,
          mlService: MockMLService(),
          programManager: ProgramManager(storage),
        );
        addTearDown(provider.dispose);
        final controller = LiveMcpBetaController(
          CoachToolService(
            workoutProvider: provider,
            prManager: PRManager(storage),
          ),
          McpActivityStore(storage),
          resolveAddress: () async => InternetAddress.loopbackIPv4,
        );
        addTearDown(controller.dispose);
        await controller.start(saveActivity: false);

        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
        await pumpEventQueue();
        expect(controller.isActive, serviceStarts);
        expect(calls.contains('setKeepScreenOn'), !serviceStarts);
        if (!serviceStarts) return;

        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('disconnect')),
          (_) {},
        );
        await pumpEventQueue();
        expect(controller.isActive, isFalse);
        expect(calls, contains('stopBackground'));
      },
    );
  }

  for (final serviceStarts in [true, false]) {
    test(
      'leaving during startup ${serviceStarts ? 'keeps' : 'ends'} the pairing',
      () async {
        const channel = MethodChannel('repforge/mcp_pairing');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final serviceResult = Completer<bool>();
        messenger.setMockMethodCallHandler(
          channel,
          (call) async =>
              call.method == 'startBackground' ? serviceResult.future : null,
        );
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final storage = MockStorageService();
        final provider = WorkoutProvider(
          storage,
          mlService: MockMLService(),
          programManager: ProgramManager(storage),
        );
        addTearDown(provider.dispose);
        final controller = LiveMcpBetaController(
          CoachToolService(
            workoutProvider: provider,
            prManager: PRManager(storage),
          ),
          McpActivityStore(storage),
          resolveAddress: () async => InternetAddress.loopbackIPv4,
        );
        addTearDown(controller.dispose);
        final active = Completer<void>();
        controller.addListener(() {
          if (controller.isActive && !active.isCompleted) active.complete();
        });
        final start = controller.start(saveActivity: false);
        await active.future;

        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
        await pumpEventQueue();
        expect(controller.isActive, isTrue);

        serviceResult.complete(serviceStarts);
        await start;
        expect(controller.isActive, serviceStarts);
      },
    );
  }

  test(
    'live pairing runs Coach reads and approved writes and saves activity',
    () async {
      final storage = MockStorageService();
      await storage.saveTrainingProgram(
        TrainingProgram.fromJson({
          ...programToolFixture(),
          'id': 'existing',
          'phases': [],
        }),
      );
      final provider = WorkoutProvider(
        storage,
        mlService: MockMLService(),
        programManager: ProgramManager(storage),
      );
      await provider.init();
      addTearDown(provider.dispose);
      final coach = CoachToolService(
        workoutProvider: provider,
        prManager: PRManager(storage),
      );
      final controller = LiveMcpBetaController(
        coach,
        McpActivityStore(storage),
        resolveAddress: _address,
      );
      addTearDown(controller.dispose);
      await controller.start(saveActivity: true);

      final code = Uri.parse(controller.pairingCode!);
      final client =
          HttpOverrides.runWithHttpOverrides(
              () =>
                  HttpClient(context: SecurityContext(withTrustedRoots: false)),
              _RealHttpOverrides(),
            )
            ..findProxy = ((_) => 'DIRECT')
            ..badCertificateCallback = (certificate, _, _) =>
                sha256.convert(certificate.der).toString() ==
                code.queryParameters['fingerprint'];
      addTearDown(() => client.close(force: true));

      Future<Map<String, Object?>> request(String path, {Object? body}) async {
        if (_desktopSmoke) return _requestThroughCompanion(code, body);
        final address = Uri(
          scheme: 'https',
          host: code.host,
          port: code.port,
          path: path,
        );
        final request = body == null
            ? await client.getUrl(address)
            : await client.postUrl(address);
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${code.queryParameters['token']}',
        );
        if (body != null) {
          final bytes = utf8.encode(jsonEncode(body));
          request.headers.contentType = ContentType.json;
          request.contentLength = bytes.length;
          request.add(bytes);
        }
        final response = await request.close();
        expect(response.statusCode, 200);
        return jsonDecode(await response.transform(utf8.decoder).join())
            as Map<String, Object?>;
      }

      Future<Map<String, Object?>> call(
        String name,
        Map<String, Object?> args,
      ) async =>
          (await request(
                '/v1/call',
                body: {'name': name, 'arguments': args},
              ))['structuredContent']!
              as Map<String, Object?>;

      final tools = (await request('/v1/tools'))['tools']! as List;
      expect(tools.map((tool) => (tool as Map)['name']), [
        ...repforgeTools(
          coach,
          optimizer: false,
        ).definitions.map((tool) => tool.name),
        'repforge_get_operation',
        'repforge_save_report',
      ]);

      final current = await call('get_training_programs', {
        'program_id': 'existing',
      });
      final proposal = await call('update_training_program', {
        'program_id': 'existing',
        'expected_revision': current['revision'],
        'program': programToolFixture()..['name'] = 'Updated from desktop',
      });
      expect(proposal['status'], 'awaiting_approval');
      expect(
        provider.programManager.programs.single.name,
        'Two week strength plan',
      );

      final id = controller.pendingApprovals.single.id;
      await controller.decide(id, approve: true);
      final status = await call('repforge_get_operation', {'operation_id': id});
      expect(status['status'], 'applied');
      expect(
        provider.programManager.programs.single.name,
        'Updated from desktop',
      );

      final invalid = await call('repforge_save_report', {
        'text': 'Invalid report',
        'dashboard': {'component': 'Unsupported'},
      });
      expect(invalid['error'], contains('GenUI dashboard'));
      final reportArgs = {
        'text': 'Pull-up progress. ${code.queryParameters['token']!}',
        'dashboard': {
          'component': 'DynamicChart',
          'props': {
            'title': 'Strict pull-ups',
            'labels': ['October', 'November'],
            'values': [7, 9],
          },
        },
      };
      final report = await call('repforge_save_report', reportArgs);
      expect(report['status'], 'saved');
      expect(await call('repforge_save_report', reportArgs), report);
      expect(controller.pendingApprovals, isEmpty);

      await controller.stop();
      expect(controller.pairingCode, isNull);
      await controller.activity.load();
      final chat = controller.activity.chats.single;
      expect(chat.kind, McpActivityStore.kind);
      expect(
        chat.messages.where((message) => message.dashboardJson != null),
        hasLength(1),
      );
      final savedReport = Conversation.fromJson(chat.toJson()).messages.last;
      expect(savedReport.text, 'Pull-up progress. [Private]');
      expect(
        savedReport.toJson()['dashboardJson'],
        contains('Strict pull-ups'),
      );
      expect(
        chat.messages.map((message) => message.text).join(),
        contains('Applied'),
      );
      expect(
        jsonEncode(chat.toJson()),
        isNot(contains(code.queryParameters['token']!)),
      );
    },
  );
}
