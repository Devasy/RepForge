import 'dart:convert';

import 'package:ai_orchestration/ai_orchestration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:repforge/screens/widgets/profile_sections.dart';
import 'package:repforge/services/ai/gemini_ai_service.dart';
import 'package:repforge/services/settings_provider.dart';

import 'test_utils/mock_storage_service.dart';

void main() {
  test('web search is on by default and the choice survives reload', () async {
    final storage = MockStorageService();
    final settings = SettingsProvider(storage);
    await settings.init();
    expect(settings.webSearchEnabled, isTrue);
    await settings.setWebSearchEnabled(false);
    final restored = SettingsProvider(storage);
    await restored.init();
    expect(restored.webSearchEnabled, isFalse);
  });

  late Map<String, dynamic> lastBody;
  Future<bool> sendsSearch(
    GeminiAiService Function(http.Client Function() factory) create, {
    List<ModelMessage> history = const [],
  }) async {
    final ai = create(
      () => MockClient((incoming) async {
        lastBody = jsonDecode(incoming.body) as Map<String, dynamic>;
        return http.Response(
          'data: ${jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'ok'},
                  ],
                },
                'finishReason': 'STOP',
              },
            ],
          })}\n\n',
          200,
        );
      }),
    );
    addTearDown(ai.dispose);
    await ai
        .stream(
          ModelRequest(
            modelId: 'gemini-helium',
            systemPrompt: 'Test',
            messages: [
              ModelMessage(role: 'user', text: 'Hello'),
              ...history,
            ],
            tools: [],
          ),
          CancellationToken(),
        )
        .drain<void>();
    return jsonEncode(lastBody['tools']).contains('googleSearch');
  }

  GeminiAiService Function(http.Client Function()) withSearch(bool enabled) =>
      (factory) =>
          GeminiAiService(modelClientFactory: factory)
            ..init('key', model: 'gemini-helium', webSearchEnabled: enabled);

  test('requests include Google Search only while the setting is on', () async {
    expect(await sendsSearch(withSearch(true)), isTrue);
    expect(await sendsSearch(withSearch(false)), isFalse);
    final ai = GeminiAiService()..init('key', webSearchEnabled: false);
    addTearDown(ai.dispose);
    expect(ai.supportsWebGrounding, isFalse);
  });

  test('turning search off also applies to chats that searched', () async {
    final searched = ModelMessage(
      role: 'assistant',
      text: 'Earlier',
      providerData: {
        'gemini': {
          'parts': [
            {
              'toolCall': {'toolType': 'GOOGLE_SEARCH_WEB', 'id': 's1'},
            },
            {
              'toolResponse': {'toolType': 'GOOGLE_SEARCH_WEB', 'id': 's1'},
            },
            {'text': 'Earlier', 'thoughtSignature': 'signed'},
          ],
        },
      },
    );
    expect(await sendsSearch(withSearch(true), history: [searched]), isTrue);
    expect(jsonEncode(lastBody['contents']), contains('toolCall'));
    expect(await sendsSearch(withSearch(false), history: [searched]), isFalse);
    expect(jsonEncode(lastBody['contents']), isNot(contains('toolCall')));
    expect(jsonEncode(lastBody['contents']), isNot(contains('toolResponse')));
    expect(jsonEncode(lastBody['contents']), contains('signed'));
  });

  test('a provider switch does not redirect a running request', () async {
    final models = <String>[];
    late GeminiAiService ai;
    ai = GeminiAiService(
      modelClientFactory: () => MockClient((incoming) async {
        models.add(incoming.url.pathSegments.last.split(':').first);
        if (models.length == 1) {
          ai
            ..updateBackend(GeminiBackend.vertexExpress, 'vertex-key')
            ..updateModel('gemini-3.7-flash');
          return http.Response('{}', 404);
        }
        return http.Response(
          'data: {"candidates":[{"content":{"parts":[{"text":"ok"}]},'
          '"finishReason":"STOP"}]}\n\n',
          200,
        );
      }),
    )..init('key', model: 'gemini-helium', allowModelFallbacks: true);
    addTearDown(ai.dispose);
    await ai
        .stream(
          ModelRequest(
            modelId: 'gemini-helium',
            systemPrompt: 'Test',
            messages: [ModelMessage(role: 'user', text: 'Hello')],
            tools: [],
          ),
          CancellationToken(),
        )
        .drain<void>();
    expect(models, ['gemini-helium', 'gemini-4-hydrogen']);
    expect(ai.currentModel, 'gemini-3.7-flash');
  });

  testWidgets('the AI settings switch turns web search off', (tester) async {
    final settings = SettingsProvider(MockStorageService());
    await settings.init();
    final ai = GeminiAiService();
    addTearDown(settings.dispose);
    addTearDown(ai.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<GeminiAiService>.value(value: ai),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: AiSettingsSection()),
          ),
        ),
      ),
    );
    final toggle = find.widgetWithText(SwitchListTile, 'Web search in Coach');
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.webSearchEnabled, isFalse);
    expect(ai.webSearchEnabled, isFalse);
  });
}
