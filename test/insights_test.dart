import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/day_readings.dart';
import 'package:everybit/domain/explain_topics.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/metrics.dart';
import 'package:everybit/domain/noise.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/sleep.dart';
import 'package:everybit/domain/statements.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/trends.dart';
import 'package:everybit/ui/insight_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'sample_days.dart';

void main() {
  final today = LocalDay(2026, 12, 26);
  SampleDays sample({
    int seed = 1,
    int count = 60,
    double coffee = 0,
    double pulse = 0,
  }) => SampleDays(
    last: today,
    seed: seed,
    count: count,
    lateCoffeeCosts: coffee,
    pulseTrend: pulse,
  );

  /// Days with nothing in them, for tests that fill in only what matters.
  SampleDays blank({int count = 60}) => sample(count: count)
    ..entries.clear()
    ..health.clear();

  group('average heart rate', () {
    const heart = DayMetric.averageHeartRate;

    /// The last 60 days: 71 with the night in it, 77 without.
    SampleDays worn(bool Function(int back) atNight) {
      final s = blank();
      for (var back = 0; back < 60; back++) {
        s.health[today.addDays(-back)] = {
          DayMetric.steps: 7000,
          heart: atNight(back) ? 71 : 77,
          if (atNight(back)) DayMetric.asleepMinutes: 430,
        };
      }
      return s;
    }

    Trend trend(SampleDays s) =>
        Trend.of(const HealthTrend(heart), s.days, length: 28);

    test('of a day without the night is not compared with whole days', () {
      final s = worn((back) => back != 3 && back != 4);
      final t = trend(s);
      expect(t.average, 71);
      expect(t.all.count, 26);
      expect(
        t.leftOutText,
        '2 days without the night are left out, because waking hours alone '
        'can’t be compared with a whole day.',
      );
      // The number itself is still there for anyone who asks about that day.
      final day = today.addDays(-3);
      final d = s.days.singleWhere((d) => d.day == day);
      expect((d.health[heart], d.leftOut[heart]), (null, 77));
      expect(d.health[DayMetric.steps], 7000);
      expect(
        StatementBook(
          s.days,
          s.trackers,
        ).onDay(const HealthSubject(heart), day)!.text,
        contains('77'),
      );
      expect(
        Trend.of(
          const HealthTrend(DayMetric.steps),
          s.days,
          length: 28,
        ).leftOutText,
        isNull,
      );
    });

    test('is compared as it is when the watch is never worn at night', () {
      final t = trend(worn((_) => false));
      expect((t.average, t.all.count, t.leftOutText), (77, 28, null));
      // Then a day with a night is the odd one.
      final one = trend(worn((back) => back == 9));
      expect((one.average, one.all.count), (77, 27));
      expect(
        one.leftOutText,
        '1 day with the night is left out, because the other days only have '
        'waking hours.',
      );
    });

    test('stays when wearing the watch at night begins or ends', () {
      final t = trend(worn((back) => back <= 14));
      expect((t.all.count, t.leftOutText), (28, null));
      // Too few days to call any of them odd.
      final s = blank(count: 3);
      s.health[today.addDays(-1)] = {heart: 71, DayMetric.asleepMinutes: 430};
      s.health[today.addDays(-2)] = {heart: 77};
      expect(s.days.map((d) => d.health[heart]), [77, 71, null]);
    });
  });

  group('daily summary', () {
    test('joins results, health numbers, tags, words and notes by day', () {
      final s = blank(count: 3);
      s.health[today] = {DayMetric.steps: 5000};
      s.add(s.water, today, 9, number: 250);
      s.add(s.water, today, 23, number: 500);
      s.add(s.meals, today, 13, words: 'Dosa', tags: ['outside food']);
      // Half past midnight still belongs to the day before.
      s.add(s.coffee, today.addDays(-1), 0, minute: 30, number: 1);
      final days = s.days;
      expect(days.map((d) => d.day), [
        today.addDays(-2),
        today.addDays(-1),
        today,
      ]);
      expect(days[2].trackers['water']!.total, 750);
      expect(days[2].trackers.containsKey('coffee'), isFalse);
      expect(days[2].health[DayMetric.steps], 5000);
      expect(
        [days[2].tags, days[2].words],
        [
          {'outside food'},
          ['Dosa'],
        ],
      );
      expect(days[1].trackers['coffee']!.total, 1);
      expect(
        minuteOfDay(days[1].trackers['coffee']!.entries.single),
        20 * 60 + 30,
      );
      expect(days[0].loggedAnything, isFalse);
      expect(days[0].health, isEmpty);
    });
  });

  group('comparison', () {
    test(
      'a big gap in steady days is clear, the same gap in wild ones not',
      () {
        final steady = [for (var i = 0; i < 10; i++) 100.0 + i % 2];
        final wild = [for (var i = 0; i < 10; i++) 100.0 + 40 * (i % 2)];
        Iterable<DayValue> from(int day, List<double> v) =>
            v.indexed.map((x) => (day: day + x.$1, value: x.$2));
        Comparison moved(List<double> v, {double by = 10}) =>
            Comparison(from(0, v), from(v.length, [for (final x in v) x + by]));
        expect(moved(steady).isClear(atLeast: 10), isTrue);
        expect(moved(wild).isClear(atLeast: 10), isFalse);
        expect(moved(steady).isClear(atLeast: 11), isFalse);
        expect(moved(steady, by: 0).isClear(atLeast: 10), isFalse);
        expect(Comparison([], []).isClear(atLeast: 0), isFalse);
      },
    );

    test('days that resemble their neighbours need a bigger gap', () {
      // The same values on both sides, once shuffled and once in phases.
      Comparison both(List<double> v) => Comparison(
        [for (final (i, x) in v.indexed) (day: i, value: x)],
        [for (final (i, x) in v.indexed) (day: 40 + i, value: x + 1)],
      );
      final mixed = [for (var i = 0; i < 20; i++) (i % 2).toDouble()];
      final phases = [for (var i = 0; i < 20; i++) (i ~/ 5 % 2).toDouble()];
      expect(both(mixed).isClear(atLeast: 5), isTrue);
      expect(both(phases).isClear(atLeast: 5), isFalse);
    });

    test('chance alone is hardly ever called a link or a change', () {
      var links = 0, changes = 0;
      const runs = 400;
      for (var seed = 0; seed < runs; seed++) {
        // Neighbouring seeds make similar numbers, so they are spread out.
        final s = sample(seed: seed * 7919);
        final r = findLink(
          Habit.after('coffee', 15 * 60),
          DayMetric.asleepMinutes,
          s.days,
          s.trackers,
        );
        expect(r.stillNeededWith + r.stillNeededWithout, 0);
        if (r.state == LinkState.clear) links++;
        final t = Trend.of(
          const HealthTrend(DayMetric.asleepMinutes),
          s.days,
          length: 28,
        );
        expect(t.enoughToCompare, isTrue);
        if (t.hasChanged) changes++;
      }
      expect(links, lessThan(runs * .03));
      expect(changes, lessThan(runs * .025));
    });

    test('a real effect of the size in the plan is found', () {
      var found = 0;
      for (var seed = 0; seed < 100; seed++) {
        final s = sample(seed: seed, coffee: 50);
        final r = findLink(
          Habit.after('coffee', 15 * 60),
          DayMetric.asleepMinutes,
          s.days,
          s.trackers,
        );
        if (r.state != LinkState.clear) continue;
        found++;
        expect(r.withHabit.average!, lessThan(r.withoutHabit.average!));
        expect(r.headline, contains('less the night after'));
      }
      expect(found, greaterThan(90));
    });
  });

  group('links', () {
    /// The nights that counted, told apart by a different length for each day.
    List<List<double>> nights(SampleDays s, Habit habit) {
      s.health.addAll({
        for (var i = 0; i < s.count; i++)
          s.first.addDays(i): {DayMetric.asleepMinutes: i.toDouble()},
      });
      final r = findLink(habit, DayMetric.asleepMinutes, s.days, s.trackers);
      return [r.withHabit.values, r.withoutHabit.values];
    }

    test('a day is compared with the night you wake from the day after', () {
      final s = blank(count: 6);
      for (var i = 0; i < 6; i++) {
        s.add(s.water, s.first.addDays(i), 9, number: 250);
      }
      s.add(s.coffee, s.first, 10, number: 1);
      // At 00:30 on the calendar day after, so still day 2, before the sleep
      // that ends on day 3.
      s.add(s.coffee, s.first.addDays(2), 0, minute: 30, number: 1);
      // 03:59 is the last minute of day 3, 04:00 would be the first of day 4.
      s.add(s.coffee, s.first.addDays(3), 3, minute: 59, number: 1);
      expect(s.entries.last.at.toLocal().day, s.first.addDays(4).date.day);
      // Coffee today has no night yet.
      s.add(s.coffee, today, 10, number: 1);
      expect(nights(s, const Habit.logged('coffee')), [
        [1, 3, 4],
        [2, 5],
      ]);
    });

    test('after a time runs along the 04:00 day', () {
      final s = blank(count: 6);
      for (var i = 0; i < 6; i++) {
        s.add(s.water, s.first.addDays(i), 9, number: 250);
      }
      s.add(s.coffee, s.first, 14, minute: 59, number: 1);
      s.add(s.coffee, s.first.addDays(1), 15, number: 1);
      s.add(s.coffee, s.first.addDays(2), 0, minute: 30, number: 1);
      expect(nights(s, Habit.after('coffee', 15 * 60)), [
        [2, 3],
        [1, 4, 5],
      ]);
      expect(nights(s, Habit.after('coffee', 0)), [
        [3],
        [1, 2, 4, 5],
      ]);
    });

    test('days without any entry are neither with nor without', () {
      final s = blank(count: 6);
      s.add(s.coffee, s.first, 10, number: 1);
      s.add(s.water, s.first.addDays(2), 10, number: 250);
      expect(nights(s, const Habit.logged('coffee')), [
        [1],
        [3],
      ]);
      expect(nights(s, const Habit.atLeast('coffee', 2)), [
        isEmpty,
        [1, 3],
      ]);
    });

    test('yes/no and ratings need an answer', () {
      final s = blank(count: 6);
      for (var i = 0; i < 6; i++) {
        s.add(s.water, s.first.addDays(i), 9, number: 250);
      }
      s.add(s.ateOut, s.first, 20, number: 1);
      s.add(s.ateOut, s.first.addDays(3), 20, number: 0);
      s.add(s.mood, s.first, 20, number: 4);
      s.add(s.mood, s.first.addDays(1), 20, number: 2);
      expect(nights(s, const Habit.yes('ate_out')), [
        [1],
        [4],
      ]);
      expect(nights(s, const Habit.rated('mood', 4)), [
        [1],
        [2],
      ]);
    });

    test('without a single no, days with other entries count as a no', () {
      SampleDays yesOnly() {
        final s = blank(count: 6);
        for (var i = 0; i < 4; i++) {
          s.add(s.water, s.first.addDays(i), 9, number: 250);
        }
        s.add(s.ateOut, s.first.addDays(1), 20, number: 1);
        // Alone on its day, so nobody knows what days like it are like.
        s.add(s.ateOut, s.first.addDays(4), 20, number: 1);
        return s;
      }

      final s = yesOnly();
      expect(nights(s, const Habit.yes('ate_out')), [
        [2],
        [1, 3, 4],
      ]);
      final r = findLink(
        const Habit.yes('ate_out'),
        DayMetric.asleepMinutes,
        s.days,
        s.trackers,
      );
      expect(r.detail, contains('You never answer no. So each day'));
      expect(topicFromLink(r).text, contains('You never answer no.'));

      // One no, even today, and a day without an answer can be either.
      final no = yesOnly();
      no.add(no.ateOut, today, 20, number: 0);
      expect(nights(no, const Habit.yes('ate_out')), [
        [2, 5],
        isEmpty,
      ]);
      // A rating is never guessed.
      s.add(s.mood, s.first, 20, number: 4);
      expect(nights(s, const Habit.rated('mood', 4)), [
        [1],
        isEmpty,
      ]);
    });

    test('a daily habit starts with a time, else an amount', () {
      /// Coffee each day, one more at 16:00 and two at noon on some days.
      (SampleDays, Habit) start({
        bool Function(int ago)? late,
        bool Function(int ago)? double,
        bool Function(int ago)? had,
        int count = 60,
        DayMetric outcome = DayMetric.asleepMinutes,
      }) {
        final s = blank(count: count);
        for (var ago = 0; ago < count; ago++) {
          final day = today.addDays(-ago);
          s.add(s.water, day, 9, number: 250);
          if (had?.call(ago) ?? true) s.add(s.coffee, day, 8, number: 1);
          if (late?.call(ago) ?? false) s.add(s.coffee, day, 16, number: 1);
          if (double?.call(ago) ?? false) s.add(s.coffee, day, 12, number: 2);
          s.health[day] = {DayMetric.asleepMinutes: 430};
        }
        return (s, startingHabit(s.coffee, outcome, s.days, s.trackers));
      }

      String of((SampleDays, Habit) x) => x.$2.names(x.$1.trackers, clock24).$1;
      expect(of(start(late: (ago) => ago.isEven)), 'Coffee after 15:00');
      expect(of(start(double: (ago) => ago.isEven)), 'Coffee, 3 cups or more');
      // Nothing to choose from, so it starts as ever.
      expect(of(start()), 'Coffee');
      // On half of the days, on nine of ten, and too early to call it daily.
      expect(
        of(start(late: (ago) => ago.isEven, had: (ago) => ago % 4 < 2)),
        'Coffee',
      );
      expect(of(start(late: (ago) => ago.isEven, count: 9)), 'Coffee');

      final (s, _) = start(late: (ago) => ago.isEven);
      final r = findLink(
        const Habit.logged('coffee'),
        DayMetric.asleepMinutes,
        s.days,
        s.trackers,
      );
      expect((r.isNearlyAlways, r.headline), (true, 'Too few days without it'));
      expect(
        r.detail,
        'This was so on 59 of 59 days. A fair comparison needs 10 days without '
        'it.',
      );
    });

    test('where a daily habit starts doesn’t depend on what it shows', () {
      // Late coffee costs an hour or nothing, or the amount does.
      final chosen = {
        for (final cost in [0.0, 60.0])
          for (var seed = 0; seed < 20; seed++)
            () {
              final s = sample(seed: seed, coffee: cost);
              final h = startingHabit(
                s.coffee,
                DayMetric.asleepMinutes,
                s.days,
                s.trackers,
              );
              return (h.kind, h.number);
            }(),
      };
      expect(chosen, {(HabitKind.after, 900.0)});
    });

    test('amounts add up over the day, and 0.1 + 0.2 reaches 0.3', () {
      final s = blank(count: 4);
      s.add(s.coffee, s.first, 9, number: .1);
      s.add(s.coffee, s.first, 12, number: .2);
      s.add(s.coffee, s.first.addDays(1), 9, number: .2);
      expect(nights(s, const Habit.atLeast('coffee', .3)), [
        [1],
        [2],
      ]);
    });

    test('a tag counts only from its first use', () {
      final s = blank(count: 6);
      for (var i = 0; i < 6; i++) {
        s.add(
          s.meals,
          s.first.addDays(i),
          13,
          words: 'Lunch',
          tags: [if (i == 2) 'outside food'],
        );
      }
      expect(nights(s, const Habit.tag('outside food')), [
        [3],
        [4, 5],
      ]);
    });

    test(
      'time before a tracker was made or after it was hidden is unknown',
      () {
        final s = blank(count: 6);
        for (var i = 0; i < 6; i++) {
          s.add(s.water, s.first.addDays(i), 9, number: 250);
        }
        s.add(s.coffee, s.first.addDays(3), 9, number: 1);
        final made = s.first.addDays(2).wallAt(12, 0);
        s.trackers[1] = s.coffee.copyWith(
          createdAt: Moment.fromPhoneWall(made).utc,
        );
        expect(nights(s, const Habit.logged('coffee')), [
          [4],
          [3, 5],
        ]);
        s.trackers[1] = s.trackers[1].copyWith(hidden: true);
        expect(nights(s, const Habit.logged('coffee')), [
          [4],
          [3],
        ]);
      },
    );

    test('says how many days are missing until both sides have ten', () {
      // 21 days make 20 pairs of a day and its night: 10 with and 10 without.
      LinkResult result(int count) {
        final s = blank(count: count);
        for (var i = 0; i < count; i++) {
          final day = s.first.addDays(i);
          s.add(s.water, day, 9, number: 250);
          if (i.isEven) s.add(s.coffee, day, 9, number: 1);
          // Far apart, so only the number of days can hold the claim back.
          s.health[day] = {DayMetric.asleepMinutes: i.isEven ? 420 : 300};
        }
        return findLink(
          const Habit.logged('coffee'),
          DayMetric.asleepMinutes,
          s.days,
          s.trackers,
        );
      }

      final early = result(20);
      expect(early.state, LinkState.tooEarly);
      expect((early.withHabit.count, early.withoutHabit.count), (10, 9));
      expect(early.headline, 'Too early to say');
      expect(early.detail, endsWith('Still needed: 1 more for “No coffee”.'));
      final enough = result(21);
      expect(enough.state, LinkState.clear);
      expect(enough.headline, 'You slept 2 h less the night after');
    });

    /// Coffee on the days that [had] says, and a number for each day.
    LinkResult compare(
      bool Function(LocalDay) had,
      double Function(LocalDay) value, {
      DayMetric metric = DayMetric.asleepMinutes,
      int count = 91,
    }) {
      final s = blank(count: count);
      for (var i = 0; i < count; i++) {
        final day = s.first.addDays(i);
        s.add(s.water, day, 9, number: 250);
        if (had(day)) s.add(s.coffee, day, 9, number: 1);
        s.health[day] = {metric: value(day)};
      }
      return findLink(const Habit.logged('coffee'), metric, s.days, s.trackers);
    }

    test('a habit of weekends or of one stretch can’t be judged', () {
      bool freeNight(LocalDay d) =>
          d.date.weekday == DateTime.friday ||
          d.date.weekday == DateTime.saturday;
      double sleep(LocalDay d) => freeNight(d.addDays(-1)) ? 500 : 430;
      final weekends = compare(freeNight, sleep);
      expect(weekends.state, LinkState.notComparable);
      expect(weekends.headline, 'Can’t be compared fairly');
      expect(weekends.detail, startsWith('This was mostly at weekends'));
      expect(
        (weekends.withHabit.count, weekends.withHabit.average),
        (25, null),
      );
      expect(weekends.difference, isNull);
      final work = compare((d) => !freeNight(d), sleep);
      expect(work.detail, startsWith('This was mostly on weekdays'));
      final started = compare(
        (d) => today.daysSince(d) < 45,
        (d) => 430 + today.daysSince(d) / 2,
      );
      expect(started.state, LinkState.notComparable);
      expect(started.detail, contains('mostly in different weeks'));
      final topic = topicFromLink(weekends);
      expect(topic.text, contains(weekends.detail));
      expect(topic.text, isNot(contains('average was')));
    });

    test('nights are averaged with their match, and others left out', () {
      // Slow drift of a minute a day. Coffee every other day, but in the last
      // two weeks every day. Without matching, those would pull it down.
      final r = compare(
        (d) => today.daysSince(d) <= 14 || today.daysSince(d).isEven,
        (d) => 400.0 + today.daysSince(d) - (d.date.day % 2) * .01,
        count: 57,
      );
      expect(r.withHabit.values, hasLength(35));
      expect((r.withHabit.count, r.withoutHabit.count), (21, 21));
      expect(r.state, LinkState.noClearGap);
      expect(
        (r.withHabit.average! - r.withoutHabit.average!).abs(),
        lessThan(1.5),
      );
    });

    test('the gap is the one between the averages on screen', () {
      // 60.4 and 57.6 are 2.8 apart, but on screen that is 60 and 58.
      final r = compare(
        (d) => today.daysSince(d).isEven,
        (d) => today.daysSince(d.addDays(-1)).isEven ? 57.6 : 60.4,
        metric: DayMetric.restingHeartRate,
      );
      expect(r.withHabit.average, closeTo(57.6, 1e-9));
      expect(r.withoutHabit.average, closeTo(60.4, 1e-9));
      expect(r.headline, 'Resting heart rate was 2 bpm lower the day after');
      expect(r.difference, '2 bpm lower');
      expect(
        topicFromLink(r).text,
        contains(
          'The average was 58 bpm after 45 days with “Coffee”, and 60 bpm '
          'after 44 days with “No coffee”',
        ),
      );
    });

    test('averages that look the same are never called a link', () {
      // A steady gap of .2 is far more than chance, but both say 60 bpm.
      final r = compare(
        (d) => today.daysSince(d).isEven,
        (d) => today.daysSince(d.addDays(-1)).isEven ? 59.9 : 60.1,
        metric: DayMetric.restingHeartRate,
      );
      expect(r.withHabit.average, closeTo(59.9, 1e-9));
      expect(r.withoutHabit.average, closeTo(60.1, 1e-9));
      expect((r.state, r.difference), (LinkState.noClearGap, null));
      expect(r.detail, 'Both averages are the same on these days.');
    });

    test('only the last 90 nights count', () {
      final s = blank(count: 120);
      for (var i = 0; i < 120; i++) {
        s.add(s.coffee, s.first.addDays(i), 9, number: 1);
      }
      final [yes, no] = nights(s, const Habit.logged('coffee'));
      expect((yes.length, yes.first, yes.last, no.length), (90, 30, 119, 0));
    });

    test('the choice survives saving, and nonsense becomes no choice', () {
      final s = sample(count: 2);
      for (final h in [
        const Habit.logged('coffee'),
        const Habit.atLeast('water', 2000),
        const Habit.rated('mood', 4),
        const Habit.yes('ate_out'),
        Habit.after('meals', 21 * 60 + 30),
        const Habit.tag('late'),
      ]) {
        final choice = LinkChoice(habit: h, outcome: DayMetric.variability);
        final back = LinkChoice.decode(choice.encode(), s.trackers);
        expect(back.encode(), choice.encode());
        expect(back.habit, isNotNull);
      }
      for (final text in [
        null,
        '',
        '[]',
        '{"habit":3,"outcome":7}',
        '{"habit":{"kind":"logged","tracker":"gone"},"outcome":"steps"}',
        '{"habit":{"kind":"yes","tracker":"coffee"}}',
        '{"habit":{"kind":"after","tracker":"coffee","number":-5}}',
        '{"habit":{"kind":"at_least","tracker":"coffee","number":"x"}}',
      ]) {
        final c = LinkChoice.decode(text, s.trackers);
        expect(
          (c.habit, c.outcome),
          (null, DayMetric.asleepMinutes),
          reason: text,
        );
      }
    });

    test('names read well', () {
      final s = blank(count: 1);
      (String, String) names(Habit h) => h.names(s.trackers, clock24);
      expect(names(Habit.after('coffee', 15 * 60)), (
        'Coffee after 15:00',
        'No coffee after 15:00',
      ));
      expect(names(const Habit.atLeast('water', 2000)), (
        'Water, 2 L or more',
        'Water, under 2 L',
      ));
      expect(lowerFirst('B12'), 'B12');
      expect(lowerFirst('REM sleep'), 'REM sleep');
    });
  });

  group('trends', () {
    const pulse = HealthTrend(DayMetric.restingHeartRate);

    test('a steady fall is told with its two averages', () {
      final t = Trend.of(pulse, sample(pulse: -14).days, length: 28);
      expect(t.hasChanged, isTrue);
      expect(
        t.headline,
        matches(r'^Resting heart rate fell from \d\d bpm to \d\d bpm$'),
      );
      expect(t.days.last.day, today);
      expect(t.days, hasLength(28));
    });

    test('the change is the one between the averages on screen', () {
      final s = blank(count: 95);
      for (var i = 0; i < 28; i++) {
        s.health[today.addDays(-i)] = {
          DayMetric.restingHeartRate: i < 14 ? 57.6 : 60.4,
        };
      }
      final t = Trend.of(pulse, s.days, length: 28);
      expect(t.headline, 'Resting heart rate fell from 60 bpm to 58 bpm');
      expect(t.difference, '2 bpm lower');
      expect(
        topicFromTrend(pulse, s.days, s.trackers, length: 28).text,
        'On an average day in the last 14 days, your resting heart rate was 58 '
        'bpm (14 days recorded). In the first 14 of the last 28 days, it was '
        '60 bpm (14 days recorded). That is 2 bpm lower now, a bigger gap than '
        'your usual ups and downs.',
      );
    });

    group('a reading', () {
      /// A weight every [every] days, from 90 days ago to yesterday.
      (SampleDays, Tracker) weights(
        double Function(int ago) kilos, {
        int every = 7,
      }) {
        final s = blank(count: 119);
        final t = s.tracker('weight', TrackerType.amount, unit: 'kg');
        s.trackers.add(t);
        for (var ago = 1 + 89 ~/ every * every; ago > 0; ago -= every) {
          s.add(t, today.addDays(-ago), 8, number: kilos(ago));
        }
        return (s, t);
      }

      double falling(int ago) =>
          ((80 + 7.2 * (ago - 1) / 84) * 10).round() / 10;

      test('once a week tells the first and the last, and that it fell', () {
        final (s, t) = weights(falling);
        final trend = Trend.of(TrackerTrend(t), s.days, length: 90);
        expect(trend.headline, 'Weight fell from 87.2 kg to 80 kg');
        expect(
          trend.detail,
          '87.2 kg on 2 Oct and 80 kg on 25 Dec. On average it was 85.7 kg in '
          'the first 45 days and 81.8 kg in the last 45. The gap is bigger '
          'than your usual ups and downs.',
        );
        expect(trend.averageText, 'Average 83.6 kg, from 13 of 90 days');
        // Explain says the same.
        final topic = topicFromTrend(
          TrackerTrend(t),
          s.days,
          s.trackers,
          length: 90,
        );
        expect(
          topic.statements.single.text,
          '${trend.headline}. ${trend.detail}',
        );
        // The same from a scale.
        for (final e in s.entries) {
          s.health[e.day] = {DayMetric.weight: e.number!};
        }
        expect(
          Trend.of(
            const HealthTrend(DayMetric.weight),
            s.days,
            length: 90,
          ).headline,
          'Weight fell from 87.2 kg to 80 kg',
        );
      });

      test('with too few values gives only the two, and no claim', () {
        final (s, t) = weights(falling);
        for (final (length, headline, detail) in [
          (
            28,
            'Weight: 81.8 kg, then 80 kg',
            '81.8 kg on 4 Dec and 80 kg on 25 Dec. There are too few values to '
                'say whether that is a change or only ups and downs. Each half '
                'of this time needs 5.',
          ),
          (7, 'Weight: 80 kg', 'The only value in this time, from 25 Dec.'),
        ]) {
          final trend = Trend.of(TrackerTrend(t), s.days, length: length);
          expect((trend.headline, trend.detail), (headline, detail));
          expect(trend.hasChanged, isFalse);
        }
        final (same, u) = weights((_) => 80);
        expect(
          Trend.of(TrackerTrend(u), same.days, length: 28).headline,
          'Weight: 80 kg, as at the start',
        );
      });

      test('that goes up and down is not called a change', () {
        final (s, t) = weights((ago) => (ago ~/ 7).isEven ? 81.2 : 80);
        final trend = Trend.of(TrackerTrend(t), s.days, length: 90);
        expect(trend.headline, 'Weight: no clear change');
        expect(trend.detail, contains(' on 2 Oct and '));
        expect(
          trend.detail,
          endsWith('no more than your usual ups and downs.'),
        );
      });

      test('of today counts, and one odd day doesn’t turn it around', () {
        final (s, t) = weights(falling, every: 1);
        s.add(t, today, 8, number: 88);
        final trend = Trend.of(TrackerTrend(t), s.days, length: 90);
        expect(trend.days.last.day, today);
        expect(trend.detail, contains('88 kg on 26 Dec'));
        expect(trend.headline, matches(r'^Weight fell from 85\.\d kg to 8'));
      });
    });

    test('ups and downs are only spoken of when the values were compared', () {
      // A long run each week, that gets longer and longer.
      final s = blank(count: 119);
      final run = s.tracker('long run', TrackerType.amount, unit: 'km');
      s.trackers.add(run);
      for (var ago = 85; ago > 0; ago -= 7) {
        s.add(run, today.addDays(-ago), 8, number: 30 - ago / 5);
      }
      final trend = Trend.of(TrackerTrend(run), s.days, length: 90);
      expect(trend.headline, 'Long run: logged about as often as before');
      expect(
        trend.detail,
        'Logged on 4 of 28 days at the start, and on 4 of 28 at the end. That '
        'is about as often. There are too few of those days to compare the '
        'averages.',
      );
    });

    test('a rating over 90 days is averaged by week, and a gap stays one', () {
      final s = blank(count: 119);
      for (var ago = 1; ago <= 90; ago++) {
        // Nothing in the third week from the end.
        if (ago % 3 == 0 || ago > 14 && ago <= 21) continue;
        s.add(s.mood, today.addDays(-ago), 20, number: ago <= 7 ? 5 : 2);
      }
      final trend = Trend.of(TrackerTrend(s.mood), s.days, length: 90);
      expect(trend.isWeekly, isTrue);
      expect(trend.points, hasLength(13));
      expect(trend.points.last, (from: 83, to: 89, value: 5.0, count: 5));
      expect(trend.points[10], isNull);
      expect(trend.points.first, (from: 0, to: 5, value: 2.0, count: 4));
      // Shorter times and other numbers stay as they are.
      final short = Trend.of(TrackerTrend(s.mood), s.days, length: 28);
      expect((short.isWeekly, short.points.length), (false, 28));
      expect(
        Trend.of(TrackerTrend(s.water), s.days, length: 90).points,
        hasLength(90),
      );
    });

    test('an amount logged on fewer days is told, with the same average', () {
      SampleDays beer(bool Function(int) had, {bool made = false}) {
        final s = blank(count: 95);
        final t = s.tracker('beer', TrackerType.amount, unit: 'glass');
        s.trackers.add(
          made
              ? t.copyWith(
                  createdAt: Moment.fromPhoneWall(
                    today.addDays(-20).wallAt(12, 0),
                  ).utc,
                )
              : t,
        );
        for (var i = 1; i < 95; i++) {
          if (had(i)) s.add(t, today.addDays(-i), 20, number: 2);
        }
        return s;
      }

      Trend trend(SampleDays s, int length) =>
          Trend.of(TrackerTrend(s.trackers.last), s.days, length: length);

      String explain(SampleDays s) => topicFromTrend(
        TrackerTrend(s.trackers.last),
        s.days,
        s.trackers,
        length: 90,
      ).text;

      final less = beer((ago) => ago > 45 || ago.isEven);
      final fewer = trend(less, 90);
      expect(fewer.headline, 'Beer: logged on fewer days');
      expect(
        fewer.detail,
        'Logged on 28 of 28 days at the start, and on 14 of 28 at the end. '
        'That is more than your usual ups and downs. The average on days you '
        'logged it shows no clear change.',
      );
      expect(
        fewer.averageText,
        'Average 2 glasses on days you logged it (67 of 90)',
      );
      expect(
        explain(less),
        contains(
          'on 14 of 28 days in the last 28 full days, and on 28 of 28 days in '
          'the first 28 of the last 90 full days. That is less often now',
        ),
      );
      // Nothing left to average at the end.
      final none = beer((ago) => ago > 45);
      final stopped = trend(none, 90);
      expect(stopped.headline, 'Beer: logged on fewer days');
      expect(stopped.detail, contains('too few of those days'));
      expect(explain(none), startsWith('Nothing is logged for “Beer” in the'));
      expect(explain(none), contains('on none of 28 days'));
      final steady = trend(beer((ago) => ago.isEven), 90);
      expect(steady.headline, 'Beer: no clear change');
      // Days before the tracker was there are not days without a beer.
      final fresh = trend(beer((ago) => ago <= 20, made: true), 28);
      expect(fresh.hasChanged, isFalse);
    });

    test('a change too small to see in the numbers is not told', () {
      final s = blank();
      for (var i = 0; i < 60; i++) {
        s.health[s.first.addDays(i)] = {
          DayMetric.restingHeartRate: i < 45 ? 59.8 : 60.1,
        };
      }
      final t = Trend.of(pulse, s.days, length: 28);
      expect(t.comparison.isClear(atLeast: 5), isTrue);
      expect(
        (t.hasChanged, t.headline),
        (false, 'Resting heart rate: no clear change'),
      );
    });

    test('missing days stay missing and don’t pull the average down', () {
      final s = blank(count: 10);
      s.add(s.water, s.first, 9, number: 1000);
      s.add(s.water, s.first.addDays(4), 9, number: 2000);
      s.add(s.coffee, s.first.addDays(5), 9, number: 1);
      final t = Trend.of(TrackerTrend(s.water), s.days, length: 28);
      expect(t.values, [1000, null, null, null, 2000, null, null, null, null]);
      expect(t.averageText, 'Average 1.5 L on days you logged it (2 of 9)');
      expect(t.enoughToCompare, isFalse);
      expect(t.detail, contains('too few days'));
    });

    test('the current day is left out of numbers that still grow', () {
      final s = sample();
      final steps = Trend.of(
        const HealthTrend(DayMetric.steps),
        s.days,
        length: 7,
      );
      expect(steps.days.last.day, today.addDays(-1));
      expect(steps.days, hasLength(7));
      expect(Trend.of(pulse, s.days, length: 7).days.last.day, today);
    });

    test('a week is never called a change', () {
      final s = blank();
      for (var i = 0; i < 60; i++) {
        s.health[s.first.addDays(i)] = {
          DayMetric.restingHeartRate: i < 56 ? 50 : 90,
        };
      }
      final t = Trend.of(pulse, s.days, length: 7);
      expect((t.hasChanged, t.headline), (false, 'Resting heart rate'));
      expect(t.detail, contains('too short'));
    });

    test('yes and no are counted, not averaged into a number', () {
      final s = blank(count: 5);
      s.add(s.ateOut, s.first, 9, number: 1);
      s.add(s.ateOut, s.first.addDays(1), 9, number: 0);
      s.add(s.ateOut, s.first.addDays(2), 9, number: 1);
      final t = Trend.of(TrackerTrend(s.ateOut), s.days, length: 28);
      expect(t.averageText, 'Yes on 2 of the 3 days you answered');
    });

    test('a single answer reads well', () {
      Trend one(double number) {
        final s = blank();
        s.add(s.ateOut, today.addDays(-1), 9, number: number);
        return Trend.of(TrackerTrend(s.ateOut), s.days, length: 28);
      }

      expect(one(0).averageText, 'No on the one day you answered');
      expect(one(1).averageText, 'Yes on 1 of 28 days');
    });

    test('something logged only today is said to come tomorrow', () {
      final s = blank(count: 119);
      s.add(s.water, today, 9, number: 500);
      s.health[today] = {DayMetric.steps: 900, DayMetric.weight: 70};
      for (final m in [
        TrackerTrend(s.water),
        const HealthTrend(DayMetric.steps),
      ]) {
        for (final length in TrendChoice.lengths) {
          final t = Trend.of(m, s.days, length: length);
          expect(t.headline, '${m.label}: nothing in this time yet');
          expect(
            t.detail,
            'Today isn’t in here yet, because it isn’t over. You will see it '
            'here tomorrow.',
          );
        }
      }
      // What doesn't grow during the day is there at once.
      const weight = HealthTrend(DayMetric.weight);
      expect(Trend.of(weight, s.days, length: 28).all.count, 1);
      // Nothing today either.
      final none = Trend.of(TrackerTrend(s.coffee), s.days, length: 28);
      expect(none.detail, startsWith('Try a longer time'));
    });

    group('how often', () {
      const workout = HealthTrend(DayMetric.exerciseMinutes);

      /// Days ago with a workout, or with a yes and nothing on the others.
      /// Every day has steps, but for those in [away].
      SampleDays doing(
        bool Function(int ago) did, {
        bool Function(int ago)? away,
      }) {
        final s = blank(count: 119);
        for (var ago = 1; ago < 119; ago++) {
          final day = today.addDays(-ago);
          if (away?.call(ago) ?? false) continue;
          s.health[day] = {
            DayMetric.steps: 8000,
            if (did(ago)) DayMetric.exerciseMinutes: 40.0 + ago % 3,
          };
          if (did(ago)) s.add(s.ateOut, day, 20, number: 1);
        }
        return s;
      }

      Trend trend(SampleDays s, int length, {bool yes = false}) => Trend.of(
        yes ? TrackerTrend(s.ateOut) : workout,
        s.days,
        length: length,
      );
      String explain(SampleDays s, int length, {bool yes = false}) =>
          topicFromTrend(
            yes ? TrackerTrend(s.ateOut) : workout,
            s.days,
            s.trackers,
            length: length,
          ).text;

      final fewer = doing((ago) => ago > 45 || ago % 7 < 3);

      test('fewer workouts of the same length are told', () {
        final t = trend(fewer, 90);
        expect(t.headline, 'Exercise: on fewer days');
        expect(
          t.detail,
          'Workouts on 28 of 28 days with readings at the start, and on 12 of '
          '28 at the end. That is more than your usual ups and downs. The '
          'average on days with a workout shows no clear change.',
        );
        expect(
          t.averageText,
          matches(r'^Average 41 min on days with a workout \(\d+ of 90\)$'),
        );
        expect(
          explain(fewer, 90),
          contains(
            'You had a workout on 12 of 28 days in the last 28 full days, and '
            'on 28 of 28 days in the first 28 of the last 90 full days. That is '
            'less often now',
          ),
        );
      });

      test('fewer days with a yes are told when you never log a no', () {
        final t = trend(fewer, 90, yes: true);
        expect(t.headline, 'Ate out: yes on fewer days');
        expect(
          t.detail,
          'Yes on 28 of 28 days at the start, and on 12 of 28 at the end. That '
          'is more than your usual ups and downs.',
        );
        expect(t.averageText, matches(r'^Yes on \d+ of 90 days$'));
        expect(
          explain(fewer, 90, yes: true),
          contains(
            'on 12 of 28 days in the last 28 full days, and on 28 of 28',
          ),
        );
      });

      test('What changed? tells both', () {
        final all = StatementBook(
          fewer.days,
          fewer.trackers,
        ).overview('What changed?', 90);
        expect(all.statements.first.text, contains('2 of 4 comparisons show'));
        expect(all.text, contains('You had a workout on 12 of 28 days'));
        expect(
          all.text,
          contains('You answered yes for “Ate out” on 12 of 28'),
        );
        expect(
          all.facts.singleWhere((f) => f.label == 'About the same').value,
          'Steps; Exercise, how long',
        );
      });

      test('five days in a row are too few to judge a single week', () {
        const doubt = 'There are too few days to tell.';
        for (final yes in [false, true]) {
          // Five days every four weeks, and these are the last five.
          final rare = doing((ago) => (ago - 1) % 28 < 5);
          for (final length in [7, 14]) {
            final t = explain(rare, length, yes: yes);
            expect(t, contains('on 5 of 7 days in the last 7 full days'));
            expect(t, contains('and on none of ${length == 7 ? 21 : 7} days'));
            expect(t, endsWith(doubt));
          }
          // The other way round: only these days it was left out.
          final pause = doing((ago) => (ago - 1) % 28 >= 5);
          expect(explain(pause, 7, yes: yes), endsWith(doubt));

          // A whole week of it is no such chance.
          final all = doing((ago) => ago <= 7 || ago > 100);
          final none = doing((ago) => ago > 7);
          for (final length in [7, 14]) {
            expect(explain(all, length, yes: yes), contains('more often now'));
            expect(explain(none, length, yes: yes), contains('less often now'));
          }
        }
      });

      test('with too few days to tell, both counts are given and no claim', () {
        // Whatever day of the week the three workouts start.
        for (var shift = 0; shift < 7; shift++) {
          final s = doing((ago) => ago > 14 || (ago + shift) % 7 < 3);
          for (final yes in [false, true]) {
            final t = trend(s, 28, yes: yes);
            expect(t.headline, endsWith(': can’t say for sure'));
            expect(t.detail, contains('on 14 of 14 days'));
            expect(t.detail, contains('and on 6 of 14 at the end'));
            expect(t.detail, isNot(contains('no more than')));
            expect(explain(s, 28, yes: yes), contains('too few days to tell'));
          }
        }
      });

      test('a day without any reading is not a rest day', () {
        final s = doing(
          (ago) => ago > 45 || ago % 7 < 3,
          away: (ago) => ago <= 45 && ago % 7 >= 3,
        );
        final t = trend(s, 90);
        expect(t.headline, 'Exercise: no clear change');
        expect(
          t.detail,
          startsWith(
            'Workouts on 28 of 28 days with readings at the start, and on 12 '
            'of 12 at the end. ',
          ),
        );
      });

      test('days before the first workout are not rest days', () {
        final t = trend(doing((ago) => ago <= 30), 90);
        expect((t.hasChanged, t.enoughToCompare), (false, false));
        expect(t.detail, contains('too few days'));
      });

      test('with a no now and then, a silent day is not taken for a no', () {
        SampleDays answers(double? Function(int ago) on) {
          final s = blank(count: 119);
          for (var ago = 1; ago < 119; ago++) {
            if (on(ago) case final v?) {
              s.add(s.ateOut, today.addDays(-ago), 20, number: v);
            }
          }
          return s;
        }

        // Every other day a yes, but the no is logged only at the start.
        final stopped = answers(
          (ago) => ago.isEven
              ? 1
              : ago > 45
              ? 0
              : null,
        );
        final t = trend(stopped, 90, yes: true);
        expect(t.headline, 'Ate out: can’t be compared fairly');
        expect(
          t.detail,
          'Yes on 14 of 28 days with an answer at the start, and on 14 of 14 '
          'at the end. On the other days it could be either. So this can’t say '
          'whether it is changing.',
        );
        expect(
          explain(stopped, 90, yes: true),
          contains('On the other days it could be either'),
        );

        // Without any answer on one side, there is nothing to count.
        String detail(bool Function(int ago) isAnswered) => trend(
          answers((ago) => !isAnswered(ago) ? null : (ago % 4 == 0 ? 0 : 1)),
          90,
          yes: true,
        ).detail;
        const unsure =
            'On the other days it could be either. So this can’t say whether '
            'it is changing.';
        expect(
          detail((ago) => ago > 45),
          'Yes on 21 of 28 days with an answer at the start, and no answers at '
          'the end. $unsure',
        );
        expect(
          detail((ago) => ago < 45),
          'No answers at the start, and yes on 21 of 28 days with an answer at '
          'the end. $unsure',
        );

        // With an answer each day, the answers tell.
        final less = answers(
          (ago) => ago % 4 == 0 || ago > 45 && ago % 4 < 3 ? 1 : 0,
        );
        expect(
          trend(less, 90, yes: true).headline,
          'Ate out: yes on 75% of the days you answered, then on 25%',
        );
      });
    });

    test('nothing at all is said to be nothing', () {
      final t = Trend.of(pulse, blank().days, length: 28);
      expect((t.average, t.averageText, t.hasChanged), (null, '', false));
      expect(t.headline, 'Resting heart rate: nothing in this time');
      expect(metricsWithData(blank().days, blank().trackers), isEmpty);
    });

    test('offers only metrics with data, and never words', () {
      final s = sample();
      s.add(s.meals, today, 9, words: 'Dosa');
      expect(metricsWithData(s.days, s.trackers).map((m) => m.id), [
        'health:steps',
        'health:asleep_minutes',
        'health:resting_heart_rate',
        'tracker:water',
        'tracker:coffee',
        'tracker:mood',
      ]);
    });

    test('the choice survives saving, and nonsense becomes 28 days', () {
      const c = TrendChoice(metricId: 'health:steps', length: 90);
      expect(TrendChoice.decode(c.encode()).encode(), c.encode());
      for (final text in [null, 'x', '3', '{"metric":4,"days":5}']) {
        final c = TrendChoice.decode(text);
        expect((c.metricId, c.length), (null, 28));
      }
    });
  });

  group('normal for you', () {
    test('needs 14 days, ignores the day itself and older weeks', () {
      final s = blank();
      final m = DayMetric.restingHeartRate;
      s.health[today] = {m: 200};
      s.health[today.addDays(-29)] = {m: 200};
      for (var i = 1; i <= 13; i++) {
        s.health[today.addDays(-i)] = {m: 50.0 + i};
      }
      expect(NormalRange.before(today, s.days, m), isNull);
      s.health[today.addDays(-28)] = {m: 64};
      final n = NormalRange.before(today, s.days, m)!;
      expect(n.count, 14);
      expect(n.middle, closeTo(57.5, 1e-9));
      expect(n.low, closeTo(52.3, 1e-9));
      expect(n.high, closeTo(62.7, 1e-9));
    });
  });

  group('own score', () {
    SampleDays steady() {
      final s = blank();
      for (var i = 0; i < 60; i++) {
        s.health[s.first.addDays(i)] = {
          DayMetric.asleepMinutes: 450,
          DayMetric.restingHeartRate: 60,
          DayMetric.variability: 50,
          DayMetric.steps: 8000,
        };
      }
      return s;
    }

    ScoreRules rules(List<ScorePart> parts) =>
        ScoreRules(on: true, parts: parts);

    test('a day on target is 100, and the points add up to the score', () {
      final s = steady();
      final full = Score.of(ScoreRules.initial, s.days, today);
      expect(full.total, 100);
      expect(full.parts.map((p) => p.outOf), [33, 34, 33]);
      s.health[today] = {
        DayMetric.asleepMinutes: 360, // 80% of 450
        DayMetric.restingHeartRate: 65, // 4 above normal + 1: 60%
      };
      s.health[today.addDays(-1)]![DayMetric.steps] = 4000; // 50%
      final score = Score.of(ScoreRules.initial, s.days, today);
      expect(score.parts.map((p) => p.points), [26, 20, 17]);
      expect(score.total, 26 + 20 + 17);
      expect(score.isPartial, isFalse);
    });

    test('weights count, and more than the target gives no extra', () {
      final s = steady();
      s.health[today] = {DayMetric.asleepMinutes: 600};
      s.health[today.addDays(-1)] = {DayMetric.steps: 0};
      final score = Score.of(
        rules(const [
          ScorePart(ScoreMeasure.sleep, target: 450, weight: 3),
          ScorePart(ScoreMeasure.steps, target: 8000, weight: 1),
        ]),
        s.days,
        today,
      );
      expect(score.total, 75);
      expect(score.parts.map((p) => (p.points, p.outOf)), [(75, 75), (0, 25)]);
    });

    test('only a day with every target met is 100', () {
      final s = steady();
      final four = rules([
        for (final m in [
          ScoreMeasure.sleep,
          ScoreMeasure.steps,
          ScoreMeasure.restingHeartRate,
          ScoreMeasure.variability,
        ])
          ScorePart.usual(m),
      ]);
      int? total() => Score.of(four, s.days, today).total;
      expect(total(), 100);
      // 7 h 21 min of 7 h 30 min.
      s.health[today]![DayMetric.asleepMinutes] = 441;
      expect(total(), 99);
      s.health[today]![DayMetric.asleepMinutes] = 449;
      expect(total(), 99);
      s.health[today]![DayMetric.asleepMinutes] = 450;
      s.health[today.addDays(-1)]![DayMetric.steps] = 7999;
      expect(total(), 99);
      // 90% of a normal of 50.
      s.health[today.addDays(-1)]![DayMetric.steps] = 8000;
      s.health[today]![DayMetric.variability] = 45;
      expect(total(), 100);
    });

    test('over time, each day has the score of the rules set now', () {
      final s = SampleDays(last: today, count: 119);
      s.health[today]!.remove(DayMetric.asleepMinutes);
      s.health.remove(today.addDays(-5));
      final line = ScoreTrend(ScoreRules.initial, s.days);
      final trend = Trend.of(line, s.days, length: 90);
      expect(trend.values, [
        for (final d in s.days.skip(29))
          Score.of(ScoreRules.initial, s.days, d.day).total?.toDouble(),
      ]);
      expect(trend.values[84], isNull);
      expect(trend.headline, startsWith('Your own score'));
      expect(
        trend.averageText,
        matches(r'^Average \d\d, from \d\d of 90 days$'),
      );
      expect(line.describeChange(70.4, 78.6), '9 points higher');
      expect(line.describeChange(70.4, 69.6), isNull);
      expect(ScoreTrend(rules([]), s.days).isEmpty, isTrue);
    });

    test('a missing part is left out and said, not counted as zero', () {
      final s = steady();
      s.health[today.addDays(-1)]!.remove(DayMetric.steps);
      final score = Score.of(ScoreRules.initial, s.days, today);
      expect((score.total, score.isPartial), (100, true));
      expect(score.parts.last.points, isNull);
      expect(
        score.parts.last.detail,
        contains('no reading for the day before'),
      );
    });

    test('a rest day is 0 minutes, but a day without readings is unknown', () {
      final s = steady();
      int? total() => Score.of(
        rules(const [
          ScorePart(ScoreMeasure.sleep, target: 450),
          ScorePart(ScoreMeasure.exercise, target: 30),
        ]),
        s.days,
        today,
      ).total;
      final yesterday = s.health[today.addDays(-1)]!;
      // Workouts never reached the app, so nobody knows.
      expect(total(), 100);
      s.health[today.addDays(-5)]![DayMetric.exerciseMinutes] = 40;
      expect(total(), 50);
      yesterday[DayMetric.exerciseMinutes] = 6;
      expect(total(), 60);
      yesterday
        ..clear()
        ..[DayMetric.weight] = 70;
      expect(total(), 100);
    });

    test('with less than half of it there is no score', () {
      final s = steady();
      s.health[today] = {DayMetric.asleepMinutes: 450};
      s.health[today.addDays(-1)] = {};
      final score = Score.of(ScoreRules.initial, s.days, today);
      expect(score.total, isNull);
      expect(Score.of(rules([]), s.days, today).total, isNull);
    });

    test('without a normal, the heart rate can’t be judged', () {
      final s = steady();
      for (var i = 14; i < 60; i++) {
        s.health.remove(today.addDays(-i));
      }
      final score = Score.of(ScoreRules.initial, s.days, today);
      final pulse = score.parts[1];
      expect((pulse.value, pulse.counted), (60, false));
      expect(pulse.detail, contains('needs 14 days'));
    });

    test('at your normal as it is shown, no point is lost', () {
      final s = steady();
      for (var i = 1; i < 60; i += 2) {
        s.health[today.addDays(-i)]![DayMetric.restingHeartRate] = 59;
      }
      // Halfway between 59 and 60, which is shown as 60.
      expect(
        NormalRange.before(today, s.days, DayMetric.restingHeartRate)!.middle,
        59.5,
      );
      final score = Score.of(
        rules(const [ScorePart(ScoreMeasure.restingHeartRate, target: 0)]),
        s.days,
        today,
      );
      expect(score.parts.single.detail, '60 bpm. Your normal is 60 bpm');
      expect(score.total, 100);
    });

    test('variability is a share of your normal', () {
      final s = steady();
      s.health[today]![DayMetric.variability] = 25;
      final score = Score.of(
        rules(const [ScorePart(ScoreMeasure.variability, target: 100)]),
        s.days,
        today,
      );
      expect(score.total, 50);
    });

    test('rules survive saving, and broken ones do no harm', () {
      final r = ScoreRules.initial
          .withOn(true)
          .withPart(ScoreMeasure.steps, null)
          .withPart(
            ScoreMeasure.variability,
            const ScorePart(ScoreMeasure.variability, target: 80, weight: 3),
          );
      expect(ScoreRules.decode(r.encode()).encode(), r.encode());
      expect(r.parts.map((p) => p.measure.code), [
        'sleep',
        'resting_heart_rate',
        'variability',
      ]);
      for (final text in [null, '', 'nope', '[1]', '{"on":true}', 'null']) {
        final d = ScoreRules.decode(text);
        expect(d.encode(), ScoreRules.initial.encode(), reason: text);
      }
      final odd = ScoreRules.decode(
        '{"on":"yes","new":1,"parts":[7,{"measure":"moon","target":1},'
        '{"measure":"sleep","target":1e999,"weight":9},'
        '{"measure":"steps","target":"many"},'
        '{"measure":"exercise","target":-3,"weight":1}]}',
      );
      expect(odd.on, isFalse);
      expect(odd.parts.map((p) => (p.measure.code, p.target, p.weight)), [
        ('sleep', 450, 2),
        ('steps', 8000, 2),
        ('exercise', 30, 1),
      ]);
    });
  });

  group('sleep', () {
    HealthRecord sleep(DateTime from, DateTime to, [String? text]) =>
        healthRecord(
          HealthKind.sleep,
          from,
          to,
          detail: text == null ? null : stages(text),
        );
    DateTime t(int day, int hour, [int minute = 0]) =>
        DateTime.utc(2026, 12, day, hour, minute);

    test('a night with stages', () {
      final d = DaySleep.of([sleep(t(25, 23, 10), t(26, 6, 52), mockupNight)]);
      final n = d.night!;
      expect((n.start, n.end), (t(25, 23, 10), t(26, 6, 52)));
      expect((n.inBed, n.asleep, n.hasStages), (462, 434, true));
      expect(n.minutesOf(SleepStage.awake), 28);
      expect(n.minutesOf(SleepStage.deep), 72);
      expect(d.naps, isEmpty);
    });

    test('a night without stages, or with only “asleep”', () {
      final none = DaySleep.of([sleep(t(25, 23), t(26, 6))]).night!;
      expect(
        (none.asleep, none.hasStages, none.stages.length),
        (420, false, 0),
      );
      final plain = DaySleep.of([sleep(t(25, 23), t(26, 6), 'S200 A20 S200')])
          .night!;
      expect((plain.asleep, plain.hasStages), (400, false));
      final awake = DaySleep.of([sleep(t(25, 23), t(26, 6), 'A20')]).night!;
      expect(awake.asleep, 400);
    });

    test('a broken night is one night, and the break is not sleep', () {
      final d = DaySleep.of([
        sleep(t(26, 4), t(26, 7), 'L180'),
        sleep(t(25, 23), t(26, 3), 'L240'),
      ]);
      expect(d.night!.pieces, 2);
      expect((d.night!.inBed, d.night!.asleep), (420, 420));
      expect((d.night!.start, d.night!.end), (t(25, 23), t(26, 7)));
    });

    test('a night with a long break awake keeps both parts', () {
      final d = DaySleep.of([
        sleep(t(25, 22), t(26, 0, 30)),
        sleep(t(26, 3), t(26, 6, 30), 'L60 A30 D60 R60'),
      ]);
      final n = d.night!;
      expect((n.start, n.end, n.pieces), (t(25, 22), t(26, 6, 30), 2));
      // The part without stages counts whole, the other without its half hour
      // awake.
      expect((n.asleep, n.inBed), (150 + 180, 360));
      expect(n.parts.map((p) => p.asleep), [150, 180]);
      expect(n.breaks, [150]);
      expect(d.naps, isEmpty);
      // Deep sleep of half a night is not the deep sleep of the night.
      expect((n.hasStages, n.stagesTellAll), (true, false));
    });

    test('what belongs to the night, and what does not', () {
      /// How many parts the night has, and the minutes of each nap.
      String of(List<(DateTime, DateTime)> all) {
        final d = DaySleep.of([for (final (from, to) in all) sleep(from, to)]);
        final naps = [for (final n in d.naps) n.asleep.round()];
        return '${d.night?.pieces ?? 0} $naps';
      }

      final late = (t(26, 0, 30), t(26, 7));
      // Dozed off on the sofa, and went to bed three hours later.
      expect(of([(t(25, 20, 30), t(25, 21, 15)), late]), '1 [45]');
      // Jet lag: fast asleep at 18:30, wide awake from 22:00.
      expect(of([(t(25, 18, 30), t(25, 22)), late]), '2 []');
      expect(of([(t(25, 18, 30), t(25, 20)), late]), '1 [90]');
      // Slept in again after the child went to school, or just nodded off.
      expect(of([late, (t(26, 9), t(26, 11))]), '2 []');
      expect(of([(t(25, 22), t(26, 4)), (t(26, 7, 30), t(26, 9))]), '2 []');
      expect(of([(t(25, 22), t(26, 4)), (t(26, 7, 30), t(26, 8))]), '1 [30]');
      // A nap by day stays one, however short the night was.
      expect(
        of([(t(26, 3), t(26, 5)), (t(26, 9, 30), t(26, 10, 30))]),
        '1 [60]',
      );
      expect(of([late, (t(26, 13), t(26, 14))]), '1 [60]');
      // Before and after a night shift are two sleeps.
      expect(of([(t(25, 19), t(25, 22)), (t(26, 7), t(26, 13))]), '1 [180]');
      // Six hours awake is the most.
      expect(of([(t(25, 22), t(25, 23)), (t(26, 5), t(26, 8))]), '2 []');
      expect(of([(t(25, 22), t(25, 23)), (t(26, 5, 1), t(26, 8))]), '1 [60]');
      // Only a doze in the evening is not a night.
      expect(of([(t(25, 21), t(25, 21, 40))]), '0 [40]');
    });

    test('two devices that saw the same broken night count once', () {
      final parts = [
        sleep(t(25, 22), t(26, 0, 30), 'L150'),
        sleep(t(26, 3), t(26, 6, 30), 'L210'),
      ];
      for (final other in [
        // One slept through the break, the other has the same parts.
        [sleep(t(25, 21, 50), t(26, 6, 40))],
        [sleep(t(25, 22, 5), t(26, 0, 20)), sleep(t(26, 3, 5), t(26, 6, 40))],
      ]) {
        final d = DaySleep.of([...other, ...parts]);
        expect((d.night!.asleep, d.night!.pieces), (360, 2));
        expect(d.naps, isEmpty);
      }
    });

    test('naps are listed by themselves', () {
      final d = DaySleep.of([
        sleep(t(25, 23), t(26, 6)),
        sleep(t(26, 14), t(26, 14, 40)),
      ]);
      expect(d.night!.start, t(25, 23));
      expect(d.naps.single.asleep, 40);
      final only = DaySleep.of([sleep(t(26, 14), t(26, 14, 40))]);
      expect((only.night, only.naps.length), (null, 1));
      // Sleeping by day after a night shift is a night.
      expect(DaySleep.of([sleep(t(26, 9), t(26, 16))]).night, isNotNull);
      expect(DaySleep.of([]).night, isNull);
    });

    test('the same hours twice count once', () {
      final d = DaySleep.of([
        sleep(t(25, 23), t(26, 6)),
        sleep(t(25, 23, 30), t(26, 7)),
      ]);
      expect((d.night!.inBed, d.night!.pieces), (450, 1));
    });

    test('of two copies, the one with stages counts', () {
      HealthRecord staged(int minutes) => healthRecord(
        HealthKind.sleep,
        t(25, 23),
        t(25, 23).add(Duration(minutes: minutes)),
        detail: SleepDetail([
          (stage: SleepStage.deep, from: 0, to: minutes * 60),
        ]).encode(),
      );
      final plain = sleep(t(25, 23), t(26, 7));
      expect(DaySleep.of([staged(420), plain]).night!.asleep, 420);
      expect(DaySleep.of([plain, staged(420)]).night!.asleep, 420);
      // Not if it is just a scrap of the night.
      expect(DaySleep.of([staged(60), plain]).night!.asleep, 480);
      expect(DaySleep.of([plain, staged(60)]).night!.asleep, 480);
    });
  });

  group('readings of a day', () {
    DateTime wall(int hour, [int minute = 0]) => today.wallAt(hour, minute);
    HealthRecord heart(DateTime from, List<(int, double)> samples) =>
        healthRecord(
          HealthKind.heartRate,
          from,
          from.add(Duration(minutes: samples.last.$1 + 1)),
          detail: HeartDetail([
            for (final (m, bpm) in samples) (second: m * 60, bpm: bpm),
          ]).encode(),
        );

    test('the heart line is averaged and stops where samples are missing', () {
      final r = DayReadings.of(today, [
        heart(wall(8), [(0, 60), (5, 70), (12, 80)]),
        heart(wall(12), [(0, 90)]),
      ]);
      expect(r.heart, [
        [(minute: 242.5, bpm: 65.0), (minute: 252.0, bpm: 80.0)],
        [(minute: 480.0, bpm: 90.0)],
      ]);
      expect(r.latestHeart, (minute: 480.0, bpm: 90.0));
      expect((r.lowest, r.highest), (60, 90));
    });

    test('the day runs from 04:00 to 04:00', () {
      final r = DayReadings.of(today, [
        heart(today.addDays(-1).wallAt(3, 50), [(0, 50), (20, 55)]),
        heart(wall(3, 50), [(0, 60), (20, 65)]),
        healthRecord(
          HealthKind.steps,
          wall(3, 30),
          today.addDays(1).wallAt(4, 30),
          number: 100,
        ),
      ]);
      expect((r.lowest, r.highest), (55, 60));
      expect(r.latestHeart!.minute, 23 * 60 + 50);
      expect((r.stepsByHour.first, r.stepsByHour.last), (null, 50));
    });

    test('steps are split over the hours they cross, and gaps stay empty', () {
      final r = DayReadings.of(today, [
        healthRecord(HealthKind.steps, wall(9, 45), wall(10, 15), number: 300),
        healthRecord(HealthKind.steps, wall(10, 20), wall(10, 30), number: 50),
      ]);
      expect(r.stepsByHour[5], closeTo(150, 1e-9));
      expect(r.stepsByHour[6], closeTo(200, 1e-9));
      expect(r.stepsByHour.nonNulls, hasLength(2));
      expect(DayReadings.of(today, []).isEmpty, isTrue);
    });

    test('sleep shows the end of last night and the start of the next', () {
      final r = DayReadings.of(today, [
        healthRecord(
          HealthKind.sleep,
          today.addDays(-1).wallAt(23, 0),
          wall(7),
        ),
        healthRecord(HealthKind.sleep, wall(23), today.addDays(1).wallAt(7, 0)),
      ]);
      expect(r.asleep, [(from: 0.0, to: 180.0), (from: 1140.0, to: 1440.0)]);
    });
  });

  test('explanations get the finished numbers', () {
    final s = sample(coffee: 60);
    final link = topicFromLink(
      findLink(
        Habit.after('coffee', 15 * 60),
        DayMetric.asleepMinutes,
        s.days,
        s.trackers,
      ),
    );
    expect(
      link.question,
      'Is there a link between “Coffee after 15:00” and time asleep?',
    );
    expect(link.text, endsWith('A link, not proof.'));
    final trend = topicFromTrend(
      const HealthTrend(DayMetric.steps),
      s.days,
      s.trackers,
      length: 28,
    );
    expect(trend.question, 'Steps over the last 28 days: what changed?');
    expect(trend.text, contains('in the last 14 full days, you took'));
  });

  test('numbers are shown no more exact than they are', () {
    expect(formatMetric(DayMetric.asleepMinutes, 433.6), '7 h 14 min');
    expect(formatMetric(DayMetric.asleepMinutes, 420), '7 h');
    expect(formatMetric(DayMetric.distance, 5234), '5.2 km');
    expect(formatMetric(DayMetric.distance, 999.7), '1 km');
    expect(formatMetric(DayMetric.steps, 8213.6), '8,214');
    expect(formatMetric(DayMetric.skinTemperature, .34), '+0.3 °C');
    expect(formatMetric(DayMetric.skinTemperature, -.02), '0 °C');
    expect(formatGap(DayMetric.asleepMinutes, -38), '38 min');
    // Both would be 1.2 km, so they get one more decimal.
    expect(shownGap(DayMetric.distance, 1249, 1151), -100);
    expect(shownGap(DayMetric.distance, 5234, 5234), 0);
    expect(describeGap(DayMetric.breathing, 14.24, 13.96), '0.2 /min lower');
    expect(describeGap(DayMetric.asleepMinutes, 400.4, 438.5), '39 min longer');
  });

  group('store', () {
    test('reads the last sync, and ignores what it can’t read', () async {
      final repo = memoryRepo();
      final store = HealthStore(repo.db);
      Future<void> set(String v) => repo.db
          .into(repo.db.settings)
          .insertOnConflictUpdate(
            Setting(key: HealthStore.lastSyncKey, value: v),
          );
      expect(await store.watchLastSync().first, isNull);
      await set('2026-12-26T10:10:00.000Z');
      expect(
        await store.watchLastSync().first,
        DateTime.utc(2026, 12, 26, 10, 10),
      );
      await set('yesterday');
      expect(await store.watchLastSync().first, isNull);
      await repo.db.close();
    });

    test('a choice replaces the one before', () async {
      final repo = memoryRepo();
      final store = InsightsStore(repo.db);
      await store.setPreference('a', '1');
      await store.setPreference('a', '2');
      expect(await store.watchPreference('a').first, '2');
      expect(await store.watchPreference('b').first, isNull);
      await repo.db.close();
    });

    test('finds the entries and records of a day', () async {
      final repo = memoryRepo();
      final s = sample(count: 5);
      await s.saveTo(repo.db);
      HealthRecord steps(LocalDay day) => healthRecord(
        HealthKind.steps,
        day.date.add(const Duration(hours: 12)),
        day.date.add(const Duration(hours: 13)),
        number: 1,
      );
      await repo.db.batch(
        (b) => b.insertAll(repo.db.healthRecords, [
          for (var i = -1; i <= 2; i++) steps(today.addDays(i)),
          healthRecord(
            HealthKind.weight,
            today.wallAt(9, 0),
            today.wallAt(9, 0),
            number: 70,
          ),
        ]),
      );
      final store = InsightsStore(repo.db);
      final read = await store.watchReadings(today).first;
      expect(read.map((r) => r.day), [today, today.addDays(1)]);
      final entries = await store.watchEntries(today.addDays(-1), today).first;
      expect(entries.map((e) => e.day).toSet(), {today.addDays(-1), today});
      await repo.db.close();
    });
  });

  test(
    'numbers beside a chart are hours and minutes, not parts of an hour',
    () {
      const asleep = HealthTrend(DayMetric.asleepMinutes);
      expect(
        [
          for (final v in [0.0, 45.0, 360.0, 410.0]) asleep.formatAxis(v),
        ],
        ['0 min', '45 min', '6 h', '6 h 50'],
      );
    },
  );

  test('a change in litres fits the two numbers beside it', () {
    final water = TrackerTrend(
      Tracker(
        id: 'w',
        name: 'Water',
        type: TrackerType.amount,
        unit: 'ml',
        sortOrder: 0,
        showOnToday: true,
        hidden: false,
        createdAt: DateTime.utc(2026),
      ),
    );
    expect(water.format(1216), '1.22 L');
    expect(water.format(1234), '1.23 L');
    expect(water.describeChange(1216, 1234), '10 ml higher');
    expect(water.describeChange(996, 1004), isNotNull);
    // Two different numbers never look equal.
    expect(water.describeChange(1001, 1003), '2 ml higher');
    expect(water.format(1001, 1003), '1.001 L');
    expect(water.format(1003, 1001), '1.003 L');
    expect(water.describeChange(1001, 1001), isNull);
  });
}
