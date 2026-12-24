// Records the app's real screens on demo data for the launch reel.
// Run by path: flutter test test/marketing/demo_reel_capture.dart --dart-define=REEL_OUT=<folder>

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ai_orchestration/ai_orchestration.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:repforge/genui/a2ui.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/screens/ai_coach_screen.dart';
import 'package:repforge/screens/exercise_library_screen.dart';
import 'package:repforge/screens/home_screen.dart';
import 'package:repforge/screens/widgets/session_details_sheet.dart';
import 'package:repforge/screens/workout_flow_screen.dart';
import 'package:repforge/services/ai/coach_tool_service.dart';
import 'package:repforge/services/ai/gemini_ai_service.dart';
import 'package:repforge/services/ai/orchestration/repforge_agents.dart';
import 'package:repforge/services/interfaces/health_connect_service_interface.dart';
import 'package:repforge/services/interfaces/ml_service_interface.dart';
import 'package:repforge/services/managers/conversation_manager.dart';
import 'package:repforge/services/managers/health_history_manager.dart';
import 'package:repforge/services/managers/history_manager.dart';
import 'package:repforge/services/managers/pr_manager.dart';
import 'package:repforge/services/managers/program_manager.dart';
import 'package:repforge/services/managers/readiness_manager.dart';
import 'package:repforge/services/ml_service.dart';
import 'package:repforge/services/settings_provider.dart';
import 'package:repforge/services/workout_provider.dart';
import 'package:repforge/theme/a2ui_app_theme.dart';
import 'package:repforge/theme/app_theme.dart';

import '../test_utils/mock_storage_service.dart';
import '../test_utils/stub_health_connect_service.dart';

const _out = String.fromEnvironment('REEL_OUT');
// Optional Geist copy holding the symbols phones take from a fallback font.
const _geist = String.fromEnvironment('REEL_GEIST');
const _stills = bool.fromEnvironment('REEL_STILLS');
const _fps = 30;
const _topSets = <double>[70, 72.5, 75, 80, 80, 80, 80, 80];

final _boundary = GlobalKey();
final _touch = ValueNotifier<Offset?>(null);

/// Streams fixed replies while the app's own agent runs the real tools.
class _DemoModel implements ModelProvider {
  _DemoModel(this.replies);
  final List<List<ModelEvent>> replies;

  @override
  Stream<ModelEvent> stream(
    ModelRequest request,
    CancellationToken cancellation,
  ) async* {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    for (final event in replies.removeAt(0)) {
      if (event is ModelText) {
        await Future<void>.delayed(const Duration(milliseconds: 45));
      }
      yield event;
    }
  }
}

List<ModelEvent> _toolTurn(String name, Map<String, Object?> arguments) => [
  ModelToolCall(ToolCall(id: name, name: name, arguments: arguments)),
  ModelFinished(ModelFinishReason.toolCalls),
];

List<ModelEvent> _textTurn(String text) => [
  for (final word in text.split(RegExp(r'(?<= )'))) ModelText(word),
  ModelFinished(ModelFinishReason.stop),
];

WorkoutSession _session(int week, DateTime date) {
  final top = _topSets[week];
  var minute = 4;
  WorkoutSet set(double weight, int reps) => WorkoutSet(
    weight: weight,
    reps: reps,
    timestamp: date.add(Duration(minutes: minute += 3)),
  );
  return WorkoutSession(
    id: 'demo-$week',
    date: date,
    duration: 48,
    exercises: [
      ExerciseLog(
        exerciseId: 'bench_press',
        sets: [set(top, 5), set(top, 5), set(top - 5, 6)],
      ),
      ExerciseLog(
        exerciseId: 'overhead_press',
        sets: [set(40.0 + week, 8), set(40.0 + week, 8), set(40, 8)],
      ),
      ExerciseLog(
        exerciseId: 'tricep_pushdown',
        sets: [set(25, 12), set(25, 12), set(25, 11)],
      ),
    ],
  );
}

