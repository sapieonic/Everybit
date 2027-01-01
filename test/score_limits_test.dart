import 'dart:convert';
import 'dart:math';

import 'package:everybit/data/health_store.dart';
import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/score.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// Your own score has to stay a fair number from 0 to 100, whatever was
// measured and whatever is in the settings.

void main() {
  final day = LocalDay(2027, 3, 1);

  /// Four ordinary weeks, then [now] with [before] on the day before.
  List<DailySummary> days({
    DayNumbers now = const {},
    DayNumbers before = const {},
    DayNumbers usual = const {
      DayMetric.restingHeartRate: 60,
      DayMetric.variability: 50,
      DayMetric.exerciseMinutes: 30,
    },
  }) {
    final log = MadeUpLog();
    for (var i = 2; i <= 28; i++) {
      log.health[day.addDays(-i)] = usual;
    }
    log.health[day.addDays(-1)] = {...usual, ...before};
    log.health[day] = now;
    return log.days(day.addDays(-28), day, []);
  }

  Score score(
    ScoreRules rules, {
    DayNumbers now = const {},
    DayNumbers before = const {},
  }) => Score.of(rules, days(now: now, before: before), day);

  ScoreRules only(ScoreMeasure m, double target) =>
      ScoreRules(on: true, parts: [ScorePart(m, target: target)]);

  DayNumbers whereRead(ScoreMeasure m, double v) => {m.metric: v};

  test('more of a good thing never costs a point', () {
    for (final m in ScoreMeasure.values) {
      final up = m != ScoreMeasure.restingHeartRate;
      final (from, to, step) = switch (m) {
        ScoreMeasure.sleep => (0, 900, 7),
        ScoreMeasure.steps => (0, 50000, 333),
        ScoreMeasure.exercise => (0, 300, 1),
        ScoreMeasure.restingHeartRate => (30, 120, 1),
        ScoreMeasure.variability => (0, 150, 1),
      };
      for (final target in [m.lowest, m.usualTarget, m.highest]) {
        int? last;
        final seen = <int>{};
        for (var v = from; v <= to; v += step) {
          final numbers = whereRead(m, v.toDouble());
          final total = score(
            only(m, target),
            now: m.fromDayBefore ? const {} : numbers,
            before: m.fromDayBefore ? numbers : const {},
          ).total!;
          final reason = '${m.code} $v of $target';
          expect(total, inInclusiveRange(0, 100), reason: reason);
          if (last != null) {
            expect(
              total,
              up ? greaterThanOrEqualTo(last) : lessThanOrEqualTo(last),
              reason: reason,
            );
          }
          last = total;
          seen.add(total);
        }
        // From nothing to everything, or this shows little.
        expect(seen, containsAll([0, 100]), reason: '${m.code} $target');
      }
    }
  });

  test('half of a target is half of the points', () {
    for (final (m, target, v, points) in [
      (ScoreMeasure.sleep, 480.0, 240.0, 50),
      (ScoreMeasure.steps, 8000.0, 2000.0, 25),
      (ScoreMeasure.exercise, 30.0, 10.0, 33),
      // 90% of the usual 50 is 45, and 36 is four fifths of that.
      (ScoreMeasure.variability, 90.0, 36.0, 80),
      (ScoreMeasure.variability, 90.0, 45.0, 100),
      // Up to 61 is fine. Each beat above takes a tenth.
      (ScoreMeasure.restingHeartRate, 1.0, 61.0, 100),
      (ScoreMeasure.restingHeartRate, 1.0, 64.0, 70),
      (ScoreMeasure.restingHeartRate, 1.0, 71.0, 0),
      (ScoreMeasure.restingHeartRate, 0.0, 61.0, 90),
    ]) {
      final numbers = whereRead(m, v);
      final s = score(
        only(m, target),
        now: m.fromDayBefore ? const {} : numbers,
        before: m.fromDayBefore ? numbers : const {},
      );
      expect(s.total, points, reason: '${m.code} $v of $target');
    }
  });

  test('stays within its limits for any rules and any numbers', () {
    final random = Random(21);
    var withScore = 0;
    for (var i = 0; i < 1500; i++) {
      var rules = const ScoreRules(on: true, parts: []);
      for (final m in ScoreMeasure.values) {
        if (random.nextBool()) continue;
        final steps = ((m.highest - m.lowest) / m.step).round();
        rules = rules.withPart(
          m,
          ScorePart(
            m,
            target: m.lowest + random.nextInt(steps + 1) * m.step,
            weight: 1 + random.nextInt(3),
          ),
        );
      }
      DayNumbers numbers() => {
        for (final m in ScoreMeasure.values)
          if (random.nextInt(4) > 0)
            m.metric: [0.0, 1e9, random.nextDouble() * 200][random.nextInt(3)],
      };
      final s = Score.of(
        rules,
        days(
          now: numbers(),
          before: numbers(),
          // Also a normal of nothing at all, which can't be divided by.
          usual: random.nextInt(4) == 0
              ? const {DayMetric.restingHeartRate: 0, DayMetric.variability: 0}
              : const {
                  DayMetric.restingHeartRate: 60,
                  DayMetric.variability: 50,
                },
        ),
        day,
      );
      final reason = 'case $i: ${rules.encode()}';
      expect(s.parts, hasLength(rules.parts.length), reason: reason);
      final counted = s.parts.where((p) => p.counted);
      for (final p in s.parts) {
        expectReadable(p.detail, reason);
        expect(p.outOf == null, p.points == null, reason: reason);
        if (p.points case final points?) {
          expect(points, inInclusiveRange(0, p.outOf!), reason: reason);
        }
      }
      // What each part could give adds up to 100, never 99 or 101.
      if (counted.isNotEmpty) {
        expect(
          counted.fold(0, (sum, p) => sum + p.outOf!),
          100,
          reason: reason,
        );
      }
      int weight(Iterable<ScorePart> of) =>
          of.fold(0, (sum, p) => sum + p.weight);
      final (known, asked) = (
        weight(counted.map((p) => p.part)),
        weight(rules.parts),
      );
      expect(s.total != null, known > 0 && known * 2 >= asked, reason: reason);
      if (s.total case final total?) {
        withScore++;
        expect(
          total,
          counted.fold(0, (sum, p) => sum + p.points!),
          reason: reason,
        );
        expect(total, inInclusiveRange(0, 100), reason: reason);
      }
    }
    expect(withScore, greaterThan(500));
  });

  test('of a day nothing is known about is no score, not a bad one', () {
    final rules = ScoreRules.initial.withOn(true);
    expect(Score.of(rules, const [], day).total, isNull);
    expect(
      Score.of(const ScoreRules(on: true, parts: []), days(), day).total,
      isNull,
    );
    final trend = ScoreTrend(rules, MadeUpLog().days(day.addDays(-9), day, []));
    expect(trend.isEmpty, isTrue);
  });

  test('settings that are damaged, old or from a newer version do no harm', () {
    String rules(Object? parts, [Object? on = true]) =>
        jsonEncode({'on': on, 'parts': parts});
    for (final text in [
      null,
      '',
      '{',
      'null',
      '7',
      '[]',
      '"on"',
      '{}',
      '\u0000',
      '{"on":true}',
      rules(null),
      rules({}),
      rules('sleep'),
    ]) {
      // Nothing to go by: the first rules, and off.
      final r = ScoreRules.decode(text);
      expect(r.encode(), ScoreRules.initial.encode(), reason: text);
      expect(r.on, isFalse);
    }
    for (final (part, target, weight) in [
      ({'measure': 'sleep'}, 450, 2),
      ({'measure': 'sleep', 'target': 480, 'weight': 3}, 480, 3),
      ({'measure': 'sleep', 'target': '480', 'weight': '3'}, 450, 2),
      ({'measure': 'sleep', 'target': 0, 'weight': 0}, 450, 2),
      ({'measure': 'sleep', 'target': -480, 'weight': -1}, 450, 2),
      ({'measure': 'sleep', 'target': 721, 'weight': 4}, 450, 2),
      ({'measure': 'sleep', 'target': 720, 'weight': 1, 'new': []}, 720, 1),
    ]) {
      final r = ScoreRules.decode(
        rules([
          null,
          5,
          {'measure': 'blood_sugar', 'target': 5},
          {'measure': null},
          part,
        ]),
      );
      expect(r.on, isTrue);
      final p = r.parts.single;
      expect(
        (p.measure, p.target, p.weight),
        (ScoreMeasure.sleep, target, weight),
        reason: '$part',
      );
      // Read once, it is saved in a form that reads the same again.
      expect(ScoreRules.decode(r.encode()).encode(), r.encode());
    }
    // 1e999 is more than any number a computer has.
    final huge = ScoreRules.decode(
      '{"on":"yes","parts":[{"measure":"steps","target":1e999}]}',
    );
    expect(huge.on, isFalse);
    expect(huge.parts.single.target, 8000);
  });

  test('every rule can be read at each of its steps', () {
    for (final m in ScoreMeasure.values) {
      expect((m.usualTarget - m.lowest) % m.step, 0, reason: m.code);
      expect((m.highest - m.lowest) % m.step, 0, reason: m.code);
      final said = <String>{};
      for (var t = m.lowest; t <= m.highest; t += m.step) {
        expectReadable(m.explain(t), m.code);
        expectReadable(m.formatTarget(t), m.code);
        expect(said.add(m.formatTarget(t)), isTrue, reason: '${m.code} $t');
      }
    }
  });

  test('a point more or less is said in one word each', () {
    final trend = ScoreTrend(ScoreRules.initial, const []);
    expect(trend.describeChange(70, 71), '1 point higher');
    expect(trend.describeChange(72.4, 70), '2 points lower');
    // Both are shown as 70.
    expect(trend.describeChange(69.6, 70.4), isNull);
  });
}
