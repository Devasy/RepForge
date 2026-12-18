// Settings Provider - User preferences (weight unit, increments, user profile)

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../data/body_figure.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'ai/gemini_model_catalog.dart';
import 'ai/gemini_ai_service.dart'
    show
        GeminiBackend,
        kDefaultMaxToolRounds,
        kMinMaxToolRounds,
        kMaxMaxToolRounds,
        kDefaultThinkingLevel,
        kDefaultGeminiModel,
        clampThinkingLevel,
        currentGeminiModel;
import 'interfaces/storage_service_interface.dart';

enum WeightUnit { kg, lbs }

class SettingsProvider extends ChangeNotifier {
  final IStorageService _storage;

  WeightUnit _weightUnit = WeightUnit.kg;
  double _weightIncrement = 2.5;
  bool _healthConnectEnabled = false;
  bool _readinessEnabled = false;
  bool _restAlertEnabled = true;
  bool _restAlertSound = true;
  bool _restAlertVibration = true;
  String? _userName;
  UserGender _userGender = UserGender.preferNotToSay;
  bool _hasSavedGender = false;
  String? _lastSeenVersion;
  String _geminiApiKey = '';
  String _vertexApiKey = '';
  GeminiBackend _geminiBackend = GeminiBackend.aiStudio;
  GeminiBackend get geminiBackend => _geminiBackend;
  String get activeAiApiKey => _geminiBackend == GeminiBackend.vertexExpress
      ? _vertexApiKey
      : _geminiApiKey;
  String _geminiModel = kDefaultGeminiModel;
  int _geminiMaxToolRounds = kDefaultMaxToolRounds;
  bool _allowModelFallbacks = false;
  bool get allowModelFallbacks => _allowModelFallbacks;
  bool _webSearchEnabled = true;
  bool get webSearchEnabled => _webSearchEnabled;
  String _geminiThinkingLevel = kDefaultThinkingLevel;
  String _weeklyInsights = '';
  DateTime? _weeklyInsightsDate;
  bool _showAdvancedMetrics = false;

  double _userBodyWeight = 70.0;

  WeightUnit get weightUnit => _weightUnit;
  double get weightIncrement => _weightIncrement;
  String get unitLabel => _weightUnit == WeightUnit.kg ? 'kg' : 'lbs';
  bool get healthConnectEnabled => _healthConnectEnabled;
  bool get readinessEnabled => _readinessEnabled;
  bool get restAlertEnabled => _restAlertEnabled;
  bool get restAlertSound => _restAlertSound;
  bool get restAlertVibration => _restAlertVibration;
  String? get userName => _userName;
  UserGender get userGender => _userGender;
  bool get needsGenderSelection => !_hasSavedGender;
  BodyFigure get bodyFigure =>
      _userGender == UserGender.female ? BodyFigure.female : BodyFigure.male;
  String? get lastSeenVersion => _lastSeenVersion;
  String get geminiApiKey => _geminiApiKey;
  String get geminiModel => _geminiModel;
  int get geminiMaxToolRounds => _geminiMaxToolRounds;
  String get geminiThinkingLevel => _geminiThinkingLevel;
  String get weeklyInsights => _weeklyInsights;
  DateTime? get weeklyInsightsDate => _weeklyInsightsDate;
  bool get showAdvancedMetrics => _showAdvancedMetrics;
  double get userBodyWeight => _userBodyWeight;

  SettingsProvider(
    this._storage, {
    Future<String?> Function()? readVertexKey,
    Future<void> Function(String)? writeVertexKey,
  }) : _readVertexKey =
           readVertexKey ??
           (() => const FlutterSecureStorage().read(
             key: 'repforge.vertex.apiKey',
           )),
       _writeVertexKey =
           writeVertexKey ??
           ((key) => const FlutterSecureStorage().write(
             key: 'repforge.vertex.apiKey',
             value: key,
           ));
  final Future<String?> Function() _readVertexKey;
  final Future<void> Function(String) _writeVertexKey;

