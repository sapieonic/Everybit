import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/day_readings.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_summary.dart';
import 'package:everybit/domain/sleep.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart';

void main() {
  final berlin = CityZone('Europe/Berlin');
  final sums = HealthSummary(berlin);
  final day = LocalDay(2026, 12, 26), next = day.addDays(1);
  DateTime t(int d, int h, [int m = 0]) => berlin.at(2026, 12, d, h, m);

  group('totals', () {
    test('share a record that crosses midnight by time', () {
      final r = saved(
        berlin,
        HealthKind.steps,
        t(26, 23, 30),
        t(27, 0, 15),
        number: 90,
      );
      Map<DayMetric, double> on(LocalDay d) =>
          sums.numbers(d, HealthKind.steps, [r]);
      expect(on(day), {DayMetric.steps: 60});
      expect(on(next), {DayMetric.steps: 30});
      expect(on(next.addDays(1)), isEmpty);
      expect(sums.daysTouchedBy(r), {day, next});
    });

    test('are missing without a record, and 0 with a record of 0', () {
      expect(sums.numbers(day, HealthKind.floors, []), isEmpty);
      final r = saved(
        berlin,
        HealthKind.floors,
        t(26, 9),
        t(26, 10),
        number: 0,
      );
      expect(sums.numbers(day, HealthKind.floors, [r]), {DayMetric.floors: 0});
    });

    test('a record up to midnight gives the next day nothing', () {
      final r = saved(
        berlin,
        HealthKind.calories,
        t(26, 0),
        t(27, 0),
        number: 2100,
      );
      expect(sums.numbers(day, HealthKind.calories, [r]), {
        DayMetric.calories: 2100,
      });
      expect(sums.numbers(next, HealthKind.calories, [r]), isEmpty);
    });

    test('of calories count each moment once, as the longest record', () {
      HealthRecord burned(DateTime from, DateTime to, double kcal) =>
          saved(berlin, HealthKind.calories, from, to, number: kcal);
      double? on(LocalDay d, List<HealthRecord> records) =>
          sums.numbers(d, HealthKind.calories, records)[DayMetric.calories];
      final whole = burned(t(26, 0), t(27, 0), 2300);
      final run = burned(t(26, 18), t(26, 19), 600);
      expect(on(day, [run, whole]), 2300);
      expect(on(day, [burned(t(26, 0), t(27, 0), 2100), whole]), 2300);
      // Next to each other, they are simply added up.
      final hours = [
        for (var h = 0; h < 24; h++) burned(t(26, h), t(26, h + 1), 100),
      ];
      expect(on(day, hours), 2400);
      expect(on(day, [...hours, ...hours]), 2400);
      // A quarter of the second one is new.
      expect(
        on(day, [
          burned(t(26, 9), t(26, 11), 300),
          burned(t(26, 10, 15), t(26, 11, 15), 80),
        ]),
        320,
      );
      // Past midnight, each day has its own share.
      final late = [
        burned(t(26, 22), t(27, 2), 400),
        burned(t(26, 23, 30), t(27, 0, 30), 300),
      ];
      expect(on(day, late), 200);
      expect(on(next, late), 200);
    });

    test('days are 23 and 25 hours long when the clocks change', () {
      for (final (month, d, hours) in [(3, 29, 23), (10, 25, 25)]) {
        final short = LocalDay(2026, month, d);
        final from = berlin.at(2026, month, d);
        final r = saved(
          berlin,
          HealthKind.steps,
          from,
          from.add(Duration(hours: hours + 1)),
          number: hours + 1,
        );
        expect(
          sums.numbers(short, HealthKind.steps, [r])[DayMetric.steps],
          closeTo(hours, 1e-9),
        );
        expect(
          sums.numbers(short.addDays(1), HealthKind.steps, [
            r,
          ])[DayMetric.steps],
          closeTo(1, 1e-9),
        );
      }
    });

    test('after a flight, old steps stay on their day', () {
      final zone = CityZone('Asia/Kolkata');
      final r = saved(
        zone,
        HealthKind.steps,
        zone.at(2026, 12, 26, 1),
        zone.at(2026, 12, 26, 2),
        number: 10,
      );
      zone.city = 'America/New_York';
      expect(HealthSummary(zone).numbers(day, HealthKind.steps, [r]), {
        DayMetric.steps: 10,
      });
    });
  });

  test('two overlapping workouts count their time once', () {
    final a = saved(berlin, HealthKind.exercise, t(26, 23), t(27, 0, 30));
    final b = saved(berlin, HealthKind.exercise, t(26, 23, 30), t(27, 0, 10));
    expect(sums.numbers(day, HealthKind.exercise, [a, b]), {
      DayMetric.exerciseMinutes: 60,
    });
    expect(sums.numbers(next, HealthKind.exercise, [a, b]), {
      DayMetric.exerciseMinutes: 30,
    });
  });

  group('sleep', () {
    final night = saved(
      berlin,
      HealthKind.sleep,
      t(25, 23),
      t(26, 7),
      detail: stages([
        (SleepStage.awake, 20),
        (SleepStage.light, 240),
        (SleepStage.deep, 100),
        (SleepStage.rem, 120),
      ]),
    );

    test('is the night you woke up from, by the rules of the Sleep screen', () {
      final nap = saved(berlin, HealthKind.sleep, t(26, 14), t(26, 14, 30));
      final all = [night, nap];
      final n = sums.numbers(day, HealthKind.sleep, all);
      expect(n, {
        DayMetric.inBedMinutes: 480,
        DayMetric.asleepMinutes: 460,
        DayMetric.awakeMinutes: 20,
        DayMetric.lightMinutes: 240,
        DayMetric.deepMinutes: 100,
        DayMetric.remMinutes: 120,
      });
      final screen = DaySleep.of(all);
      expect(n[DayMetric.asleepMinutes], screen.night!.asleep);
      expect(screen.naps, hasLength(1));
      expect(
        sums.numbers(LocalDay(2026, 12, 25), HealthKind.sleep, all),
        isEmpty,
      );
    });

    test('a day with only a nap has no night', () {
      final nap = saved(berlin, HealthKind.sleep, t(26, 14), t(26, 14, 30));
      expect(sums.numbers(day, HealthKind.sleep, [nap]), isEmpty);
    });

    test('without stages, no stage is made up', () {
      final plain = saved(berlin, HealthKind.sleep, t(25, 23), t(26, 7));
      expect(sums.numbers(day, HealthKind.sleep, [plain]), {
        DayMetric.inBedMinutes: 480,
        DayMetric.asleepMinutes: 480,
      });
      final onlyAwake = saved(
        berlin,
        HealthKind.sleep,
        t(25, 23),
        t(26, 7),
        detail: stages([(SleepStage.awake, 30)]),
      );
      expect(sums.numbers(day, HealthKind.sleep, [onlyAwake]), {
        DayMetric.inBedMinutes: 480,
        DayMetric.asleepMinutes: 450,
        DayMetric.awakeMinutes: 30,
      });
    });

    test('lasts its real length when the clocks change', () {
      final r = saved(
        berlin,
        HealthKind.sleep,
        berlin.at(2026, 3, 28, 23),
        berlin.at(2026, 3, 29, 7),
      );
      expect(
        sums.numbers(LocalDay(2026, 3, 29), HealthKind.sleep, [
          r,
        ])[DayMetric.asleepMinutes],
        7 * 60,
      );
    });

    test('ends when the clock said so, also when the clocks change', () {
      for (final (start, end, day) in [
        (berlin.at(2026, 3, 28, 23), berlin.at(2026, 3, 29, 7), 29),
        (berlin.at(2026, 10, 24, 23), berlin.at(2026, 10, 25, 7), 25),
      ]) {
        final r = saved(berlin, HealthKind.sleep, start, end);
        final night = DaySleep.of([r]).night!;
        expect(night.start.hour, 23);
        expect(night.wokeAt(berlin), DateTime.utc(2026, start.month, day, 7));
        // The day line shows the hours from 04:00 on.
        final line = DayReadings.of(LocalDay(2026, start.month, day), [
          r,
        ], zone: berlin);
        expect(line.asleep.single, (from: 0.0, to: 180.0));
        // After a flight, only the clock at the start is known.
        expect(
          night.wokeAt(CityZone('Asia/Kolkata')),
          night.start.add(end.difference(start)),
        );
      }
    });

    test('an evening part joins the night it belongs to', () {
      LocalDay dayOfEarly(DateTime start, DateTime end, DateTime rest) =>
          sums.daysOfSleep([
            saved(berlin, HealthKind.sleep, rest, t(26, 7), id: 'rest'),
            saved(berlin, HealthKind.sleep, start, end, id: 'early'),
          ])['early']!;
      final evening = LocalDay(2026, 12, 25);
      expect(dayOfEarly(t(25, 20), t(25, 23), t(26, 1)), day);
      expect(dayOfEarly(t(25, 20), t(25, 23), t(26, 5)), day);
      expect(dayOfEarly(t(25, 20), t(25, 23), t(26, 5, 1)), evening);
      // A short sleep only when the rest follows soon.
      expect(dayOfEarly(t(25, 20), t(25, 20, 40), t(25, 22, 40)), day);
      expect(dayOfEarly(t(25, 20), t(25, 20, 40), t(25, 22, 41)), evening);
      // Before 20:00, only a long one.
      expect(dayOfEarly(t(25, 19, 59), t(25, 22, 59), t(26, 1)), day);
      expect(dayOfEarly(t(25, 19, 59), t(25, 22, 58), t(26, 0)), evening);
      expect(dayOfEarly(t(25, 17, 59), t(25, 23), t(26, 1)), evening);
      expect(dayOfEarly(t(25, 19), t(26, 0, 10), t(26, 1)), day);
    });

    test('a day of dozing in bed moves no evening past its own morning', () {
      final days = sums.daysOfSleep([
        for (final (i, (from, to)) in [
          (t(24, 21, 30), t(24, 23, 30)),
          (t(25, 0, 15), t(25, 7)),
          (t(25, 8, 30), t(25, 10, 30)),
          (t(25, 12), t(25, 14)),
          (t(25, 15, 30), t(25, 17, 30)),
          (t(25, 19), t(25, 20, 30)),
          (t(25, 21, 30), t(26, 6)),
        ].indexed)
          saved(berlin, HealthKind.sleep, from, to, id: '$i'),
      ]);
      expect(
        [for (final d in days.values) d.date.day],
        [
          25, 25, 25, 25, 25, 26, 26, //
        ],
      );
    });

    test('readings before midnight belong to the morning after', () {
      final late = saved(
        berlin,
        HealthKind.variability,
        t(25, 23, 30),
        t(25, 23, 30),
        number: 40,
      );
      final early = saved(
        berlin,
        HealthKind.variability,
        t(26, 5),
        t(26, 5),
        number: 60,
      );
      final both = [late, early];
      expect(sums.numbers(day, HealthKind.variability, both, sleep: [night]), {
        DayMetric.variability: 50,
      });
      // With no sleep known, the calendar decides.
      expect(sums.numbers(day, HealthKind.variability, both), {
        DayMetric.variability: 60,
      });
      expect(sums.daysTouchedBy(late), contains(day));
    });
  });

  test('average heart rate weighs each minute the same', () {
    HeartDetail beats(List<(int, double)> s) => HeartDetail([
      for (final (second, bpm) in s) (second: second, bpm: bpm),
    ]);
    final rest = saved(
      berlin,
      HealthKind.heartRate,
      t(26, 23, 58),
      t(27, 0, 1),
      // The last one is after midnight.
      detail: beats([(0, 60), (60, 60), (150, 99)]).encode(),
    );
    final workout = saved(
      berlin,
      HealthKind.heartRate,
      t(26, 9),
      t(26, 9),
      detail: beats([(0, 100), (1, 120), (2, 140), (3, 120)]).encode(),
    );
    final both = [workout, rest];
    expect(sums.numbers(day, HealthKind.heartRate, both), {
      DayMetric.averageHeartRate: 80,
    });
    expect(sums.numbers(next, HealthKind.heartRate, both), {
      DayMetric.averageHeartRate: 99,
    });
  });

  test('a newer weight replaces the last one of the day', () {
    final evening = saved(
      berlin,
      HealthKind.weight,
      t(26, 20),
      t(26, 20),
      number: 71,
    );
    final morning = saved(
      berlin,
      HealthKind.weight,
      t(26, 7),
      t(26, 7),
      number: 70,
    );
    expect(sums.numbers(day, HealthKind.weight, [evening, morning]), {
      DayMetric.weight: 71,
    });
  });

  test('dense heart rate is thinned to one average per minute', () {
    final start = t(26, 9);
    final thin = onePerMinute([
      for (var s = 30; s < 150; s++)
        (at: start.add(Duration(seconds: s)), bpm: s < 60 ? 100 : 120.0),
    ]);
    expect(thin, [
      (at: start.add(const Duration(seconds: 30)), bpm: 100),
      (at: start.add(const Duration(seconds: 60)), bpm: 120),
      (at: start.add(const Duration(seconds: 120)), bpm: 120),
    ]);
  });

  test('every number comes from exactly one kind', () {
    final all = [
      for (final k in HealthKind.values) ...HealthSummary.metricsOf(k),
    ];
    expect(all, unorderedEquals(DayMetric.values));
  });
}
