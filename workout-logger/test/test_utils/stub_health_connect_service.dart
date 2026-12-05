import 'package:repforge/models/skin_temperature_sample.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/services/interfaces/health_connect_service_interface.dart';

class StubHcService implements IHealthConnectService {
  @override
  Future<List<SkinTemperatureSample>> readSkinTemperature(DateTime start, DateTime end) async => const [];

  final List<SleepPeriod> sleepPeriods;
  final List<HealthSample> hrSamples;
  final List<HealthSample> restingHrSamples;

  const StubHcService({
    this.sleepPeriods = const [],
    this.hrSamples = const [],
    this.restingHrSamples = const [],
  });

  @override
  Future<List<SleepPeriod>> readSleepSessions(DateTime start, DateTime end) async => List.from(sleepPeriods);
  @override
  Future<List<HealthSample>> readHeartRateSamples(DateTime start, DateTime end) async => List.from(hrSamples);
  @override
  Future<List<HealthSample>> readRestingHeartRate(DateTime start, DateTime end) async => List.from(restingHrSamples);
  @override
  Future<Set<HealthReadType>> grantedReadTypes() async => {HealthReadType.heartRate, HealthReadType.sleep, HealthReadType.restingHeartRate};
  @override
  Future<List<HealthSample>> readHrvRmssd(DateTime start, DateTime end) async => const [];
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<bool> hasPermissions() async => true;
  @override
  Future<bool> requestReadPermissions() async => true;
  @override
  Future<bool> syncWorkoutSession(
    WorkoutSession session, {
    String? title,
    Map<String, String>? exerciseNames,
  }) async => true;
}

/// Health history fixture with time-range filtering and a sleep-read counter.
class RangedStubHcService extends StubHcService {
  RangedStubHcService({
    this.granted = const {},
    List<SleepPeriod> sleep = const [],
    List<HealthSample> resting = const [],
    List<HealthSample> heartRate = const [],
  }) : super(
         sleepPeriods: sleep,
         restingHrSamples: resting,
         hrSamples: heartRate,
       );

  final Set<HealthReadType> granted;
  int sleepReads = 0;

  @override
  Future<Set<HealthReadType>> grantedReadTypes() async => granted;

  @override
  Future<List<SleepPeriod>> readSleepSessions(
    DateTime start,
    DateTime end,
  ) async {
    sleepReads++;
    return sleepPeriods
        .where(
          (period) => period.end.isAfter(start) && period.start.isBefore(end),
        )
        .toList();
  }

  @override
  Future<List<HealthSample>> readRestingHeartRate(
    DateTime start,
    DateTime end,
  ) async => _within(restingHrSamples, start, end);

  @override
  Future<List<HealthSample>> readHeartRateSamples(
    DateTime start,
    DateTime end,
  ) async => _within(hrSamples, start, end);

  List<HealthSample> _within(
    List<HealthSample> samples,
    DateTime start,
    DateTime end,
  ) => samples
      .where(
        (sample) => !sample.time.isBefore(start) && sample.time.isBefore(end),
      )
      .toList();
}
