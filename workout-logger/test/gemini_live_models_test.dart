// Opt in by setting GEMINI_API_KEY; spends a few free-tier requests per model.
@Timeout(Duration(minutes: 15))
library;

import 'dart:io';

import 'package:ai_orchestration/ai_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:repforge/services/ai/gemini_ai_service.dart';
import 'package:repforge/services/ai/gemini_model_catalog.dart';
import 'package:repforge/services/debug_log_buffer.dart';

void main() {
  final key = Platform.environment['GEMINI_API_KEY'] ?? '';
  final skip = key.isEmpty ? 'Set GEMINI_API_KEY to run' : null;
  http.Client client() => IOClient(HttpClient());

  GeminiAiService service(String model, String level) {
    final ai = GeminiAiService(modelClientFactory: client)
      ..init(key, model: model, thinkingLevel: level);
    addTearDown(ai.dispose);
    return ai;
  }

  test('discovery lists every preset', () async {
    final catalog = GeminiModelCatalog(client: client());
    addTearDown(catalog.close);
    final ids = (await catalog.discover(key)).map((m) => m.$1).toList();
    printLine('Discovered: ${ids.join(', ')}');
    expect(ids, containsAll(kGeminiModels.map((m) => m.$1)));
  }, skip: skip);

  for (final (id, _) in kGeminiModels) {
    group(id, skip: skip, () {
      // Spaces requests out to stay under free-tier per-minute limits.
      setUp(() => Future<void>.delayed(const Duration(seconds: 7)));

      for (final level in supportedThinkingLevels(id)) {
        test('replies with thinking level $level', () async {
          final reply = await service(id, level).generateInsight(
            'Follow the instruction exactly.',
            'Reply with the single word READY.',
          );
          expect(reply.toUpperCase(), contains('READY'));
        });
      }

      test('Coach runtime completes a tool call with search enabled', () async {
        final ai = service(id, 'low');
        final tool = _RecordTool();
        // Same time allowance the app gives Coach for its tool rounds.
        final runtime = AgentRuntime(
          store: MemoryCheckpointStore(),
          model: ai,
          limits: RunLimits(
            activeTimeout: Duration(minutes: ai.maxToolRounds * 10 + 1),
          ),
        );
        final handle = await runtime.start(
          workflow: chatWorkflow(
            id: 'live-model-check',
            modelId: id,
            systemPrompt: 'Always use app tools for workout data.',
            tools: ToolRegistry([tool]),
            authorize: (_, _) => ToolAuthorization.allow,
          ),
          threadId: newIdentifier(),
          input: {'text': 'What is my bench press record in kg?'},
        );
        final reply = StringBuffer();
        await for (final event in handle.events) {
          if (event.type == RunEventType.textDelta) {
            reply.write(event.data['text']);
          }
        }
        final result = await handle.done;
        printLine('$id search still enabled: ${ai.supportsWebGrounding}');
        DebugLogBuffer.instance.lines
            .where((line) => line.contains(id))
            .where((line) => RegExp('failed|unavailable').hasMatch(line))
            .forEach(printLine);
        expect(result.status, RunStatus.completed, reason: '${result.failure}');
        expect(tool.calls, greaterThan(0));
        expect(reply.toString(), contains('87.5'));
      }, timeout: const Timeout(Duration(minutes: 55)));

      test('returns structured JSON', () async {
        final value = await service(id, 'low').generateStructuredJson<int>(
          systemPrompt: 'Return only JSON shaped like {"sets": <integer>}.',
          userPrompt: 'Give me 4 sets.',
          fromJson: (json) => json['sets'] as int,
        );
        expect(value, 4);
      });
    });
  }
}

class _RecordTool implements AgentTool {
  int calls = 0;

  @override
  final definition = ToolDefinition(
    name: 'get_bench_press_record',
    description: 'Returns the personal record for the bench press.',
    arguments: ValueSchema.object(properties: {}),
  );

  @override
  ToolOutcome execute(ToolContext context) {
    calls++;
    return ToolSuccess({'weightKg': 87.5, 'reps': 3});
  }
}

// ignore: avoid_print
void printLine(String line) => print(line);
