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

  Future<bool> sendsSearch(
    GeminiAiService Function(http.Client Function() factory) create, {
    List<ModelMessage> history = const [],
  }) async {
    late Map<String, dynamic> body;
    final ai = create(
      () => MockClient((incoming) async {
        body = jsonDecode(incoming.body) as Map<String, dynamic>;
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
    return jsonEncode(body['tools']).contains('googleSearch');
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

  test('a reply that already searched can still be retried', () async {
    final searched = ModelMessage(
      role: 'assistant',
      text: 'Earlier',
      providerData: {
        'gemini': {
          'parts': [
            {
              'toolCall': {'toolType': 'GOOGLE_SEARCH_WEB', 'id': 's1'},
            },
          ],
        },
      },
    );
    expect(await sendsSearch(withSearch(false), history: [searched]), isTrue);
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