  Future<void> init() async {
    final unit = await _storage.getSetting('weightUnit');
    _weightUnit = unit == 'lbs' ? WeightUnit.lbs : WeightUnit.kg;

    final increment = await _storage.getSetting('weightIncrement');
    _weightIncrement = increment != null
        ? (double.tryParse(increment) ?? _defaultIncrement)
        : _defaultIncrement;

    final bw = await _storage.getSetting('userBodyWeight');
    final parsedBw = bw != null ? double.tryParse(bw) : null;
    _userBodyWeight = _isValidBodyWeight(parsedBw) ? parsedBw! : 70.0;

    final hcEnabled = await _storage.getSetting('healthConnectEnabled');
    _healthConnectEnabled = hcEnabled == 'true';

    final readiness = await _storage.getSetting('readinessEnabled');
    _readinessEnabled = readiness == 'true';
    _restAlertEnabled =
        (await _storage.getSetting('restAlertEnabled')) != 'false';
    _restAlertSound = (await _storage.getSetting('restAlertSound')) != 'false';
    _restAlertVibration =
        (await _storage.getSetting('restAlertVibration')) != 'false';

    _userName = await _storage.getSetting('userName');
    final gender = await _storage.getSetting('userGender');
    _userGender = UserGender.values.firstWhere(
      (value) => value.name == gender,
      orElse: () => UserGender.preferNotToSay,
    );
    _hasSavedGender = UserGender.values.any((value) => value.name == gender);
    _lastSeenVersion = await _storage.getSetting('lastSeenVersion');
    _geminiApiKey = await _storage.getSetting('geminiApiKey') ?? '';
    _geminiBackend =
        await _storage.getSetting('geminiBackend') == 'vertexExpress'
        ? GeminiBackend.vertexExpress
        : GeminiBackend.aiStudio;
    if (_geminiBackend == GeminiBackend.vertexExpress) {
      _vertexApiKey = await _readVertexKeyOrEmpty();
    }
    // Retain stable Flash IDs discovered by newer builds. The picker includes
    // the saved selection even when discovery is temporarily unavailable.
    final storedModel = await _storage.getSetting(_modelSettingKey);
    _geminiModel = _resolveModel(storedModel, _geminiBackend);
    final maxRounds = await _storage.getSetting('geminiMaxToolRounds');
    _allowModelFallbacks =
        await _storage.getSetting('allowModelFallbacks') == 'true';
    _webSearchEnabled =
        await _storage.getSetting('aiWebSearchEnabled') != 'false';
    // Clamp on read as well as on write: a stored value from an older build or
    // a hand-edited settings row would otherwise bypass the bounds that
    // setGeminiMaxToolRounds enforces.
    final parsedMaxRounds = maxRounds != null ? int.tryParse(maxRounds) : null;
    _geminiMaxToolRounds = (parsedMaxRounds ?? kDefaultMaxToolRounds).clamp(
      kMinMaxToolRounds,
      kMaxMaxToolRounds,
    );
    final thinkingLevel = await _storage.getSetting('geminiThinkingLevel');
    _geminiThinkingLevel = clampThinkingLevel(
      _geminiModel,
      thinkingLevel ?? kDefaultThinkingLevel,
    );
    _weeklyInsights = await _storage.getSetting('weeklyInsights') ?? '';
    final dateStr = await _storage.getSetting('weeklyInsightsDate');
    _weeklyInsightsDate = dateStr != null ? DateTime.tryParse(dateStr) : null;
    final advMetrics = await _storage.getSetting('showAdvancedMetrics');
    _showAdvancedMetrics = advMetrics == 'true';
    notifyListeners();
  }

  /// Whether [model] is one the model picker actually offers.
  static bool _isKnownGeminiModel(String? model) =>
      model != null && GeminiChatModelName.parse(model)?.id == model;

  /// The saved model, its replacement if retired, or the backend's default.
  static String _resolveModel(String? saved, GeminiBackend backend) =>
      _isKnownGeminiModel(saved)
      ? currentGeminiModel(saved!, backend)
      : _defaultModelFor(backend);

  /// A valid bodyweight must be finite (not NaN/Infinity) and strictly positive.
  static bool _isValidBodyWeight(double? weight) =>
      weight != null && weight.isFinite && weight > 0;

  Future<void> setUserBodyWeight(double weight) async {
    if (!_isValidBodyWeight(weight)) return;
    _userBodyWeight = weight;
    await _storage.saveSetting('userBodyWeight', weight.toString());
    notifyListeners();
  }

