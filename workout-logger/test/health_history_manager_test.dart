// Unit tests for HealthHistoryManager (windowing + aggregation).

import 'package:flutter_test/flutter_test.dart';
import 'package:repforge/models/models.dart';
import 'package:repforge/models/sleep_hr_models.dart';
import 'package:repforge/services/interfaces/health_connect_service_interface.dart';
import 'package:repforge/services/managers/health_history_manager.dart';

import 'test_utils/mock_storage_service.dart';
import 'test_utils/stub_health_connect_service.dart';

SleepPeriod _night(
  DateTime end, {
  int deep = 0,
  int rem = 0,
  int light = 0,
  int awake = 0,
}) {
  final total = deep + rem + light;
  return SleepPeriod(
    start: end.subtract(Duration(minutes: total + awake)),
    end: end,
    deepMinutes: deep,
    remMinutes: rem,
    lightMinutes: light,
    awakeMinutes: awake,
  );
}

void main() {
  group('rangeFor / stepBy', () {
    final anchor = DateTime(2026, 6, 14); // a Sunday

    test('day window is the single day', () {
      final r = HealthHistoryManager.rangeFor(anchor, HealthGranularity.day);
      expect(r.start, DateTime(2026, 6, 14));
      expect(r.end, DateTime(2026, 6, 15));
    });

    test('week is the 7 days ending on the anchor', () {
      final r = HealthHistoryManager.rangeFor(anchor, HealthGranularity.week);
      expect(r.start, DateTime(2026, 6, 8));
      expect(r.end, DateTime(2026, 6, 15));
    });

    test('month is the calendar month', () {
      final r = HealthHistoryManager.rangeFor(anchor, HealthGranularity.month);
      expect(r.start, DateTime(2026, 6, 1));
      expect(r.end, DateTime(2026, 7, 1));
    });

    test('year is the calendar year', () {
      final r = HealthHistoryManager.rangeFor(anchor, HealthGranularity.year);
      expect(r.start, DateTime(2026, 1, 1));
      expect(r.end, DateTime(2027, 1, 1));
    });

    test('stepBy moves by the active unit', () {
      expect(HealthHistoryManager.stepBy(anchor, HealthGranularity.day, 1),
          DateTime(2026, 6, 15));
      expect(HealthHistoryManager.stepBy(anchor, HealthGranularity.week, -1),
          DateTime(2026, 6, 7));
      expect(HealthHistoryManager.stepBy(anchor, HealthGranularity.month, 1),
          DateTime(2026, 7, 14));
      expect(HealthHistoryManager.stepBy(anchor, HealthGranularity.year, -1),
          DateTime(2025, 6, 14));
    });
  });

  group('sleepBars', () {
    test(
      'sums fragmented same-night records into one bar and zero-fills',
      () async {
        // Two fragments ending the morning of Jun 14.
        final hc = RangedStubHcService(
          granted: {HealthReadType.sleep},
          sleep: [
            _night(DateTime(2026, 6, 14, 3, 0), deep: 40, rem: 30, light: 60),
            _night(DateTime(2026, 6, 14, 6, 30), deep: 20, rem: 50, light: 90),
          ],
        );
        final mgr = HealthHistoryManager(hc, MockStorageService());

        final bars = await mgr.sleepBars(
          DateTime(2026, 6, 14),
          HealthGranularity.week,
        );
        expect(bars.length, 7);

        final night = bars.firstWhere((b) => b.date == DateTime(2026, 6, 14));
        expect(night.deepMin, 60); // 40 + 20
        expect(night.remMin, 80); // 30 + 50
        expect(night.lightMin, 150); // 60 + 90
        expect(night.totalMinutes, 290);

        // Other nights are zero-filled, keeping a stable 7-slot axis.
        final empty = bars.firstWhere((b) => b.date == DateTime(2026, 6, 10));
        expect(empty.totalMinutes, 0);
        expect(empty.hasStageData, isFalse);
      },
    );

    test('year view returns 12 monthly average bars', () async {
      final hc = RangedStubHcService(
        granted: {HealthReadType.sleep},
        sleep: [
          _night(DateTime(2027, 1, 1, 6), light: 480),
          // Two nights in March averaging to 400 total min.
          _night(DateTime(2026, 3, 10, 6), deep: 60, rem: 60, light: 180), // 300
          _night(DateTime(2026, 3, 20, 6), deep: 100, rem: 100, light: 300), // 500
        ],
      );
      final mgr = HealthHistoryManager(hc, MockStorageService());

      final bars = await mgr.sleepBars(DateTime(2026, 6, 14), HealthGranularity.year);
      expect(bars.length, 12);
      final march = bars[2];
      expect(march.date, DateTime(2026, 3, 1));
      expect(march.totalMinutes, 400); // (300 + 500) / 2
      expect(bars[0].totalMinutes, 0); // January empty
    });
  });

  group('sleepBarsInRange', () {
    test('uses local session end dates across the month and excludes the upper bound', () async {
      final start = DateTime(2026, 6, 1);
      final end = DateTime(2026, 6, 4);
      final mgr = HealthHistoryManager(
        RangedStubHcService(
          granted: {HealthReadType.sleep},
          sleep: [
            _night(end, light: 60),
            _night(DateTime(2026, 6, 2, 0), light: 60),
            _night(DateTime(2026, 6, 3, 8).toUtc(), light: 200),
            _night(DateTime(2026, 6, 1, 6).toUtc(), light: 480),
            _night(start.subtract(const Duration(minutes: 1)), light: 90),
          ],
        ),
        MockStorageService(),
      );

      final bars = await mgr.sleepBarsInRange(start, end);
      expect(bars.map((bar) => bar.date), [
        start,
        DateTime(2026, 6, 2),
        DateTime(2026, 6, 3),
      ]);
      expect(bars.map((bar) => bar.totalMinutes), [480, 60, 200]);
      expect(bars.first.endedAt, DateTime(2026, 6, 1, 6));
    });

    test(
      'counts overlapping records once and retains disjoint fragments',
      () async {
        final day = DateTime(2026, 6, 1);
        final firstEnd = DateTime(2026, 6, 1, 4);
        final overlappingEnd = DateTime(2026, 6, 1, 6);
        final napEnd = DateTime(2026, 6, 1, 16);
        final first = _night(firstEnd, light: 180, awake: 60);
        final mgr = HealthHistoryManager(
          RangedStubHcService(
            granted: {HealthReadType.sleep},
            sleep: [
              _night(napEnd, rem: 30),
              SleepPeriod(start: DateTime(2026, 6, 1, 2), end: overlappingEnd),
              first,
              first,
            ],
          ),
          MockStorageService(),
        );

        final bars = await mgr.sleepBarsInRange(day, DateTime(2026, 6, 2));
        final bar = bars.single;
        expect(bar.totalMinutes, 330);
        expect(bar.lightMin, 180);
        expect(bar.awakeMin, 60);
        expect(bar.remMin, 30);
        expect(bar.endedAt, napEnd);
      },
    );

    test('preserves unstaged time left after removing overlap', () async {
      final date = DateTime(2026, 6, 2);
      final start = DateTime(2026, 6, 1, 22);
      final split = DateTime(2026, 6, 2, 2);
      final end = DateTime(2026, 6, 2, 6);
      final mgr = HealthHistoryManager(
        RangedStubHcService(
          granted: {HealthReadType.sleep},
          sleep: [
            SleepPeriod(
              start: start,
              end: split,
              lightMinutes: 240,
              stageTimeline: [
                SleepStageInterval(start: start, end: split, stage: 'light'),
              ],
            ),
            SleepPeriod(
              start: DateTime(2026, 6, 1, 23),
              end: end,
              deepMinutes: 60,
              stageTimeline: [
                SleepStageInterval(
                  start: date,
                  end: DateTime(2026, 6, 2, 1),
                  stage: 'deep',
                ),
              ],
            ),
          ],
        ),
        MockStorageService(),
      );
      final bar = (await mgr.sleepBarsInRange(
        date,
        DateTime(2026, 6, 3),
      )).single;
      expect(bar.totalMinutes, 480);
      expect(bar.lightMin, 240);
      expect(bar.hasStageData, isFalse);
    });

    test(
      'keeps completed morning sleep when a later nap is in the read',
      () async {
        final date = DateTime(2026, 6, 2);
        final morningEnd = DateTime(2026, 6, 2, 8);
        final mgr = HealthHistoryManager(
          RangedStubHcService(
            granted: {HealthReadType.sleep},
            sleep: [
              _night(morningEnd, light: 420),
              _night(DateTime(2026, 6, 2, 16), light: 60),
            ],
          ),
          MockStorageService(),
        );
        final bars = await mgr.sleepBarsInRange(
          date,
          DateTime(2026, 6, 3),
          completedBy: morningEnd,
        );
        expect(bars.single.totalMinutes, 420);
        expect(bars.single.endedAt, morningEnd);
      },
    );

    test('ignores prior-range overlaps before allocating sleep time', () async {
      final date = DateTime(2026, 6, 2);
      final mgr = HealthHistoryManager(
        RangedStubHcService(
          granted: {HealthReadType.sleep},
          sleep: [
            _night(date.subtract(const Duration(minutes: 1)), light: 90),
            SleepPeriod(
              start: DateTime(2026, 6, 1, 22),
              end: DateTime(2026, 6, 2, 6),
            ),
          ],
        ),
        MockStorageService(),
      );
      final bar = (await mgr.sleepBarsInRange(
        date,
        DateTime(2026, 6, 3),
      )).single;
      expect(bar.totalMinutes, 480);
      expect(bar.lightMin, 0);
    });

    test(
      'deduplicates coverage across midnight and keeps precise stage times',
      () async {
        final start = DateTime(2026, 6, 1, 22);
        final midnight = DateTime(2026, 6, 2);
        final sleepEnd = DateTime(2026, 6, 2, 6);
        final mgr = HealthHistoryManager(
          RangedStubHcService(
            granted: {HealthReadType.sleep},
            sleep: [
              SleepPeriod(
                start: start,
                end: midnight,
                lightMinutes: 120,
                stageTimeline: [
                  SleepStageInterval(start: start, end: midnight, stage: 'light'),
                ],
              ),
              SleepPeriod(
                start: DateTime(2026, 6, 1, 23),
                end: sleepEnd,
                remMinutes: 300,
                deepMinutes: 120,
                stageTimeline: [
                  SleepStageInterval(
                    start: DateTime(2026, 6, 1, 23),
                    end: DateTime(2026, 6, 2, 1),
                    stage: 'deep',
                  ),
                  SleepStageInterval(
                    start: DateTime(2026, 6, 2, 1),
                    end: sleepEnd,
                    stage: 'rem',
                  ),
                ],
              ),
            ],
          ),
          MockStorageService(),
        );

        final bars = await mgr.sleepBarsInRange(midnight, DateTime(2026, 6, 3));
        expect(bars.single.totalMinutes, 480);
        expect(bars.single.deepMin, 60);
        expect(bars.single.remMin, 300);
        expect(bars.single.lightMin, 120);
        expect(bars.single.endedAt, sleepEnd);
      },
    );
  });

  group('sleepBeforeWorkouts', () {
    test(
      'uses completed same-day fragments and retains workout keys',
      () async {
        final date = DateTime(2026, 6, 1);
        final nextDate = DateTime(2026, 6, 2);
        final morning = DateTime(2026, 6, 1, 6).toUtc();
        final evening = DateTime(2026, 6, 1, 18);
        final hc = RangedStubHcService(
          granted: {HealthReadType.sleep},
          sleep: [
            _night(DateTime(2026, 5, 31, 6), deep: 90),
            _night(morning, light: 360),
            SleepPeriod(
              start: DateTime(2026, 6, 1, 14),
              end: DateTime(2026, 6, 1, 15),
            ),
          ],
        );
        final mgr = HealthHistoryManager(hc, MockStorageService());

        final results = await mgr.sleepBeforeWorkouts(
          start: date,
          end: nextDate,
          workoutStarts: [DateTime(2026, 6, 1, 5), morning, evening, nextDate],
        );

      expect(results.keys, [morning, evening]);
      expect(results[morning]!.totalMinutes, 360);
      expect(results[morning]!.deepMin, 0);
      expect(results[morning]!.hasStageData, isTrue);
      expect(results[morning]!.endedAt, morning.toLocal());
      expect(results[evening]!.totalMinutes, 420);
      expect(results[evening]!.hasStageData, isFalse);
      expect(hc.sleepReads, 1);
    });

    test('ignores a later overlap before deciding stage coverage', () async {
      final date = DateTime(2026, 6, 1);
      final start = DateTime(2026, 6, 1, 1);
      final endedAt = DateTime(2026, 6, 1, 5);
      final workout = DateTime(2026, 6, 1, 6);
      final mgr = HealthHistoryManager(
        RangedStubHcService(
          granted: {HealthReadType.sleep},
          sleep: [
            SleepPeriod(start: start, end: endedAt),
            SleepPeriod(
              start: start,
              end: DateTime(2026, 6, 1, 7),
              lightMinutes: 360,
            ),
          ],
        ),
        MockStorageService(),
      );

      final results = await mgr.sleepBeforeWorkouts(
        start: date,
        end: DateTime(2026, 6, 2),
        workoutStarts: [workout],
      );

      expect(results[workout]!.totalMinutes, 240);
      expect(results[workout]!.hasStageData, isFalse);
      expect(results[workout]!.endedAt, endedAt);
    });
  });

  test('overlap across midnight counts the same before a workout', () async {
    final date = DateTime(2026, 6, 2);
    final start = DateTime(2026, 6);
    final end = DateTime(2026, 6, 3);
    final workout = DateTime(2026, 6, 2, 1);
    final mgr = HealthHistoryManager(
      RangedStubHcService(
        granted: {HealthReadType.sleep},
        sleep: [
          SleepPeriod(
            start: DateTime(2026, 6, 1, 22),
            end: DateTime(2026, 6, 1, 23, 50),
          ),
          SleepPeriod(
            start: DateTime(2026, 6, 1, 23),
            end: DateTime(2026, 6, 2, 0, 10),
          ),
        ],
      ),
      MockStorageService(),
    );

    final bars = await mgr.sleepBarsInRange(start, end);
    final before = await mgr.sleepBeforeWorkouts(
      start: start,
      end: end,
      workoutStarts: [workout],
    );

    final total = bars.singleWhere((bar) => bar.date == date).totalMinutes;
    expect(total, 20);
    expect(before[workout]!.totalMinutes, total);
  });

  group('hrBars (week, full-sample path)', () {
    test('builds per-day min/max from HR samples and zero-fills', () async {
      final hc = RangedStubHcService(
        granted: {HealthReadType.heartRate},
        heartRate: [
          HealthSample(time: DateTime(2026, 6, 13, 9), value: 70),
          HealthSample(time: DateTime(2026, 6, 13, 14), value: 120),
          HealthSample(time: DateTime(2026, 6, 13, 22), value: 60),
        ],
      );
      final mgr = HealthHistoryManager(hc, MockStorageService());

      final bars = await mgr.hrBars(DateTime(2026, 6, 14), HealthGranularity.week);
      expect(bars.length, 7);

      final d13 = bars.firstWhere((b) => b.date == DateTime(2026, 6, 13));
      expect(d13.minBpm, 60);
      expect(d13.maxBpm, 120);

      final empty = bars.firstWhere((b) => b.date == DateTime(2026, 6, 9));
      expect(empty.maxBpm, 0);
    });
  });

  group('hrBars (month, resting-HR path)', () {
    test('yields one range bar per day from resting records', () async {
      final hc = RangedStubHcService(
        granted: {HealthReadType.restingHeartRate},
        resting: [
          HealthSample(time: DateTime(2026, 6, 5, 8), value: 56),
          HealthSample(time: DateTime(2026, 6, 5, 9), value: 60),
          HealthSample(time: DateTime(2026, 6, 12, 8), value: 52),
        ],
      );
      final mgr = HealthHistoryManager(hc, MockStorageService());

      final bars = await mgr.hrBars(DateTime(2026, 6, 14), HealthGranularity.month);
      expect(bars.length, 30); // June

      final d5 = bars[4];
      expect(d5.minBpm, 56);
      expect(d5.maxBpm, 60);
      expect(d5.restingBpm, 58); // mean of 56 & 60

      final d1 = bars[0];
      expect(d1.maxBpm, 0); // no data → empty bar
    });
  });
}
