import 'dart:math';

import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/metrics.dart';
import 'package:everybit/domain/noise.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/trends.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// Trends and links for numbers that are flat, alone, far apart or huge.

/// Ways that the days of a real person can look. Null is a day without a value.
final _shapes = <String, double? Function(int day, int of, Random r)>{
  'nothing': (_, _, _) => null,
  'the first day only': (i, _, _) => i == 0 ? 3 : null,
  'the last day only': (i, of, _) => i == of - 1 ? 3 : null,
  'two days far apart': (i, of, _) =>
      i == 0 || i == of - 1 ? 1.0 + i % 4 : null,
  'always the same': (_, _, _) => 4,
  'the same and then the same': (i, of, _) => i < of / 2 ? 4 : 5,
  'one odd day': (i, of, _) => i == of ~/ 2 ? 5 : 1,
  'up and down each day': (i, _, _) => i.isEven ? 1 : 5,
  'a steady climb': (i, of, _) => 1 + 4 * i / of,
  'once a week': (i, _, r) => i % 7 == 0 ? 1 + r.nextDouble() * 4 : null,
  'now and then': (_, _, r) => r.nextInt(4) == 0 ? 1.0 + r.nextInt(5) : null,
  'nearly the same': (i, _, _) => 3 + i * 1e-12,
  'with a tail': (i, _, _) => 1 + (i % 3) / 3,
};