/// Pull and leg days, so whole-week screens show a normal training split.
WorkoutSession _otherDay(int week, DateTime date, {required bool legs}) {
  var minute = 4;
  ExerciseLog log(String id, double weight, int reps) => ExerciseLog(
    exerciseId: id,
    sets: [
      for (var i = 0; i < 3; i++)
        WorkoutSet(
          weight: weight,
          reps: reps,
          timestamp: date.add(Duration(minutes: minute += 3)),
        ),
    ],
  );
  return WorkoutSession(
    id: 'demo-${legs ? 'legs' : 'pull'}-$week',
    date: date,
    duration: 52,
    exercises: legs
        ? [
            log('squat', 90 + week * 2.5, 5),
            log('romanian_deadlift', 80 + week * 2.5, 8),
            log('calf_raise', 60, 12),
          ]
        : [
            log('barbell_row', 60 + week * 1.25, 8),
            log('lat_pulldown', 55 + week * 1.25, 10),
            log('bicep_curl', 12.5, 10),
          ],
  );
}

/// Heart rate that climbs during each set and falls through the rest after it.
List<HealthSample> _heartRate(WorkoutSession session) {
  final sets = [for (final e in session.exercises) ...e.sets];
  return [
    for (var s = 0; s < session.duration * 60; s += 10)
      HealthSample(
        time: session.date.add(Duration(seconds: s)),
        value: () {
          final now = session.date.add(Duration(seconds: s));
          var bpm = 96.0;
          for (final set in sets) {
            final since = now.difference(set.timestamp).inSeconds;
            if (since >= -40 && since < 0) {
              bpm = math.max(bpm, 148 + since * .9);
            }
            if (since >= 0) {
              bpm = math.max(bpm, 98 + 50 * math.exp(-since / 70));
            }
          }
          return bpm;
        }(),
      ),
  ];
}

class _Demo {
  _Demo(this.storage, this.provider, this.settings, this.records);
  final MockStorageService storage;
  final WorkoutProvider provider;
  final SettingsProvider settings;
  final PRManager records;

  static Future<_Demo> create({bool fullWeek = false}) async {
    final storage = MockStorageService();
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day, 7, 30);
    for (var week = 0; week < _topSets.length; week++) {
      final age = (_topSets.length - 1 - week) * 7 + 2;
      await storage.saveWorkoutSession(
        _session(week, start.subtract(Duration(days: age))),
      );
      if (!fullWeek) continue;
      for (final legs in [false, true]) {
        final day = start.subtract(Duration(days: age + (legs ? -1 : 2)));
        await storage.saveWorkoutSession(_otherDay(week, day, legs: legs));
      }
    }
    final provider = WorkoutProvider(
      storage,
      mlService: MLService(),
      programManager: ProgramManager(storage),
    );
    final settings = SettingsProvider(storage);
    final records = PRManager(storage);
    await provider.init();
    await settings.init();
    await records.load();
    return _Demo(storage, provider, settings, records);
  }

  Widget wrap(Widget child, {ModelProvider? model, StubHcService? health}) {
    final hc = health ?? const StubHcService();
    final ai = GeminiAiService(storage: storage)..init('demo');
    final agents = model == null
        ? RepForgeAgents.inMemory(ai)
        : RepForgeAgents(model: model, store: MemoryCheckpointStore());
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: provider),
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider.value(value: records),
        ChangeNotifierProvider(create: (_) => HistoryManager(storage)),
        ChangeNotifierProvider.value(value: ai),
        ChangeNotifierProvider(create: (_) => ConversationManager(storage)),
        ChangeNotifierProvider(
          create: (_) => ReadinessManager(hc, storage, settings),
        ),
        Provider(create: (_) => HealthHistoryManager(hc, storage)),
        Provider<IHealthConnectService>.value(value: hc),
        Provider<IMLService>.value(value: MLService()),
        Provider.value(
          value: CoachToolService(
            workoutProvider: provider,
            prManager: records,
          ),
        ),
        Provider.value(value: agents),
      ],
      child: RepaintBoundary(
        key: _boundary,
        child: A2UiThemeProvider(
          theme: repforgeA2UiTheme,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _recordingTheme(),
            builder: (_, app) => Stack(children: [app!, const _TouchDot()]),
            home: child,
          ),
        ),
      ),
    );
  }
}

/// Names the Android default font, which the test engine would not pick.
ThemeData _recordingTheme() {
  final theme = AppTheme.darkTheme;
  final label = theme.chipTheme.labelStyle ?? const TextStyle();
  return theme.copyWith(
    chipTheme: theme.chipTheme.copyWith(
      labelStyle: label.copyWith(fontFamily: 'Roboto'),
    ),
  );
}