  Future<void> setUserGender(UserGender gender) async {
    await _storage.saveSetting('userGender', gender.name);
    _userGender = gender;
    _hasSavedGender = true;
    notifyListeners();
  }

  Future<void> setUserName(String name) async {
    _userName = name.trim();
    await _storage.saveSetting('userName', _userName!);
    notifyListeners();
  }

  Future<void> markVersionSeen(String version) async {
    _lastSeenVersion = version;
    await _storage.saveSetting('lastSeenVersion', version);
    notifyListeners();
  }

  /// Returns the current app version string (e.g. "1.0.19").
  Future<String> getCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return info.version;
    } catch (_) {
      return 'unknown';
    }
  }

  double get _defaultIncrement => _weightUnit == WeightUnit.kg ? 2.5 : 5.0;

  Future<void> setWeightUnit(WeightUnit unit) async {
    _weightUnit = unit;
    _weightIncrement = _defaultIncrement;
    await _storage.saveSetting(
      'weightUnit',
      unit == WeightUnit.kg ? 'kg' : 'lbs',
    );
    await _storage.saveSetting('weightIncrement', _weightIncrement.toString());
    notifyListeners();
  }

  Future<void> setWeightIncrement(double increment) async {
    _weightIncrement = increment;
    await _storage.saveSetting('weightIncrement', increment.toString());
    notifyListeners();
  }

  Future<void> setHealthConnectEnabled(bool enabled) async {
    _healthConnectEnabled = enabled;
    await _storage.saveSetting('healthConnectEnabled', enabled.toString());
    notifyListeners();
  }

  Future<void> setReadinessEnabled(bool enabled) async {
    _readinessEnabled = enabled;
    await _storage.saveSetting('readinessEnabled', enabled.toString());
    notifyListeners();
  }

  Future<void> setRestAlertEnabled(bool enabled) async {
    await _storage.saveSetting('restAlertEnabled', enabled.toString());
    _restAlertEnabled = enabled;
    notifyListeners();
  }

  Future<void> setRestAlertSound(bool enabled) async {
    await _storage.saveSetting('restAlertSound', enabled.toString());
    _restAlertSound = enabled;
    notifyListeners();
  }

  Future<void> setRestAlertVibration(bool enabled) async {
    await _storage.saveSetting('restAlertVibration', enabled.toString());
    _restAlertVibration = enabled;
    notifyListeners();
  }

  /// Persists before committing in memory, for the same reason as
  /// [setGeminiThinkingLevel]: the picker's onChanged drops this Future, so a
  /// failed write must leave the previously saved model active rather than a
  /// value that only exists in memory.
  static String _modelKeyFor(GeminiBackend backend) =>
      backend == GeminiBackend.vertexExpress ? 'vertexModel' : 'geminiModel';
  static String _defaultModelFor(GeminiBackend backend) =>
      backend == GeminiBackend.vertexExpress
      ? 'gemini-3.8-flash'
      : kDefaultGeminiModel;
  String get _modelSettingKey => _modelKeyFor(_geminiBackend);

  Future<void> setGeminiModel(String model) async {
    if (!_isKnownGeminiModel(model)) {
      throw ArgumentError.value(
        model,
        'model',
        'Unsupported Gemini chat model',
      );
    }
    final previousModel = _geminiModel;
    await _storage.saveSetting(_modelSettingKey, model);
    final clamped = clampThinkingLevel(model, _geminiThinkingLevel);
    if (clamped != _geminiThinkingLevel) {
      try {
        await _storage.saveSetting('geminiThinkingLevel', clamped);
      } catch (_) {
        // The two writes are not a transaction. Without this the model write
        // above survives, so a selection the UI reported as failed would come
        // back as the active model on the next launch.
        try {
          await _storage.saveSetting(_modelSettingKey, previousModel);
        } catch (e, st) {
          debugPrint('Failed to roll back Gemini model: $e\n$st');
        }
        rethrow;
      }
    }
    _geminiModel = model;
    _geminiThinkingLevel = clamped;
    notifyListeners();
  }

  /// Persists before committing in memory, for the same reason as
  /// [setGeminiModel] and [setGeminiThinkingLevel]: the slider's onChangeEnd
  /// drops this Future, so a failed write must not leave the provider holding
  /// a limit that was never stored.
  Future<void> setGeminiMaxToolRounds(int rounds) async {
    final clamped = rounds.clamp(kMinMaxToolRounds, kMaxMaxToolRounds);
    await _storage.saveSetting('geminiMaxToolRounds', clamped.toString());
    _geminiMaxToolRounds = clamped;
    notifyListeners();
  }

  Future<void> setWebSearchEnabled(bool enabled) async {
    await _storage.saveSetting('aiWebSearchEnabled', enabled.toString());
    _webSearchEnabled = enabled;
    notifyListeners();
  }

  Future<void> setAllowModelFallbacks(bool enabled) async {
    await _storage.saveSetting('allowModelFallbacks', enabled.toString());
    _allowModelFallbacks = enabled;
    notifyListeners();
  }

  /// Persists before committing in memory: the slider's onChangeEnd swallows
  /// a throw from here, so assigning first would leave the provider showing a
  /// level that was never written and never notified.
  Future<void> setGeminiThinkingLevel(String level) async {
    final clamped = clampThinkingLevel(_geminiModel, level);
    await _storage.saveSetting('geminiThinkingLevel', clamped);
    _geminiThinkingLevel = clamped;
    notifyListeners();
  }

  Future<String> _readVertexKeyOrEmpty() async {
    try {
      return await _readVertexKey() ?? '';
    } catch (_) {
      debugPrint('Vertex API key unavailable; enter it again in AI settings.');
      return '';
    }
  }

  Future<void> setGeminiBackend(GeminiBackend backend) async {
    final key = backend == GeminiBackend.vertexExpress
        ? await _readVertexKeyOrEmpty()
        : '';
    final savedModel = await _storage.getSetting(_modelKeyFor(backend));
    await _storage.saveSetting('geminiBackend', backend.name);
    _geminiModel = _resolveModel(savedModel, backend);
    _geminiThinkingLevel = clampThinkingLevel(
      _geminiModel,
      _geminiThinkingLevel,
    );
    if (backend == GeminiBackend.vertexExpress) _vertexApiKey = key;
    _geminiBackend = backend;
    notifyListeners();
  }

  Future<void> setActiveAiApiKey(String key) async {
    if (_geminiBackend == GeminiBackend.aiStudio) return setGeminiApiKey(key);
    final trimmed = key.trim();
    await _writeVertexKey(trimmed);
    _vertexApiKey = trimmed;
    notifyListeners();
  }

  Future<void> setGeminiApiKey(String key) async {
    _geminiApiKey = key.trim();
    await _storage.saveSetting('geminiApiKey', _geminiApiKey);
    notifyListeners();
  }

  Future<void> setShowAdvancedMetrics(bool value) async {
    _showAdvancedMetrics = value;
    await _storage.saveSetting('showAdvancedMetrics', value.toString());
    notifyListeners();
  }

  Future<void> saveWeeklyInsights(String insights) async {
    _weeklyInsights = insights;
    _weeklyInsightsDate = DateTime.now();
    await _storage.saveSetting('weeklyInsights', insights);
    await _storage.saveSetting(
      'weeklyInsightsDate',
      _weeklyInsightsDate!.toIso8601String(),
    );
    notifyListeners();
  }

  /// Convert from internal kg storage to display unit.
  double toDisplay(double kg) {
    if (_weightUnit == WeightUnit.lbs) return kg * 2.20462;
    return kg;
  }

  /// Convert from display unit back to kg for storage.
  double toStorage(double display) {
    if (_weightUnit == WeightUnit.lbs) return display / 2.20462;
    return display;
  }

  /// Format a kg weight value with the correct unit label.
  String formatWeight(double kg) {
    final d = toDisplay(kg);
    final str = d == d.truncateToDouble()
        ? d.toStringAsFixed(0)
        : d.toStringAsFixed(1);
    return '$str $unitLabel';
  }

  /// Available weight increments for the current unit.
  List<double> get availableIncrements => _weightUnit == WeightUnit.kg
      ? [1.25, 2.5, 5.0, 10.0]
      : [2.5, 5.0, 10.0, 25.0];
}
