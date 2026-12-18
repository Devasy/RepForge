import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/services/ai/gemini_ai_service.dart';
import 'package:repforge/services/ai/gemini_model_catalog.dart';
import 'package:repforge/services/interfaces/web_grounding_support.dart';
import 'package:repforge/services/settings_provider.dart';

import 'test_utils/mock_storage_service.dart';

void main() {
  test('every AI Studio preset is known, offered and not retired', () {
    for (final (id, _) in kGeminiModels) {
      expect(GeminiChatModelName.parse(id)?.id, id);
      expect(GeminiChatModelName.parse('models/$id')?.id, id);
      expect(isOfferedOnAiStudio(id), isTrue, reason: id);
      expect(currentGeminiModel(id, GeminiBackend.aiStudio), id);
      expect(supportsGeminiWebGrounding(id), isTrue, reason: id);
    }
  });

  test('paid-only and malformed Gemini 4 names are rejected', () {
    for (final id in [
      'gemini-4-carbon',
      'gemini-4-neon',
      'gemini-4-live',
      'gemini-helium-tts',
      'models/models/gemini-helium',
    ]) {
      expect(GeminiChatModelName.parse(id), isNull, reason: id);
    }
  });

  test('Gemini 4 thinking levels', () {
    expect(supportedThinkingLevels('gemini-helium'), kThinkingLevels);
    expect(clampThinkingLevel('gemini-4-hydrogen', 'minimal'), 'low');
    expect(clampThinkingLevel('gemini-4-hydrogen', 'xhigh'), 'xhigh');
    expect(clampThinkingLevel('gemini-3.8-flash', 'xhigh'), 'high');
    expect(thinkingLevelLabel('xhigh'), 'Extra high');
  });

  for (final (retired, replacement) in [
    ('gemini-3.7-flash', 'gemini-3.8-flash'),
    ('gemini-3.5-flash', 'gemini-3.6-flash'),
    ('gemini-2.5-flash', 'gemini-3.5-flash-lite'),
  ]) {
    test('saved $retired moves to $replacement on AI Studio only', () async {
      final storage = MockStorageService();
      await storage.saveSetting('geminiModel', retired);
      await storage.saveSetting('vertexModel', retired);
      final settings = SettingsProvider(storage);
      await settings.init();
      expect(settings.geminiModel, replacement);
      await settings.setGeminiBackend(GeminiBackend.vertexExpress);
      expect(settings.geminiModel, retired);
      await settings.setGeminiBackend(GeminiBackend.aiStudio);
      expect(settings.geminiModel, replacement);
    });
  }

  test('a saved 2.5 Flash Lite is kept because it is still served', () async {
    final storage = MockStorageService();
    await storage.saveSetting('geminiModel', 'gemini-2.5-flash-lite');
    final settings = SettingsProvider(storage);
    await settings.init();
    expect(settings.geminiModel, 'gemini-2.5-flash-lite');
  });

  test('fallback walks each backend list and then stops', () {
    for (final backend in GeminiBackend.values) {
      final ids = geminiModelsFor(backend).map((m) => m.$1).toList();
      final walked = [ids.first];
      var next = getFallbackModel(ids.first, backend: backend);
      while (next != null) {
        walked.add(next);
        next = getFallbackModel(next, backend: backend);
      }
      expect(walked, ids);
    }
  });
}