class _TouchDot extends StatelessWidget {
  const _TouchDot();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _touch,
    builder: (_, at, _) => at == null
        ? const SizedBox.shrink()
        : Positioned(
            left: at.dx - 22,
            top: at.dy - 22,
            child: IgnorePointer(
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: .28),
                  border: Border.all(color: Colors.white70, width: 2),
                ),
              ),
            ),
          ),
  );
}

class _Recorder {
  _Recorder(this.tester, this.scene) {
    Directory('$_out/$scene').createSync(recursive: true);
  }
  final WidgetTester tester;
  final String scene;
  int _frame = 0;

  final Map<String, Object> _marks = {'taps': <int>[], 'keys': <int>[]};

  Future<void> shot(String name) => _save('$_out/$scene/$name.png');

  void mark(String name) {
    _marks[name] = _frame;
    _saveMarks();
  }

  /// Logs a moment the reel gives a sound: 'taps' or 'keys'.
  void cue(String kind) {
    (_marks[kind]! as List<int>).add(_frame);
    _saveMarks();
  }

  void _saveMarks() {
    File('$_out/$scene/marks.json').writeAsStringSync(jsonEncode(_marks));
  }

  Future<void> tap(Finder finder) async {
    _touch.value = tester.getCenter(finder);
    await run(.27);
    cue('taps');
    await tester.tap(finder);
    await run(.17);
    _touch.value = null;
  }

  Future<void> run(double seconds) async {
    for (var i = 0; i < (seconds * _fps).round(); i++) {
      await tester.pump(const Duration(microseconds: 1000000 ~/ _fps));
      _frame++;
      if (_stills) continue;
      await _save(
        '$_out/$scene/${(_frame - 1).toString().padLeft(4, '0')}.png',
      );
    }
  }

  Future<void> _save(String path) async {
    final render =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await render.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File(path).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }
}

