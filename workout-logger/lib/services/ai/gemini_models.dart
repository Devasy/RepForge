import 'package:ai_orchestration_gemini/ai_orchestration_gemini.dart'
    show GeminiBackend;

// Free-tier AI Studio chat models, newest first; also the fallback order.
const kGeminiModels = [
  ('gemini-helium', 'Gemini Helium'),
  ('gemini-4-hydrogen', 'Gemini 4 Hydrogen'),
  ('gemini-3.8-flash', 'Gemini 3.8 Flash'),
  ('gemini-3.6-flash', 'Gemini 3.6 Flash'),
  ('gemini-3.5-flash-lite', 'Gemini 3.5 Flash Lite'),
  ('gemini-3.1-flash-lite', 'Gemini 3.1 Flash Lite'),
];

// Vertex AI Express has its own model lifecycle, separate from AI Studio.
const kVertexGeminiModels = [
  ('gemini-3.8-flash', 'Gemini 3.8 Flash'),
  ('gemini-3.7-flash', 'Gemini 3.7 Flash'),
  ('gemini-3.6-flash', 'Gemini 3.6 Flash'),
  ('gemini-3.5-flash', 'Gemini 3.5 Flash'),
  ('gemini-3.5-flash-lite', 'Gemini 3.5 Flash Lite'),
  ('gemini-3.1-flash-lite', 'Gemini 3.1 Flash Lite'),
  ('gemini-2.5-flash', 'Gemini 2.5 Flash'),
  ('gemini-2.5-flash-lite', 'Gemini 2.5 Flash Lite'),
];

// Replacements Google lists at aistudio.google.com/docs/deprecations.
const _retiredStudioModels = {
  'gemini-3.7-flash': 'gemini-3.8-flash',
  'gemini-3.5-flash': 'gemini-3.6-flash',
  'gemini-2.5-flash': 'gemini-3.5-flash-lite',
};

const kDefaultGeminiModel = 'gemini-3.6-flash';

// Ordered fastest/cheapest to most thorough, as in the API's thinkingLevel.
const kThinkingLevels = ['minimal', 'low', 'medium', 'high', 'xhigh'];

const kDefaultThinkingLevel = 'minimal';

List<(String, String)> geminiModelsFor(GeminiBackend backend) =>
    backend == GeminiBackend.vertexExpress
    ? kVertexGeminiModels
    : kGeminiModels;

/// The model to use in place of [model] once AI Studio has retired it.
String currentGeminiModel(String model, GeminiBackend backend) =>
    backend == GeminiBackend.aiStudio
    ? _retiredStudioModels[model] ?? model
    : model;

/// Whether AI Studio still offers [model] to every free-tier key.
bool isOfferedOnAiStudio(String model) =>
    !model.startsWith('gemini-2') && !_retiredStudioModels.containsKey(model);

/// Thinking levels [model] accepts; empty for thinkingBudget-only 2.x models.
List<String> supportedThinkingLevels(String model) {
  if (model.startsWith('gemini-2')) return const [];
  if (model == 'gemini-helium') return kThinkingLevels;
  if (model == 'gemini-4-hydrogen') {
    return const ['low', 'medium', 'high', 'xhigh'];
  }
  final version = RegExp(r'^gemini-(\d+)\.(\d+)-flash$').firstMatch(model);
  if (version != null) {
    final major = int.parse(version.group(1)!);
    final minor = int.parse(version.group(2)!);
    if (major > 3 || (major == 3 && minor >= 7)) {
      return const ['low', 'medium', 'high'];
    }
  }
  return const ['minimal', 'low', 'medium', 'high'];
}

/// Snaps [level] to the closest level [model] supports.
String clampThinkingLevel(String model, String level) {
  final supported = supportedThinkingLevels(model);
  if (supported.isEmpty || supported.contains(level)) return level;
  return level == kThinkingLevels.last ? supported.last : supported.first;
}

String thinkingLevelLabel(String level) => level == 'xhigh'
    ? 'Extra high'
    : level[0].toUpperCase() + level.substring(1);

/// The next older model offered on [backend], or null at the end of the chain.
String? getFallbackModel(
  String model, {
  GeminiBackend backend = GeminiBackend.aiStudio,
}) {
  final models = geminiModelsFor(backend);
  final index = models.indexWhere((entry) => entry.$1 == model);
  return index < 0 || index + 1 == models.length ? null : models[index + 1].$1;
}
