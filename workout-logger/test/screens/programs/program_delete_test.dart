import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/screens/programs/program_detail_screen.dart';
import 'package:repforge/services/managers/program_manager.dart';
import 'package:repforge/services/workout_provider.dart';

import '../../test_utils/mock_ml_service.dart';
import '../../test_utils/mock_storage_service.dart';
import '../../test_utils/test_robot.dart';

class _SlowDeleteStorage extends MockStorageService {
  final gate = Completer<void>();

  @override
  Future<void> deleteTrainingProgram(String id) => gate.future;
}

Future<_SlowDeleteStorage> _confirmDelete(WidgetTester tester) async {
  final storage = _SlowDeleteStorage();
  final program = TrainingProgram(
    id: 'p1',
    name: 'Strength base',
    totalWeeks: 1,
    phases: const [],
    weeks: const [],
  );
  await storage.saveTrainingProgram(program);
  final workout = WorkoutProvider(
    storage,
    mlService: MockMLService(),
    programManager: ProgramManager(storage),
  );
  await workout.init();
  await TestRobot(tester).pumpScreen(
    Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => ProgramDetailScreen(program: program),
          ),
        ),
        child: const Text('Open'),
      ),
    ),
    storage: storage,
    workoutProvider: workout,
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Program options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Delete'));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
  await tester.pumpAndSettle();
  return storage;
}

void main() {
  testWidgets('the menu is blocked until a delete finishes', (tester) async {
    final storage = await _confirmDelete(tester);
    await tester.tap(find.byTooltip('Program options'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Edit program'), findsNothing);

    storage.gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(ProgramDetailScreen), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('a failed delete keeps the page open for a retry', (
    tester,
  ) async {
    final storage = await _confirmDelete(tester);
    storage.gate.completeError(StateError('disk full'));
    await tester.pumpAndSettle();
    expect(
      find.text('Could not delete program. Please try again.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Program options'));
    await tester.pumpAndSettle();
    expect(find.text('Edit program'), findsOneWidget);
  });
}