void main() {
  final today = LocalDay(2028, 3, 5);

  final trackers = [
    trackerOf('water', TrackerType.amount, unit: 'ml'),
    trackerOf('coffee', TrackerType.amount, unit: 'cup'),
    trackerOf('weight', TrackerType.amount, unit: 'kg'),
    trackerOf('mood', TrackerType.rating),
    trackerOf('out', TrackerType.yesNo),
  ];

  List<DailySummary> daysOf(
    double? Function(int day, int of, Random r) shape,
    int count, {
    double scale = 1,
  }) {
    final log = MadeUpLog();
    final random = Random(9);
    for (var i = 0; i < count; i++) {
      final v = shape(i, count, random);
      if (v == null) continue;
      final day = today.addDays(1 - count + i);
      for (final t in trackers) {
        log.add(
          t,
          day,
          number: switch (t.type) {
            TrackerType.rating => v.roundToDouble(),
            TrackerType.yesNo => v.round().isEven ? 1 : 0,
            _ => v * scale,
          },
        );
      }
      log.health[day] = {for (final m in DayMetric.values) m: v * scale};
    }
    return log.days(today.addDays(1 - count), today, trackers);
  }

  final metrics = <Series>[
    for (final m in DayMetric.values) HealthTrend(m),
    for (final t in trackers) TrackerTrend(t),
  ];

  test('every trend reads well, however the days look', () {
    for (final MapEntry(key: name, value: shape) in _shapes.entries) {
      for (final scale in [.01, 1.0, 70.0, 1e6]) {
        final days = daysOf(shape, 95, scale: scale);
        final rules = ScoreRules.initial;
        for (final m in [...metrics, ScoreTrend(rules, days)]) {
          for (final length in [7, 28, 90]) {
            final t = Trend.of(m, days, length: length);
            final reason = '$name, ${m.id} times $scale over $length days';
            for (final text in [
              t.headline,
              t.detail,
              t.averageText,
              t.daysText,
              t.difference,
              t.leftOutText,
            ]) {
              expectReadable(text, reason);
            }
            expect(t.days.length, lessThanOrEqualTo(length));
            expect(t.points.nonNulls.isEmpty, t.all.count == 0, reason: reason);
            for (final p in t.points.nonNulls) {
              expect(p.value.isFinite, isTrue, reason: reason);
              expectReadable(m.format(p.value), reason);
              expectReadable(m.formatAxis(p.value), reason);
            }
            // Flat numbers never rise or fall.
            if (name == 'always the same' || name == 'nearly the same') {
              expect(t.averageChanged, isFalse, reason: reason);
            }
          }
        }
      }
    }
  });

  test('a rise and its mirror image are told alike', () {
    final random = Random(2);
    final noise = [for (var i = 0; i < 95; i++) random.nextDouble()];
    double? up(int i, int of, Random _) =>
        5000 + (i > of / 2 ? 2000 : 0) + noise[i] * 300;
    double? down(int i, int of, Random _) => up(of - 1 - i, of, random);
    const steps = HealthTrend(DayMetric.restingHeartRate);
    final a = Trend.of(steps, daysOf(up, 95), length: 90);
    final b = Trend.of(steps, daysOf(down, 95), length: 90);
    expect(a.averageChanged, isTrue);
    expect(b.averageChanged, isTrue);
    expect(a.headline, contains(' rose from '));
    expect(b.headline, contains(' fell from '));
    expect(a.difference, endsWith(' higher'));
    expect(b.difference, endsWith(' lower'));
  });

  test('a unit changes nothing about what is clear', () {
    // The same weight in kilograms and in grams.
    final random = Random(6);
    final values = [
      for (var i = 0; i < 95; i++) 70 - i / 30 + random.nextDouble(),
    ];
    for (final length in [28, 90]) {
      bool clear(double scale) {
        final days = daysOf((i, _, _) => values[i], 95, scale: scale);
        final weight = metrics.whereType<TrackerTrend>().firstWhere(
          (m) => m.isReading,
        );
        final c = Trend.of(weight, days, length: length).comparison;
        return c.isClear(atLeast: Trend.needed);
      }

      expect(clear(1), clear(1000), reason: '$length');
    }
  });

  test('chance is measured, and never comes out as no number', () {
    final random = Random(14);
    for (var i = 0; i < 2000; i++) {
      List<DayValue> some(int from) => [
        for (var d = 0; d < random.nextInt(12); d++)
          (
            day: from + d,
            value: random.nextInt(3) == 0
                ? 5
                : random.nextDouble() * pow(10, random.nextInt(9)),
          ),
      ];
      final c = Comparison(some(0), some(20));
      for (final n in [0, 2, 5]) {
        final (clear, unusual) = (
          c.isClear(atLeast: n),
          c.isUnusual(atLeast: n),
        );
        // Two values on each side are the least that can be compared.
        if (min(c.before.count, c.after.count) < max(n, 2)) {
          expect((clear, unusual), (false, false), reason: 'case $i');
        }
        expect(c.isDoubtful(atLeast: n), unusual && !clear, reason: 'case $i');
      }
      if (c.isClear(atLeast: 2)) {
        expect(c.strength, greaterThan(3), reason: 'case $i');
        expect(c.strength.isNaN, isFalse, reason: 'case $i');
      }
    }
  });

  test('days without any ups and downs tell a change from rounding', () {
    List<DayValue> days(int from, double value) => [
      for (var i = 0; i < 7; i++) (day: from + i, value: value),
    ];
    // One cup every day, and then two.
    expect(Comparison(days(0, 1), days(7, 2)).isClear(atLeast: 5), isTrue);
    expect(Comparison(days(0, 2), days(7, 2)).isClear(atLeast: 5), isFalse);
    // The same amount, added up in another order.
    final (a, b) = (.1 + .2 + .3, .3 + .2 + .1);
    expect(a == b, isFalse);
    expect(Comparison(days(0, a), days(7, b)).isClear(atLeast: 5), isFalse);
    expect(Comparison(days(0, a), days(7, b)).isUnusual(atLeast: 5), isFalse);
  });

  group('normal for you', () {
    test('is in order, and within what was measured', () {
      final random = Random(3);
      for (var i = 0; i < 500; i++) {
        final values = [
          for (var n = 14 + random.nextInt(20); n > 0; n--)
            40.0 + random.nextInt(1 + random.nextInt(60)),
        ];
        final r = NormalRange.of(values)!;
        final sorted = [...values]..sort();
        expect(r.low, inInclusiveRange(sorted.first, r.middle));
        expect(r.high, inInclusiveRange(r.middle, sorted.last));
        // About eight in ten days are in it.
        final inside = values.where(
          (v) => v >= r.low - 1e-9 && v <= r.high + 1e-9,
        );
        expect(
          inside.length / values.length,
          greaterThan(.7),
          reason: '$values',
        );
        // The order in which they were measured doesn't matter.
        expect(NormalRange.of(values.reversed)!.middle, r.middle);
      }
    });

    test('of 14 days that were all alike is just that', () {
      final r = NormalRange.of(List.filled(14, 60.0))!;
      expect((r.low, r.middle, r.high, r.count), (60, 60, 60, 14));
      expect(NormalRange.of(List.filled(13, 60.0)), isNull);
    });
  });

  group('links', () {
    /// 91 days in which [did] tells what happened, and [night] what followed.
    LinkResult link(
      bool? Function(int day) did,
      double Function(int day, bool before) night, {
      DayMetric outcome = DayMetric.asleepMinutes,
      Habit? habit,
    }) {
      final log = MadeUpLog();
      final (coffee, water) = (trackers[1], trackers[0]);
      for (var i = 0; i < 91; i++) {
        final day = today.addDays(i - 90);
        final now = did(i);
        if (now != null) log.add(water, day, number: 250);
        if (now ?? false) log.add(coffee, day, number: 1, hour: 16);
        log.health[day] = <DayMetric, double>{
          outcome: night(i, did(i - 1) ?? false),
        };
      }
      return findLink(
        habit ?? Habit.logged(coffee.id),
        outcome,
        log.days(today.addDays(-90), today, trackers),
        trackers,
      );
    }

    test('every result reads well, however the days look', () {
      final habits = <String, bool? Function(int)>{
        'never': (_) => false,
        'always': (_) => true,
        'nobody knows': (_) => null,
        'once': (i) => i == 40,
        'all but once': (i) => i != 40,
        'every other day': (i) => i.isEven,
        'nine days': (i) => i % 10 == 0 && i < 90,
        'from the middle on': (i) => i > 45,
        'every seventh': (i) => i % 7 == 0,
      };
      final nights = <String, double Function(int, bool)>{
        'the same': (_, _) => 420,
        'nothing': (_, _) => 0,
        'far less after it': (_, b) => b ? 1 : 420,
        'one minute less': (i, b) => (b ? 420.0 : 421.0),
        'huge': (i, b) => b ? 1e6 : 0,
      };
      final states = <LinkState>{};
      for (final MapEntry(key: h, value: did) in habits.entries) {
        for (final MapEntry(key: n, value: night) in nights.entries) {
          for (final outcome in linkOutcomes) {
            final r = link(did, night, outcome: outcome);
            final reason = '$h, $n, ${outcome.code}';
            states.add(r.state);
            for (final text in [
              r.headline,
              r.detail,
              r.difference,
              r.withName,
              r.withoutName,
            ]) {
              expectReadable(text, reason);
            }
            if (r.isCompared) {
              expect(r.withHabit.average!.isFinite, isTrue, reason: reason);
              expect(r.withoutHabit.average!.isFinite, isTrue, reason: reason);
              expect(r.withHabit.values.length, greaterThanOrEqualTo(10));
              expect(r.withoutHabit.values.length, greaterThanOrEqualTo(10));
            }
            if (n == 'the same' || n == 'nothing') {
              expect(r.state, isNot(LinkState.clear), reason: reason);
            }
          }
        }
      }
      expect(states, LinkState.values.toSet());
    });

    test('ten days on each side are enough, nine aren’t', () {
      // Pairs next to each other, so that each has its match.
      LinkState state(int pairs) => link(
        (i) => i % 4 > 1 || i >= 90 || i ~/ 4 >= pairs ? null : i.isEven,
        (_, _) => 420,
      ).state;
      expect(state(9), LinkState.tooEarly);
      expect(state(10), isNot(LinkState.tooEarly));
    });

    test('says how many are missing, one or several', () {
      final r = link(
        (i) => i >= 90 || i % 4 > 1 ? null : i % 4 == 0 && i < 33,
        (_, _) => 420,
      );
      expect(r.withHabit.values, hasLength(9));
      expect(r.stillNeededWith, 1);
      expect(r.detail, contains('1 more for “Coffee”'));
    });

    test('saved choices that make no sense become none', () {
      final all = [...trackers, trackerOf('meals', TrackerType.words)];
      LinkChoice read(Object? json) => LinkChoice.decode('$json', all);
      String habit(
        String kind,
        Object? tracker, [
        Object? number,
        Object? tag,
      ]) =>
          '{"outcome":"deep_minutes","habit":{"kind":"$kind","tracker":$tracker,'
          '"number":$number,"tag":$tag}}';
      for (final text in [
        '',
        'null',
        '[]',
        '{"habit":5}',
        habit('logged', '"gone"'),
        habit('logged', 'null'),
        habit('logged', '"mood"'), // a rating is asked for its number
        habit('yes', '"coffee"'),
        habit('at_least', '"coffee"'),
        habit('at_least', '"coffee"', 0),
        habit('at_least', '"coffee"', -1),
        habit('at_least', '"coffee"', '1e999'),
        habit('at_least', '"coffee"', '"2"'),
        habit('at_least', '"meals"', 2),
        habit('rated', '"mood"', 1), // that is every day
        habit('rated', '"mood"', 6),
        habit('after', '"coffee"', -1),
        habit('after', '"coffee"', 1440),
        habit('tag', 'null'),
        habit('tag', 'null', null, '""'),
        habit('tag', 'null', null, 5),
        habit('dreamt', '"coffee"'),
      ]) {
        expect(read(text).habit, isNull, reason: text);
      }
      for (final text in [
        habit('logged', '"meals"'),
        habit('yes', '"out"'),
        habit('at_least', '"coffee"', 2),
        habit('rated', '"mood"', 5),
        habit('after', '"coffee"', 0),
        habit('after', '"coffee"', 1439),
        habit('tag', 'null', null, '"travel"'),
      ]) {
        final choice = read(text);
        expect(choice.habit, isNotNull, reason: text);
        expect(choice.outcome, DayMetric.deepMinutes);
        expect(read(choice.encode()).encode(), choice.encode());
      }
      // A number that isn't offered falls back to sleep.
      expect(read('{"outcome":"steps"}').outcome, DayMetric.asleepMinutes);
    });
  });

  group('numbers side by side', () {
    test('agree with the change that is named between them', () {
      final random = Random(31);
      for (var i = 0; i < 3000; i++) {
        final size = pow(10, random.nextDouble() * 5 - 1).toDouble();
        final a = random.nextDouble() * size, b = random.nextDouble() * size;
        for (final m in metrics) {
          if (m.isYesNo && size > 1) continue;
          final change = m.describeChange(a, b);
          final reason = 'case $i: ${m.id} $a $b';
          final (from, to) = (m.format(a, b), m.format(b, a));
          expectReadable(change, reason);
          expectReadable(from, reason);
          // The same on screen, no change. Another, then one that says so.
          expect(change == null, from == to, reason: '$from, $to, $reason');
          if (change != null) {
            expect(
              change,
              endsWith(
                m is HealthTrend && m.metric.unit == 'min'
                    ? (b > a ? 'longer' : 'shorter')
                    : (b > a ? 'higher' : 'lower'),
              ),
              reason: reason,
            );
          }
          // And back again it is the other way round, by as much.
          final back = m.describeChange(b, a);
          String? amount(String? s) => s?.substring(0, s.lastIndexOf(' '));
          expect(amount(back), amount(change), reason: reason);
        }
      }
    });

    test('of nothing are 0, and never less than that', () {
      for (final m in DayMetric.values) {
        for (final v in [0.0, -0.0, -1e-9]) {
          expect(formatMetric(m, v), startsWith('0'), reason: '$m $v');
        }
      }
    });
  });
}
