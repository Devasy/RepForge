import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:repforge/screens/widgets/rf_group.dart';
import 'package:repforge/screens/widgets/rf_inputs.dart';
import 'package:repforge/screens/widgets/rf_shell.dart';
import 'package:repforge/screens/widgets/rf_widgets.dart';
import 'package:repforge/theme/app_theme.dart';

const _viewport = Size(360, 800);

Future<void> _pump(WidgetTester tester, Widget child, {double scale = 1}) {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.darkTheme,
      home: MediaQuery(
        data: MediaQueryData(
          size: _viewport,
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05;
  final y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  test(
    'grouped rows round the outside corners and tighten the inside ones',
    () {
      const outer = Radius.circular(AppRadius.xl);
      const inner = Radius.circular(AppRadius.join);
      expect(RFGroup.radiusFor(0, 1), const BorderRadius.all(outer));
      expect(
        RFGroup.radiusFor(0, 3),
        const BorderRadius.vertical(top: outer, bottom: inner),
      );
      expect(RFGroup.radiusFor(1, 3), const BorderRadius.all(inner));
      expect(
        RFGroup.radiusFor(2, 3),
        const BorderRadius.vertical(top: inner, bottom: outer),
      );
    },
  );

  test('text and button colours meet WCAG AA', () {
    for (final bg in [
      AppColors.background,
      AppColors.card,
      AppColors.primaryContainer,
    ]) {
      expect(_contrast(AppColors.primarySoft, bg), greaterThan(4.5));
    }
    expect(_contrast(Colors.white, AppColors.primary), greaterThan(4.5));
    expect(_contrast(Colors.white, AppColors.errorStrong), greaterThan(4.5));
  });

  testWidgets('a loading row swaps its chevron for a spinner', (tester) async {
    await _pump(tester, RFListRow(title: 'Guides', onTap: () {}));
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    await _pump(tester, const RFListRow(title: 'Guides', loading: true));
    expect(find.byType(RFSpinner), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
  });

  testWidgets('app bar back button pops the route', (tester) async {
    await _pump(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) =>
                  const Scaffold(appBar: RFAppBar(title: 'Details')),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Details'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Details'), findsNothing);
  });

  testWidgets('toggle keeps 2x labels full size by adding rows', (
    tester,
  ) async {
    int? picked;
    await _pump(
      tester,
      RFToggle(
        options: const ['Overview', 'Exercises', 'Targets', 'Records'],
        selectedIndex: 0,
        onChanged: (i) => picked = i,
      ),
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Exercises')).height, greaterThan(27));
    expect(
      tester.getTopLeft(find.text('Targets')).dy,
      greaterThan(tester.getTopLeft(find.text('Overview')).dy),
    );
    await tester.tap(find.text('Targets'));
    expect(picked, 2);
  });

  testWidgets('progress bar track fills its slot and starts on the left', (
    tester,
  ) async {
    await _pump(tester, const Column(children: [RFProgressBar(value: 0.5)]));
    await tester.pumpAndSettle();
    final track = tester.getRect(find.byType(RFProgressBar));
    final fill = tester.getRect(find.byType(AnimatedContainer));
    expect(fill.left, track.left);
    expect(track.width, _viewport.width);
    expect(fill.width, track.width / 2);
  });

  testWidgets('a disabled toggle option ignores taps', (tester) async {
    int? picked;
    await _pump(
      tester,
      RFToggle(
        options: const ['Resistance', 'Stretch'],
        selectedIndex: 0,
        disabled: const {1},
        onChanged: (i) => picked = i,
      ),
    );
    await tester.tap(find.text('Stretch'));
    expect(picked, isNull);
  });
}
