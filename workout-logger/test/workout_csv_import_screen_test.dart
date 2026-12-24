import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/screens/profile_screen.dart';
import 'package:repforge/screens/widgets/session_details_sheet.dart';
import 'package:repforge/screens/workout_csv_import_screen.dart';
import 'package:repforge/services/managers/program_manager.dart';
import 'package:repforge/services/workout_provider.dart';

import 'test_utils/fake_file_picker.dart';
import 'test_utils/mock_ml_service.dart';
import 'test_utils/mock_storage_service.dart';
import 'test_utils/test_robot.dart';

const hevy =
    'title,start_time,end_time,exercise_title,set_index,set_type,weight_kg,reps,distance_km,duration_seconds,rpe\n'
    'Push,"1 Jul 2025, 08:00","1 Jul 2025, 09:00",Bench Press (Barbell),0,warmup,40,5,,,\n'
    'Push,"1 Jul 2025, 08:00","1 Jul 2025, 09:00",Bench Press (Barbell),1,normal,80,5,,,8\n'
    'Push,"1 Jul 2025, 08:00","1 Jul 2025, 09:00",Zercher Carry,0,normal,60,5,,,\n';
const strong =
    'Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE\n'
    '2024-03-05 07:30:00,Legs,1h,Squat (Barbell),1,100,5,0,0,,,\n';

class FailingRecordsStorage extends MockStorageService {
  @override
  Future<void> savePersonalRecord(PersonalRecord record) =>
      throw StateError('Records unavailable');
}

void main() {
  late MockStorageService storage;
  late WorkoutProvider provider;

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'RepForge',
      packageName: 'com.devasy.repforge',
      version: '2.2.8',
      buildNumber: '1',
      buildSignature: '',
    );
    storage = MockStorageService();
    provider = WorkoutProvider(
      storage,
      mlService: MockMLService(),
      programManager: ProgramManager(storage),
    );
    await provider.init();
  });

  Future<TestRobot> openWith(WidgetTester tester, String text) async {
    final directory = Directory.systemTemp.createTempSync('repforge-csv-');
    final file = File('${directory.path}/export.csv')..writeAsStringSync(text);
    final original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = FakeFilePicker(TestPickedFile(file));
    addTearDown(() {
      FilePickerPlatform.instance = original;
      directory.deleteSync(recursive: true);
    });
    final robot = TestRobot(tester);
    await robot.pumpScreen(
      const WorkoutCsvImportScreen(),
      storage: storage,
      workoutProvider: provider,
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Choose file'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    return robot;
  }

  testWidgets('shows what will change, then saves only when asked', (
    tester,
  ) async {
    final robot = await openWith(tester, hevy);
    expect(find.textContaining('1 warm-up set'), findsOneWidget);
    expect(find.text('Zercher Carry'), findsOneWidget);
    expect(provider.sessions, isEmpty);
    await robot.tap('Import 1 workout');
    expect(provider.sessions, hasLength(1));
    expect(find.text('1 workout imported'), findsOneWidget);
  });

  testWidgets('keeps the result when only the records fail to update', (
    tester,
  ) async {
    storage = FailingRecordsStorage();
    provider = WorkoutProvider(
      storage,
      mlService: MockMLService(),
      programManager: ProgramManager(storage),
    );
    await provider.init();
    final robot = await openWith(tester, hevy);
    await robot.tap('Import 1 workout');
    expect(find.text('1 workout imported'), findsOneWidget);
    expect(find.textContaining('Restart the app'), findsOneWidget);
    expect(find.textContaining('Choose the file again'), findsNothing);
  });

  testWidgets('asks for the unit when a Strong file does not say', (
    tester,
  ) async {
    final robot = await openWith(tester, strong);
    expect(find.text('Import 1 workout'), findsNothing);
    await robot.tap('Pounds (lbs)');
    await robot.tap('Import 1 workout');
    final set = provider.sessions.single.exercises.single.sets.single;
    expect(set.weight, closeTo(45.36, 0.01));
  });

  testWidgets('explains a file it cannot use and saves nothing', (
    tester,
  ) async {
    await openWith(tester, 'a,b\n1,2');
    expect(find.textContaining('not a Hevy or Strong'), findsOneWidget);
    expect(provider.sessions, isEmpty);
  });

  testWidgets('Profile opens the import', (tester) async {
    final robot = TestRobot(tester);
    await robot.pumpScreen(
      const ProfileScreen(),
      storage: storage,
      workoutProvider: provider,
    );
    await tester.ensureVisible(find.text('Import from Hevy or Strong'));
    await robot.tap('Import from Hevy or Strong');
    expect(find.byType(WorkoutCsvImportScreen), findsOneWidget);
  });

  testWidgets('workout details name the app it came from', (tester) async {
    await TestRobot(tester).pumpScreen(
      SessionDetailsSheet(
        provider: provider,
        scrollController: ScrollController(),
        onEdit: () {},
        onDelete: () {},
        session: WorkoutSession(
          id: 'hevy:1',
          date: DateTime(2025),
          exercises: const [],
          duration: 60,
          importSource: const {'origin': 'hevy'},
        ),
      ),
      storage: storage,
      workoutProvider: provider,
    );
    expect(find.textContaining('Imported from Hevy'), findsOneWidget);
    expect(find.textContaining('Health Connect'), findsNothing);
  });
}
