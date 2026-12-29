import 'dart:math';

import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/statements.dart';
import 'package:everybit/domain/trends.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

// How often the app would claim something that isn't there, and how often it
// finds something that is. Everything goes through the real rules, with
// made-up days. The random numbers are the same on every run.

const _runs = 300;
const _count = 91;

void main() {
  final today = LocalDay(2026, 12, 26);
  final first = today.addDays(1 - _count);
  bool isWeekend(int i) => first.addDays(i).date.weekday >= DateTime.saturday;

  late Random random;
  setUp(() => random = Random(20261226));
  double bell() {
    var sum = 0.0;
    for (var i = 0; i < 12; i++) {
      sum += random.nextDouble();
    }
    return sum - 6;
  }

  bool chance(double p) => random.nextDouble() < p;

  /// Days that vary by 1 around 0. Each resembles the one before by [alike].
  List<double> noise([double alike = 0]) {
    var x = bell();
    return [
      for (var i = 0; i < _count; i++)
        x = alike * x + sqrt(1 - alike * alike) * bell(),
    ];
  }

  /// [habit] says what you did on a day, and [value] is measured on it.
  LinkState link(
    bool Function(int) habit,
    double Function(int) value, {
    int days = _count,
    DayMetric metric = DayMetric.asleepMinutes,
  }) {
    final s = SampleDays(last: today, count: days)
      ..entries.clear()
      ..health.clear();
    for (var i = _count - days; i < _count; i++) {
      final day = first.addDays(i);
      s.add(s.ateOut, day, 20, number: habit(i) ? 1 : 0);
      s.health[day] = {metric: value(i)};
    }
    return findLink(
      const Habit.yes('ate_out'),
      metric,
      s.days,
      s.trackers,
    ).state;
  }

  ({double clear, double unfair}) links(LinkState Function() one) {
    final all = [for (var i = 0; i < _runs; i++) one()];
    double share(LinkState s) => all.where((x) => x == s).length / _runs;
    expect(share(LinkState.tooEarly), lessThan(.05));
    final r = (
      clear: share(LinkState.clear),
      unfair: share(LinkState.notComparable),
    );
    printOnFailure('$r');
    return r;
  }

  double changes(List<double> Function() make, int length) {
    var found = 0;
    for (var run = 0; run < _runs; run++) {
      final s = SampleDays(last: today, count: _count)
        ..entries.clear()
        ..health.clear();
      for (final (i, v) in make().indexed) {
        s.health[first.addDays(i)] = {DayMetric.restingHeartRate: v};
      }
      final t = Trend.of(
        const HealthTrend(DayMetric.restingHeartRate),
        s.days,
        length: length,
      );
      if (t.hasChanged) found++;
    }
    return found / _runs;
  }

  group('no link is claimed', () {
    test('for a habit that has nothing to do with sleep', () {
      final r = links(() {
        final y = noise();
        return link((_) => chance(.4), (i) => 430 + 40 * y[i]);
      });
      expect(r.clear, lessThan(.04));
      expect(r.unfair, 0);
    });

    test('for a habit started midway, while the heart rate drifts', () {
      for (final drift in [1.5, 3.0]) {
        final r = links(() {
          final y = noise();
          return link(
            (i) => i > _count ~/ 2,
            (i) => 60 + drift * i / 90 + 1.5 * y[i],
            metric: DayMetric.restingHeartRate,
          );
        });
        expect((r.clear, r.unfair), (0, 1));
      }
    });

    test('for a habit that gets more common, while the heart rate drifts', () {
      for (final drift in [1.5, 3.0]) {
        final r = links(() {
          final y = noise();
          return link(
            (i) => chance(.2 + .6 * i / 90),
            (i) => 60 + drift * i / 90 + 1.5 * y[i],
            metric: DayMetric.restingHeartRate,
          );
        });
        expect(r.clear, lessThan(.04));
        expect(r.unfair, lessThan(.05));
      }
    });

    test('for a habit of Fridays and Saturdays, when you sleep in', () {
      for (final longer in [30, 60]) {
        final r = links(() {
          final y = noise();
          return link(
            (i) => chance(isWeekend(i + 1) ? .8 : .2),
            (i) => 430 + 40 * y[i] + (isWeekend(i) ? longer : 0),
          );
        });
        expect(r.clear, lessThan(.04));
      }
    });

    test('for a habit that comes in phases, when nights resemble each '
        'other', () {
      for (final alike in [.5, .7]) {
        final r = links(() {
          final y = noise(alike);
          var on = chance(.5);
          final habit = [
            for (var i = 0; i < _count; i++) on = chance(.8) ? on : !on,
          ];
          return link((i) => habit[i], (i) => 430 + 40 * y[i]);
        });
        expect(r.clear, lessThan(.05));
      }
    });
  });

  test('no link is claimed when you never answer no', () {
    // Water is logged on most days only. Nights after the other days are
    // shorter, whatever you had, as on a bad day you log less.
    for (final (logs, shorter) in [(.9, 0), (.7, 40), (.4, 40)]) {
      var clear = 0, early = 0;
      for (var run = 0; run < _runs; run++) {
        final s = SampleDays(last: today, count: _count)
          ..entries.clear()
          ..health.clear();
        var quiet = false;
        for (var i = 0; i < _count; i++) {
          final day = first.addDays(i);
          s.health[day] = {
            DayMetric.asleepMinutes: 430 + 40 * bell() - (quiet ? shorter : 0),
          };
          quiet = !chance(logs);
          if (!quiet) s.add(s.water, day, 9, number: 250);
          if (chance(.4)) s.add(s.ateOut, day, 20, number: 1);
        }
        final r = findLink(
          const Habit.yes('ate_out'),
          DayMetric.asleepMinutes,
          s.days,
          s.trackers,
        );
        expect(r.silenceIsNo, isTrue);
        if (r.state == LinkState.clear) clear++;
        if (r.state == LinkState.tooEarly) early++;
      }
      expect(clear / _runs, lessThan(.04), reason: '$logs');
      expect(early / _runs, lessThan(.2), reason: '$logs');
    }
  });

  group('a real link is found', () {
    // 28 days, 11 of them with the habit, and nights that vary by 45 minutes.
    double found(int minutes) => links(() {
      final y = noise();
      final habit = ([
        for (var i = 0; i < 28; i++) i,
      ]..shuffle(random)).take(11).map((i) => _count - 29 + i).toSet();
      return link(
        habit.contains,
        (i) => 430 + 45 * y[i] - (habit.contains(i - 1) ? minutes : 0),
        days: 29,
      );
    }).clear;

    test('often after four weeks', () {
      expect(found(0), lessThan(.04));
      expect(found(40), greaterThan(.3));
      expect(found(60), greaterThan(.65));
    });

    test('nearly always after three months', () {
      final r = links(() {
        final y = noise();
        final habit = [for (var i = 0; i < _count; i++) chance(.4)];
        return link(
          (i) => habit[i],
          (i) => 430 + 45 * y[i] - (i > 0 && habit[i - 1] ? 40 : 0),
        );
      });
      expect(r.clear, greaterThan(.8));
    });
  });

  group('how often you do something', () {
    /// How often a change is claimed, and how often it is called usual.
    ({double claimed, double usual}) told(
      double? Function(int i, bool atEnd) Function() make, {
      required int length,
      required bool workout,
    }) {
      var claimed = 0, usual = 0;
      for (var run = 0; run < _runs; run++) {
        final s = SampleDays(last: today, count: _count)
          ..entries.clear()
          ..health.clear();
        final did = make();
        for (var i = 0; i < _count; i++) {
          final day = first.addDays(i);
          final v = did(i, i >= _count - 1 - length ~/ 2);
          if (workout) {
            s.health[day] = {
              DayMetric.steps: 8000,
              if (v == 1) DayMetric.exerciseMinutes: 30 + 20 * bell().abs(),
            };
          } else if (v != null) {
            s.add(s.ateOut, day, 20, number: v);
          }
        }
        final t = Trend.of(
          workout
              ? const HealthTrend(DayMetric.exerciseMinutes)
              : TrackerTrend(s.ateOut),
          s.days,
          length: length,
        );
        if (t.hasChanged) claimed++;
        if (t.headline.endsWith('no clear change') ||
            t.headline.endsWith('about as often as before')) {
          usual++;
        }
      }
      return (claimed: claimed / _runs, usual: usual / _runs);
    }

    double? yesOr(double? no, double share) => chance(share) ? 1 : no;

    test('is hardly ever called a change when it isn’t', () {
      for (final length in [28, 90]) {
        for (final workout in [true, false]) {
          // Without a workout or a yes there is nothing at all.
          for (final share in [.15, .4, .8]) {
            final r = told(
              () =>
                  (_, _) => yesOr(null, share),
              length: length,
              workout: workout,
            );
            expect(r.claimed, lessThan(.04), reason: '$length $share');
            expect(r.usual, greaterThan(.8), reason: '$length $share');
          }
          final phases = told(
            () {
              var on = chance(.5);
              return (_, _) => (on = chance(.75) ? on : !on) ? 1 : null;
            },
            length: length,
            workout: workout,
          );
          expect(phases.claimed, lessThan(.06), reason: '$length in phases');
        }
      }
    });

    test('in Explain, a week with about five days a month is no change', () {
      for (final length in [7, 14]) {
        for (final workout in [true, false]) {
          var claimed = 0;
          for (var run = 0; run < _runs; run++) {
            final s = SampleDays(last: today, count: _count)
              ..entries.clear()
              ..health.clear();
            // In one go, every 24 to 31 days.
            var left = random.nextInt(28);
            for (var i = 0; i < _count; i++) {
              if (--left < 0) left = 23 + random.nextInt(8);
              final day = first.addDays(i);
              if (workout) {
                s.health[day] = {
                  DayMetric.steps: 8000,
                  if (left < 5) DayMetric.exerciseMinutes: 40,
                };
              } else if (left < 5) {
                s.add(s.ateOut, day, 20, number: 1);
              }
            }
            final said = StatementBook(s.days, s.trackers).over(
              workout
                  ? const HealthSubject(DayMetric.exerciseMinutes)
                  : TrackerSubject(s.ateOut),
              length,
            );
            if (said.any((x) => {Change.up, Change.down}.contains(x.change))) {
              claimed++;
            }
          }
          expect(claimed / _runs, lessThan(.03), reason: '$length $workout');
        }
      }
    });

    test('is not taken for a change when only the answers change', () {
      for (final length in [28, 90]) {
        final noMoreNo = told(
          () =>
              (_, atEnd) => yesOr(atEnd ? null : 0, .4),
          length: length,
          workout: false,
        );
        expect(noMoreNo.claimed, lessThan(.04), reason: '$length');
        final lazy = told(
          () =>
              (_, atEnd) => chance(atEnd ? .4 : .9) ? yesOr(0, .4) : null,
          length: length,
          workout: false,
        );
        expect(lazy.claimed, lessThan(.04), reason: '$length');
      }
    });

    test('is found when it is real, or at least not called usual', () {
      for (final workout in [true, false]) {
        for (final (length, least) in [(28, .3), (90, .7)]) {
          final r = told(
            () =>
                (_, atEnd) => yesOr(null, atEnd ? .2 : .7),
            length: length,
            workout: workout,
          );
          expect(r.claimed, greaterThan(least), reason: '$length');
          expect(r.usual, lessThan(.4), reason: '$length');
        }
      }
    });
  });

  test('steady numbers are hardly ever called a change', () {
    for (final length in [28, 90]) {
      for (final alike in [0.0, .5, .7]) {
        final rate = changes(
          () => [for (final x in noise(alike)) 60 + 1.5 * x],
          length,
        );
        expect(rate, lessThan(.06), reason: '$length days, $alike alike');
      }
    }
  });

  group('a weight once a week', () {
    /// How often a change is claimed over 90 days. Weights vary by half a kilo,
    /// and fall by [fall] in all. Not each week has one, or has it on the same
    /// day.
    double claimed({double fall = 0, double alike = 0}) {
      var claimed = 0, tested = 0;
      for (var run = 0; run < _runs; run++) {
        final s = SampleDays(last: today, count: _count)
          ..entries.clear()
          ..health.clear();
        final y = noise(alike);
        final off = random.nextInt(7);
        for (var i = off; i < _count; i += 7) {
          if (chance(.05)) continue;
          final at = min(_count - 1, i + random.nextInt(3));
          final kilos = 80 + .5 * y[at] + fall * (1 - at / (_count - 1));
          s.health[first.addDays(at)] = {
            DayMetric.weight: (kilos * 10).round() / 10,
          };
        }
        final t = Trend.of(
          const HealthTrend(DayMetric.weight),
          s.days,
          length: 90,
        );
        if (t.hasAverages) tested++;
        if (t.hasChanged) {
          claimed++;
          expect(t.headline, matches('^Weight (rose|fell) from'));
        }
      }
      // Weekly values are enough, or this would test nothing.
      expect(tested / _runs, greaterThan(.85));
      return claimed / _runs;
    }

    test('is hardly ever said to change when it doesn’t', () {
      for (final alike in [0.0, .5, .7]) {
        expect(claimed(alike: alike), lessThan(.03), reason: '$alike');
      }
      // Weights that wander for weeks.
      expect(claimed(alike: .95), lessThan(.08));
    });

    test('is said to fall when it does', () {
      expect(claimed(fall: 7), greaterThan(.9));
    });
  });

  test('a real change is found, sudden or slow', () {
    for (final length in [28, 90]) {
      final sudden = changes(() {
        final y = noise(.3);
        return [
          for (var i = 0; i < _count; i++)
            60 + 1.2 * y[i] - (i >= _count - length / 2 ? 3 : 0),
        ];
      }, length);
      expect(sudden, greaterThan(.6), reason: '$length days');
      final slow = changes(() {
        final y = noise(.3);
        return [
          for (var i = 0; i < _count; i++)
            60 + 1.2 * y[i] + 5 * (_count - i) / length,
        ];
      }, length);
      expect(slow, greaterThan(.6), reason: '$length days');
    }
  });
}