Future<void> _scene(
  String name,
  Future<void> Function(WidgetTester tester, _Demo demo, _Recorder rec) body, {
  bool fullWeek = false,
}) async {
  testWidgets(name, (tester) async {
    debugDisableShadows = false;
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.padding = const FakeViewPadding(top: 56, bottom: 32);
    tester.view.viewPadding = const FakeViewPadding(top: 56, bottom: 32);
    addTearDown(tester.view.reset);
    final demo = await _Demo.create(fullWeek: fullWeek);
    try {
      await body(tester, demo, _Recorder(tester, name));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(minutes: 5));
    } finally {
      debugDisableShadows = true;
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}

void main() {
  setUpAll(() async {
    if (_out.isEmpty) throw StateError('Pass --dart-define=REEL_OUT=<folder>');
    if (_geist.isEmpty) {
      await (FontLoader(
        'Geist',
      )..addFont(rootBundle.load('assets/fonts/Geist-Variable.ttf'))).load();
    } else {
      final bytes = File(_geist).readAsBytesSync();
      await (FontLoader(
        'Geist',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
    for (final font in {
      'GeistMono': 'assets/fonts/GeistMono-Variable.ttf',
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
    // Android draws unstyled text in Roboto; the test engine draws blocks.
    final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent;
    final roboto = File(
      '${sdk.path}/artifacts/material_fonts/Roboto-Regular.ttf',
    ).readAsBytesSync();
    await (FontLoader(
      'Roboto',
    )..addFont(Future.value(ByteData.sublistView(roboto)))).load();
  });

  _scene('coach', (tester, demo, rec) async {
    final dashboard = jsonEncode({
      'component': 'GridContainer',
      'props': {
        'columns': 1,
        'children': [
          {
            'component': 'StatCard',
            'props': {
              'title': 'Bench top set',
              'value': '80 kg',
              'subtitle': 'Same weight for 5 weeks',
              'trend': 'flat',
            },
          },
          {
            'component': 'DynamicChart',
            'props': {
              'type': 'line',
              'title': 'Bench press top set (kg)',
              'labels': [for (var i = 1; i <= 8; i++) 'W$i'],
              'values': _topSets,
            },
          },
          {
            'component': 'StatCard',
            'props': {
              'title': 'Bench sets per week',
              'value': '3',
              'subtitle': 'One session a week. Try adding a second.',
            },
          },
        ],
      },
    });
    final model = _DemoModel([
      _toolTurn('get_exercise_performance', {'exercise_name': 'Bench Press'}),
      [ModelText(dashboard), ModelFinished(ModelFinishReason.stop)],
      _toolTurn('create_routine', {
        'name': 'Bench Day 2',
        'exercise_names': [
          'Close Grip Bench Press',
          'Incline Dumbbell Press',
          'Cable Fly',
          'Tricep Pushdown',
        ],
      }),
      _textTurn(
        'Bench Day 2 is saved. Run it three days after your main bench day.',
      ),
    ]);
    await tester.pumpWidget(demo.wrap(const AiCoachScreen(), model: model));
    await tester.pump(const Duration(milliseconds: 600));
    await rec.run(.5);
    await _ask(tester, rec, 'Why has my bench stalled?');
    await rec.run(4.6);
    await rec.shot('answer');
    rec.mark('approve');
    await _ask(tester, rec, 'Build me a second bench day');
    await rec.run(3.2);
    await rec.shot('approval');
    await rec.tap(find.text('Approve'));
    await rec.run(3);
    await rec.shot('approved');
    expect(demo.provider.routines.map((r) => r.name), contains('Bench Day 2'));
  });

  _scene('workout', (tester, demo, rec) async {
    await _startPushDay(tester, demo);
    await rec.run(1);
    await rec.shot('ready');
    await rec.tap(find.text('Apply'));
    await rec.run(.7);
    await rec.tap(find.text('Log set'));
    await rec.run(1.5);
    await rec.shot('rest');
  });

  _scene('sets', _sets);

  _scene('heart', (tester, demo, rec) async {
    final session = demo.provider.sessions.firstWhere((s) => s.id == 'demo-7');
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      demo.wrap(
        Scaffold(
          backgroundColor: AppColors.background,
          body: SafeArea(
            child: SessionDetailsSheet(
              session: session,
              provider: demo.provider,
              scrollController: scroll,
              onEdit: () {},
              onDelete: () {},
            ),
          ),
        ),
        health: StubHcService(hrSamples: _heartRate(session)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await rec.run(.6);
    await rec.shot('top');
    scroll.animateTo(
      scroll.position.maxScrollExtent,
      duration: const Duration(milliseconds: 1100),
      curve: Curves.easeInOutCubic,
    );
    await rec.run(3.4);
    await rec.shot('heart');
  });

  _scene('screens', _screens, fullWeek: true);
}

Future<void> _screens(WidgetTester tester, _Demo demo, _Recorder rec) async {
  await demo.settings.setUserName('Alex');
  await demo.records.backfillFromSessions(demo.provider.sessions);
  await tester.pumpWidget(demo.wrap(const HomeScreen()));
  await tester.pump(const Duration(milliseconds: 800));
  await rec.run(2);
  await rec.shot('home');
  await rec.tap(find.byIcon(Icons.bar_chart_rounded).last);
  await rec.run(2);
  await rec.shot('stats');
  await rec.tap(find.text('Exercises'));
  await rec.run(2);
  await rec.shot('exercise');
  await tester.pumpWidget(demo.wrap(const ExerciseLibraryScreen()));
  await rec.run(2);
  await rec.shot('library');
}

Future<void> _startPushDay(WidgetTester tester, _Demo demo) async {
  final routine = Routine(
    id: 'push',
    name: 'Push Day',
    exerciseIds: const ['bench_press', 'overhead_press', 'tricep_pushdown'],
  );
  await demo.storage.saveRoutine(routine);
  demo.provider.startWorkout(routine: routine);
  await tester.pumpWidget(demo.wrap(WorkoutFlowScreen(routine: routine)));
  await tester.pump(const Duration(milliseconds: 800));
}

/// One suggested set from start to finish, for the short about your next set.
Future<void> _sets(WidgetTester tester, _Demo demo, _Recorder rec) async {
  await _startPushDay(tester, demo);
  await rec.run(4);
  await rec.shot('ready');
  await rec.tap(find.text('Apply'));
  await rec.run(.7);
  await rec.tap(find.text('Log set'));
  await rec.run(1.5);
  await rec.shot('rest');
  rec.mark('again');
  await rec.tap(find.textContaining('Skip'));
  await rec.run(2.6);
  await rec.shot('second');
}

Future<void> _ask(WidgetTester tester, _Recorder rec, String question) async {
  final field = find.byType(TextField);
  await tester.tap(field);
  for (var i = 2; i <= question.length; i += 2) {
    await tester.enterText(field, question.substring(0, i));
    rec.cue('keys');
    await rec.run(1 / _fps);
  }
  await tester.enterText(field, question);
  await rec.run(.3);
  await rec.tap(find.byIcon(Icons.arrow_upward_rounded));
}
