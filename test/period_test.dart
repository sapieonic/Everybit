import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/period.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

const _sunday = 0, _monday = 1, _saturday = 6;

void main() {
  // A Thursday. The week from Monday began on the 21st.
  final today = LocalDay(2026, 12, 24);
  LocalDay dec(int day) => LocalDay(2026, 12, day);

  SampleDays blank() => SampleDays(last: today)
    ..entries.clear()
    ..health.clear();

  PeriodSummary summary(
    SampleDays s, {
    Period? period,
    LocalDay? now,
    List<Tracker>? trackers,
    List<DueDose> doses = const [],
  }) => PeriodSummary(
    period: period ?? Period.week(today, firstWeekday: _monday),
    today: now ?? today,
    trackers: trackers ?? s.trackers,
    entries: s.entries,
    health: s.health,
    doses: doses,
  );
  final lastWeek = Period.week(dec(17), firstWeekday: _monday);

  Figure of(PeriodSummary p, String id) =>
      p.choices.singleWhere((f) => f.id == id);

  group('period', () {
    String span(Period p) => '${p.first} ${p.last}';

    test('a week starts on the phone’s first day', () {
      String week(LocalDay d, int first) =>
          span(Period.week(d, firstWeekday: first));
      expect(week(today, _monday), '2026-12-21 2026-12-27');
      expect(week(today, _sunday), '2026-12-20 2026-12-26');
      expect(week(today, _saturday), '2026-12-19 2026-12-25');
      // The first and the last day belong to the same week.
      for (final first in [_sunday, _monday, _saturday]) {
        final p = Period.week(today, firstWeekday: first);
        expect(Period.week(p.first, firstWeekday: first), p);
        expect(Period.week(p.last, firstWeekday: first), p);
        expect(Period.week(p.last.addDays(1), firstWeekday: first).previous, p);
      }
    });

    test('that day depends on the country', () {
      expect(firstWeekdayIn('IN'), _sunday);
      expect(firstWeekdayIn('US'), _sunday);
      expect(firstWeekdayIn('GB'), _monday);
      expect(firstWeekdayIn('DE'), _monday);
      expect(firstWeekdayIn('EG'), _saturday);
      expect(firstWeekdayIn('MV'), DateTime.friday);
      expect(firstWeekdayIn(null), _sunday);
    });

    test('months have their own length, also in a leap year', () {
      int length(int y, int m) => Period.month(LocalDay(y, m, 1)).length;
      expect(
        [for (var m = 1; m <= 12; m++) length(2026, m)],
        [
          31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31, //
        ],
      );
      expect(length(2028, 2), 29);
      expect(length(2100, 2), 28);
      final january = Period.month(LocalDay(2027, 1, 15));
      expect(span(january.previous), '2026-12-01 2026-12-31');
      expect(january.days, hasLength(31));
    });

    test('no day is lost or doubled when the clocks change', () {
      // Berlin and New York, forward and back.
      for (final d in [
        LocalDay(2026, 3, 29),
        LocalDay(2026, 10, 25),
        LocalDay(2026, 3, 8),
        LocalDay(2026, 11, 1),
      ]) {
        expect(
          Period.week(d, firstWeekday: _monday).days.toSet(),
          hasLength(7),
        );
        final month = Period.month(d);
        expect(month.days.toSet(), hasLength(month.length));
        expect(month.days.last, month.last);
      }
    });

    test('moving on keeps the day, or takes the last one', () {
      LocalDay month(LocalDay d, int by) =>
          Period.move(PeriodKind.month, d, by);
      expect(month(LocalDay(2027, 1, 31), 1), LocalDay(2027, 2, 28));
      expect(month(LocalDay(2028, 1, 31), 1), LocalDay(2028, 2, 29));
      expect(month(LocalDay(2027, 1, 31), -1), dec(31));
      expect(month(dec(15), 1), LocalDay(2027, 1, 15));
      expect(Period.move(PeriodKind.week, dec(29), 1), LocalDay(2027, 1, 5));
    });

    test('titles', () {
      (String, String?) title(Period p) => (p.dates(today), p.near(today));
      (String, String?) week(LocalDay d) =>
          title(Period.week(d, firstWeekday: _monday));
      expect(week(today), ('21 to 27 December', 'This week'));
      expect(week(dec(17)), ('14 to 20 December', 'Last week'));
      expect(week(dec(2)), ('30 Nov to 6 Dec', null));
      expect(week(LocalDay(2025, 12, 30)), ('29 Dec to 4 Jan', null));
      expect(week(LocalDay(2024, 12, 31)), ('30 Dec to 5 Jan 2025', null));
      final newYear = Period.week(dec(30), firstWeekday: _monday);
      expect(newYear.dates(dec(30)), '28 Dec to 3 Jan');
      expect(newYear.dates(LocalDay(2027, 1, 6)), '28 Dec to 3 Jan');
      expect(week(LocalDay(2025, 6, 4)), ('2 to 8 June 2025', null));
      (String, String?) month(int y, int m) =>
          title(Period.month(LocalDay(y, m, 5)));
      expect(month(2026, 12), ('December 2026', 'This month'));
      expect(month(2026, 11), ('November 2026', 'Last month'));
      expect(month(2026, 10), ('October 2026', null));
      expect(month(2025, 12), ('December 2025', null));
    });
  });

  group('amounts', () {
    test('a day without an entry is no zero, and today no short day', () {
      final s = blank();
      s
        ..add(s.water, dec(21), 9, number: 1500)
        ..add(s.water, dec(23), 9, number: 1000)
        ..add(s.water, dec(23), 18, number: 1500)
        ..add(s.water, today, 8, number: 250)
        ..add(s.water, dec(14), 9, number: 1000)
        ..add(s.water, dec(15), 9, number: 1000)
        // Thursday and later aren't there yet this week.
        ..add(s.water, dec(17), 9, number: 9000)
        ..add(s.water, dec(20), 9, number: 9000);
      final f = of(summary(s), 'tracker:water');
      expect(f.big, ('2 L', 'a logged day'));
      expect(f.lines, [
        'On 2 of 3 days',
        'Today so far: 250 ml',
        'Last Mon–Wed: 1 L',
      ]);
      expect(f.title, '2 L a logged day');
      // Today is among the bars, and there it is told apart.
      expect(f.marks[3].isToday, isTrue);
      expect(f.marks[3].height, closeTo(.1, 1e-9));
      expect(f.marks.map((m) => m.short), [
        '1.5',
        null,
        '2.5',
        '0.25',
        null,
        null,
        null,
      ]);
      expect(f.marks.map((m) => m.spoken), [
        '1.5 L',
        'nothing',
        '2.5 L',
        '250 ml',
        'not yet',
        'not yet',
        'not yet',
      ]);
    });

    test('a week that is over is compared with the whole week before', () {
      final s = blank();
      for (final d in [7, 13, 14, 20]) {
        s.add(s.coffee, dec(d), 8, number: d < 14 ? 1 : 2);
      }
      final f = of(summary(s, period: lastWeek), 'tracker:coffee');
      expect(f.big, ('2 cups', 'a logged day'));
      expect(f.lines, ['On 2 of 7 days', 'Week before: 1']);
    });

    test('says when the days before were far fewer', () {
      final s = blank();
      s.add(s.coffee, dec(7), 8, number: 2);
      for (var d = 14; d <= 20; d++) {
        s.add(s.coffee, dec(d), 8, number: 2);
      }
      final f = of(summary(s, period: lastWeek), 'tracker:coffee');
      expect(f.big, ('2 cups', 'a day'));
      // A total only where each day has a part in it.
      expect(f.lines, ['14 cups in all', 'Week before: 2 on 1 day']);
    });

    test('a total only for things you count', () {
      final s = blank();
      final weight = s.tracker('weight', TrackerType.amount, unit: 'kg');
      for (var d = 14; d <= 20; d++) {
        s.add(weight, dec(d), 8, number: 70);
      }
      final f = of(
        summary(s, period: lastWeek, trackers: [weight]),
        'tracker:weight',
      );
      expect(f.lines, ['On 7 of 7 days']);
    });

    test('goals count only days with an entry', () {
      Tracker goal(Tracker t, GoalKind kind, double value) =>
          t.copyWith(goalKind: Value(kind), goalValue: Value(value));
      final s = blank();
      final water = goal(s.water, GoalKind.atLeast, 2000);
      final coffee = goal(s.coffee, GoalKind.atMost, 2);
      s
        ..add(water, dec(14), 9, number: 2000)
        ..add(water, dec(15), 9, number: 1999)
        ..add(water, dec(16), 9, number: 2500)
        // Exactly at the most is still within it.
        ..add(coffee, dec(14), 9, number: 2)
        ..add(coffee, dec(15), 9, number: .1)
        ..add(coffee, dec(15), 10, number: 2)
        ..add(coffee, dec(17), 9, number: 1)
        ..add(coffee, dec(18), 9, number: 1);
      final p = summary(s, period: lastWeek, trackers: [water, coffee]);
      expect(of(p, 'tracker:water').lines, [
        'Goal: at least 2 L, met 2 of 3 logged',
      ]);
      expect(of(p, 'tracker:water').title, 'Goal met on 2 of 3 logged days');
      expect(of(p, 'tracker:coffee').lines, [
        'Goal: at most 2 cups, kept 3 of 4 logged',
      ]);
      expect(
        p.headline,
        'You stayed within your coffee goal on 3 of the 4 days you logged it',
      );
      // Today can still reach it, so there is nothing to count yet.
      s.add(water, today, 9, number: 500);
      expect(of(summary(s, trackers: [water]), 'tracker:water').lines, [
        'Goal: at least 2 L',
        'Last Mon–Wed: 2.17 L',
      ]);
    });

    test('a goal is only news when you reached it more often', () {
      final s = blank();
      final coffee = s.coffee.copyWith(
        goalKind: const Value(GoalKind.atMost),
        goalValue: const Value(2),
      );
      final water = s.water.copyWith(
        goalKind: const Value(GoalKind.atLeast),
        goalValue: const Value(2000),
      );
      String headline() =>
          summary(s, period: lastWeek, trackers: [water, coffee]).headline;
      for (var d = 14; d <= 20; d++) {
        s.add(coffee, dec(d), 9, number: 1 + d % 2);
      }
      expect(
        headline(),
        'You stayed within your coffee goal on all 7 days you logged it',
      );
      // The same as in the week before, so there is nothing to tell.
      for (var d = 7; d <= 13; d++) {
        s.add(coffee, dec(d), 9, number: 1 + d % 2);
      }
      expect(headline(), '7 things logged on 7 days');
      // Three days before, five now.
      for (var d = 7; d <= 20; d++) {
        final reached = d < 14 ? d.isEven : d < 19;
        s.add(water, dec(d), 9, number: reached ? 2100 : 1900);
      }
      expect(
        headline(),
        'You reached your water goal on 5 of the 7 days you logged it',
      );
    });

    test('a clear change is named on its card, a small one is not', () {
      List<String> lines(double now) {
        final s = blank();
        for (var d = 7; d <= 20; d++) {
          // Not the same each day, as no one is.
          s.add(s.water, dec(d), 9, number: (d < 14 ? 1000 : now) + d % 3 * 50);
        }
        return of(summary(s, period: lastWeek), 'tracker:water').lines;
      }

      expect(lines(2000).last, 'Week before: 1.05 L, a clear change');
      expect(lines(1010).last, 'Week before: 1.05 L');
    });

    test('steady days are hardly ever called a clear change', () {
      final r = Random(7);
      double bell() =>
          sqrt(-2 * log(1 - r.nextDouble())) * cos(2 * pi * r.nextDouble());
      for (final (alike, most) in [(0.0, .02), (.3, .03), (.5, .04)]) {
        const runs = 1000;
        var claimed = 0;
        for (var run = 0; run < runs; run++) {
          final s = blank();
          var x = bell();
          for (var d = 7; d <= 20; d++) {
            x = alike * x + sqrt(1 - alike * alike) * bell();
            s.add(s.water, dec(d), 9, number: 1500 + 150 * x);
          }
          final f = of(
            summary(s, period: lastWeek, trackers: [s.water]),
            'tracker:water',
          );
          if ((f as AverageFigure).change != null) claimed++;
        }
        expect(claimed / runs, lessThan(most), reason: '$alike alike');
      }
    });

    test('a weight is an average, not so much a day', () {
      final s = blank();
      final t = s.tracker('weight', TrackerType.amount, unit: 'kg');
      for (var d = 14; d <= 20; d++) {
        s
          ..add(t, dec(d), 7, number: 70)
          ..add(t, dec(d), 21, number: 71);
      }
      final f = of(
        summary(s, period: lastWeek, trackers: [t]),
        'tracker:weight',
      );
      expect(f.big, ('71 kg', 'on average'));
    });

    test('today alone is shown as today', () {
      final s = blank()..add(blank().water, dec(21), 9, number: 250);
      final p = summary(s, now: dec(21));
      final f = of(p, 'tracker:water');
      expect(f.big, ('250 ml', 'today'));
      expect(f.lines, isEmpty);
      expect(p.noteFor(p.ofTrackers), 'Averages start tomorrow');
    });

    test('days before you had the tracker aren’t counted', () {
      final s = blank();
      final tea = s
          .tracker('tea', TrackerType.amount)
          .copyWith(createdAt: Moment.fromPhoneWall(dec(18).wallAt(12, 0)).utc);
      s
        ..add(tea, dec(18), 13, number: 1)
        ..add(tea, dec(20), 13, number: 1);
      final f = of(
        summary(s, period: lastWeek, trackers: [tea]),
        'tracker:tea',
      );
      expect(f.lines, ['On 2 of 3 days since you added it']);
    });
  });

  group('the other types', () {
    test('yes or no', () {
      final s = blank();
      for (final (d, v) in [(14, 1), (15, 0), (18, 1), (7, 1)]) {
        s.add(s.ateOut, dec(d), 20, number: v.toDouble());
      }
      final f = of(summary(s, period: lastWeek), 'tracker:ate_out');
      expect(f.big, ('2 days', 'of 7'));
      // One answer last week and three this week can't be compared, as a no is
      // logged too.
      expect(f.lines, ['Answered 3 of 7']);
      expect(f.marks.map((m) => m.dots), [
        [Dot.done], [Dot.notDone], <Dot>[], <Dot>[], //
        [Dot.done], <Dot>[], <Dot>[],
      ]);
      expect(f.marks.map((m) => m.short), [
        'Yes', 'No', null, null, 'Yes', null, null, //
      ]);
    });

    test('yes days are compared when as many days were answered', () {
      final s = blank();
      for (var d = 7; d <= 20; d++) {
        s.add(s.ateOut, dec(d), 20, number: d % 5 == 0 || d == 18 ? 1 : 0);
      }
      final f = of(summary(s, period: lastWeek), 'tracker:ate_out');
      expect(f.big, ('3 days', 'of 7'));
      expect(f.lines, ['Tue, Fri, Sun', 'Week before: 1 day']);
      // Someone who only ever logs a yes answers on few days, and that is fine.
      s.entries.removeWhere((e) => e.number == 0);
      expect(of(summary(s, period: lastWeek), 'tracker:ate_out').lines, [
        'Answered 3 of 7',
        'Week before: 1 day',
      ]);
    });

    test('totals of days before you had a tracker aren’t compared', () {
      final s = blank();
      final notes = s
          .tracker('notes', TrackerType.words)
          .copyWith(createdAt: Moment.fromPhoneWall(dec(13).wallAt(12, 0)).utc);
      for (var d = 13; d <= 20; d++) {
        s.add(notes, dec(d), 13, words: 'Rain');
      }
      expect(
        of(
          summary(s, period: lastWeek, trackers: [notes]),
          'tracker:notes',
        ).lines,
        ['On 7 of 7 days'],
      );
    });

    test('ratings go by the average of each day', () {
      final s = blank();
      s
        ..add(s.mood, dec(14), 9, number: 5)
        ..add(s.mood, dec(14), 20, number: 2)
        ..add(s.mood, dec(15), 9, number: 2);
      final f = of(summary(s, period: lastWeek), 'tracker:mood');
      expect(f.big, ('2.8', 'of 5')); // 3.5 and 2.
      expect(f.title, '2.8 of 5 on average');
      expect(f.marks[1].height, closeTo(.4, 1e-9));
      expect(f.ends, ('1 of 5', '5 of 5'));
    });

    test('words are counted', () {
      final s = blank();
      for (final d in [8, 14, 14, 16, 17]) {
        s.add(s.meals, dec(d), 13, words: 'Dosa');
      }
      final f = of(summary(s, period: lastWeek), 'tracker:meals');
      expect(f.big, ('4', 'logged'));
      expect(f.lines, ['On 3 of 7 days', 'Week before: 1']);
    });

    test('the tags used most are named', () {
      List<String> lines(List<List<String>> tags) {
        final s = blank();
        for (final (i, t) in tags.indexed) {
          s.add(s.meals, dec(14 + i), 13, words: 'Dosa', tags: t);
        }
        // Not of this week.
        s.add(s.meals, dec(21), 13, words: 'Dosa', tags: ['new', 'new']);
        return of(summary(s, period: lastWeek), 'tracker:meals').lines;
      }

      expect(
        lines([
          ['late', 'outside food'],
          ['outside food', 'late', 'shared'],
          ['outside food'],
        ]),
        ['On 3 of 7 days', 'Often: outside food, late'],
      );
      // Once is not often.
      expect(
        lines([
          ['late'],
          [],
        ]).last,
        'Tags: late',
      );
      expect(
        lines([
          ['a', 'b', 'c'],
        ]),
        ['On 1 of 7 days'],
      );
      expect(lines([[]]), ['On 1 of 7 days']);
    });

    test('a deleted tracker has a card only where it was used', () {
      final s = blank();
      s
        ..add(s.water, dec(21), 9, number: 250)
        ..add(s.coffee, dec(21), 9, number: 1);
      final p = summary(
        s,
        trackers: [s.water.copyWith(hidden: true), s.coffee, s.mood],
      );
      expect(p.ofTrackers.map((f) => f.name), ['Coffee', 'Water (deleted)']);
      expect(p.silent.map((t) => t.name), ['Mood']);
      // Not "New", although it had only one day.
      expect(p.ofTrackers.last.lines, ['On 1 of 1 day']);
      // As on Today.
      expect(p.loggedOn(dec(21)), 2);
      expect(p.headline, '2 things logged on 1 day so far');

      // The week after: nothing of it, not even that it is silent.
      final later = blank()..add(s.water, dec(14), 9, number: 250);
      final next = summary(
        later,
        trackers: [s.water.copyWith(hidden: true), s.coffee, s.mood],
      );
      expect(next.ofTrackers, isEmpty);
      expect(next.silent.map((t) => t.name), ['Coffee', 'Mood']);
    });
  });

  group('Fitbit', () {
    test('today counts for the night, but not for steps', () {
      final s = blank();
      s.health.addAll({
        dec(14): {DayMetric.asleepMinutes: 400, DayMetric.steps: 5000},
        dec(17): {DayMetric.asleepMinutes: 420},
        dec(18): {DayMetric.asleepMinutes: 100},
        dec(21): {DayMetric.asleepMinutes: 420, DayMetric.steps: 8000},
        dec(22): {DayMetric.steps: 6000},
        today: {
          DayMetric.asleepMinutes: 440,
          DayMetric.steps: 100,
          DayMetric.restingHeartRate: 60,
        },
        // The phone shows 01:30, so the calendar is a day ahead.
        dec(25): {DayMetric.asleepMinutes: 1, DayMetric.steps: 20},
      });
      final p = summary(s);
      final sleep = of(p, 'health:asleep_minutes');
      expect(sleep.big, ('7 h 10 min', 'a night'));
      expect(sleep.lines, ['On 2 of 4 nights', 'Last Mon–Thu: 6 h 50 min']);
      final steps = of(p, 'health:steps');
      expect(steps.big, ('7,000', 'a day'));
      expect(steps.lines, [
        'On 2 of 3 days',
        'Today so far: 100 steps',
        'Last Mon–Wed: 5,000',
      ]);
      expect(steps.marks[4].value, isNull);
      expect(
        p.noteFor(p.ofHealth),
        'Up to yesterday, except sleep and resting heart',
      );
      expect(p.noteFor([steps]), 'Up to yesterday, as today isn’t over');
      expect(p.noteFor([sleep]), isNull);
    });

    test('workouts, with days the Fitbit wasn’t worn', () {
      final s = blank();
      for (var d = 14; d <= 18; d++) {
        s.health[dec(d)] = {
          DayMetric.steps: 100,
          if (d < 16) DayMetric.exerciseMinutes: 40,
        };
      }
      final f = of(summary(s, period: lastWeek), 'health:exercise_minutes');
      expect(f.big, ('1 h 20 min', 'in all'));
      expect(f.lines, ['On 2 of 5 days worn']);
      // Worn on one day the week before, that is no fair total.
      s.health[dec(8)] = {DayMetric.exerciseMinutes: 30};
      expect(
        of(summary(s, period: lastWeek), 'health:exercise_minutes').lines,
        ['On 2 of 5 days worn'],
      );
      for (var d = 9; d <= 11; d++) {
        s.health[dec(d)] = {DayMetric.steps: 100};
      }
      expect(
        of(summary(s, period: lastWeek), 'health:exercise_minutes').lines.last,
        'Week before: 30 min',
      );
    });

    test('a clear change is named, a small one isn’t', () {
      PeriodSummary weeks(double gap) {
        final s = blank();
        for (var d = 7; d <= 20; d++) {
          s.health[dec(d)] = {
            DayMetric.asleepMinutes: 420 + (d % 3) * 5 + (d > 13 ? gap : 0),
          };
        }
        return summary(s, period: lastWeek);
      }

      final clear = weeks(60);
      expect(
        clear.headline,
        'You slept 1 h 1 min longer a night than the week before',
      );
      final small = weeks(3);
      expect(small.headline, startsWith('You slept 7 h '));
      expect(small.headline, endsWith('a night on average'));
    });

    test('of several clear changes, the clearest is named', () {
      PeriodSummary week(double sleep, double steps) {
        final s = blank();
        for (var d = 7; d <= 20; d++) {
          s.health[dec(d)] = {
            DayMetric.asleepMinutes: 420 + (d % 3) * 5 + (d > 13 ? sleep : 0),
            DayMetric.steps: 6000 + (d % 3) * 100 + (d > 13 ? steps : 0),
          };
        }
        return summary(s, period: lastWeek);
      }

      expect(week(60, 5000).headline, startsWith('Your steps were '));
      expect(week(60, 800).headline, startsWith('You slept '));
      expect(week(0, 800).headline, startsWith('Your steps were '));
    });

    group('two plain numbers side by side', () {
      // How far the days of a week are from their average. Like real ones, each
      // resembles the one before.
      const ups = [-1500, -2600, -400, 700, 2200, 1300, 300];
      SampleDays steps(double before, double now, {int last = 20}) {
        final s = blank();
        for (var d = 7; d <= last; d++) {
          s.health[dec(d)] = {
            DayMetric.steps:
                (d < 14 ? before : now) + ups[d % 7] * (d < 14 ? 1.0 : 1.9),
            DayMetric.asleepMinutes: 430.0 + ups[(d * 3) % 7] / 60,
          };
        }
        return s;
      }

      test('a week with 1.9 times the steps', () {
        final p = summary(steps(7000, 13300), period: lastWeek);
        expect((of(p, 'health:steps') as AverageFigure).change, isNull);
        expect(p.headline, '13,300 steps a day, 7,000 the week before');
      });

      test('an ordinary week has none', () {
        final p = summary(steps(7000, 7900), period: lastWeek);
        expect(p.headline, 'You slept 7 h 10 min a night on average');
      });

      test('it takes three days on both sides', () {
        for (final (days, seen) in [(2, false), (3, true)]) {
          for (final few in [0, 7]) {
            final s = blank();
            for (var d = 7; d <= 20; d++) {
              if (d - 7 - few >= days && d - 7 - few < 7) continue;
              s.health[dec(d)] = {
                DayMetric.steps: (d < 14 ? 5000 : 15000) + d % 3 * 400,
              };
            }
            expect(
              summary(s, period: lastWeek).headline,
              seen ? contains(' steps a day, ') : isNot(contains('steps')),
              reason: '$days days, from $few',
            );
          }
        }
      });

      test('an unfinished week is set next to the same days', () {
        final s = blank();
        for (var d = 14; d <= 24; d++) {
          s.health[dec(d)] = {
            // The days that have no match yet would change the average.
            DayMetric.steps: switch (d) {
              14 || 21 => 5000,
              15 => 6000,
              16 => 7000,
              22 => 12000,
              23 => 16000,
              _ => 30000,
            },
          };
        }
        // Today, the 24th, still grows.
        expect(
          summary(s).headline,
          isNot(contains('before')),
          reason: '5,000 is among them',
        );
        s.health[dec(21)] = {DayMetric.steps: 11000};
        expect(
          summary(s).headline,
          '13,000 steps a day, 6,000 in the same days of the week before',
        );
      });

      test('something you log yourself', () {
        final s = blank();
        for (var d = 7; d <= 20; d++) {
          final now = d >= 14;
          s.add(s.mood, dec(d), 20, number: now ? 3.0 + d % 3 : 2.0 + d % 3);
        }
        expect(
          summary(s, period: lastWeek).headline,
          matches(r'^Mood: [\d.]+ of 5, [\d.]+ the week before$'),
        );
        // Not when you logged it on far fewer days than before.
        s.entries.clear();
        for (var d = 7; d <= 20; d++) {
          s.add(
            s.water,
            dec(d),
            9,
            number: (d < 14 ? 1000 : 1700) + ups[d % 7] / 5,
          );
        }
        expect(
          summary(s, period: lastWeek).headline,
          'Water: 1.7 L a day, 1 L the week before',
        );
        s.entries.removeWhere((e) => e.day.compareTo(dec(17)) >= 0);
        expect(
          summary(s, period: lastWeek).headline,
          '3 things logged on 3 days',
        );
      });

      test('one beat a minute is not worth it', () {
        String headline(double now) {
          final s = blank();
          for (var d = 7; d <= 20; d++) {
            s.health[dec(d)] = {
              DayMetric.restingHeartRate:
                  (d < 14 ? 60 : now) + ups[d % 7] / 1700,
            };
          }
          return summary(s, period: lastWeek).headline;
        }

        expect(headline(61.2), isNot(contains('before')));
        expect(headline(62), 'Resting heart rate: 62 bpm, 60 the week before');
      });

      test('some ordinary weeks have them, and most with far more steps', () {
        int seen(double times, String words) {
          var found = 0;
          for (var seed = 1; seed <= 200; seed++) {
            final s = SampleDays(last: dec(20), count: 14, seed: seed);
            for (var d = 14; d <= 20; d++) {
              final all = s.health[dec(d)]!;
              s.health[dec(d)] = {
                ...all,
                DayMetric.steps: all[DayMetric.steps]! * times,
              };
            }
            final said = summary(s, period: lastWeek).headline;
            if (said.contains(words)) found++;
          }
          return found;
        }

        expect(seen(1, ' the week before'), inInclusiveRange(40, 67));
        expect(seen(1.9, 'steps'), greaterThan(180));
      });
    });

    test('ups and downs are hardly ever called a change', () {
      final random = Random(5);
      double bell() =>
          [for (var i = 0; i < 12; i++) random.nextDouble()]
              .reduce((a, b) => a + b) -
          6;
      double claims(Period period, LocalDay now, {double weekend = 0}) {
        var found = 0;
        const runs = 400;
        for (var run = 0; run < runs; run++) {
          final s = blank();
          for (
            var d = period.previous.first;
            d.compareTo(now) <= 0;
            d = d.addDays(1)
          ) {
            s.health[d] = {
              DayMetric.asleepMinutes:
                  430 +
                  40 * bell() +
                  (d.date.weekday >= DateTime.saturday ? weekend : 0),
            };
          }
          final f = of(
            summary(s, period: period, now: now),
            'health:asleep_minutes',
          );
          if ((f as AverageFigure).change != null) found++;
        }
        return found / runs;
      }

      final week = Period.week(today, firstWeekday: _monday);
      expect(claims(week, dec(28)), lessThan(.04));
      expect(claims(week, dec(26)), lessThan(.04));
      final month = Period.month(today);
      expect(claims(month, dec(9)), lessThan(.04));
      expect(claims(month, dec(9), weekend: 60), lessThan(.04));
      expect(claims(month, dec(31), weekend: 60), lessThan(.04));
    });
  });

  group('medicines', () {
    final made = DateTime.utc(2026);
    const nine = ClockTime(9, 0), late = ClockTime(21, 0);
    Medicine medicine(String id) => Medicine(
      id: id,
      name: id,
      dose: '1 tablet',
      remind: true,
      stopped: false,
      sortOrder: 0,
      createdAt: made,
    );
    Schedule schedule(String id, LocalDay first, {LocalDay? last}) => Schedule(
      id: '$id $first',
      medicineId: id,
      firstDay: first,
      lastDay: last,
      times: const [nine, late],
      weekdays: const {1, 2, 3, 4, 5, 6, 7},
      dose: '1 tablet',
    );
    Dose answer(String id, int d, ClockTime due, DoseStatus status) => Dose(
      id: '$id $d $due',
      medicineId: id,
      day: dec(d),
      due: due,
      status: status,
      at: made,
      offsetMinutes: 0,
      createdAt: made,
      updatedAt: made,
    );
    List<DueDose> doses(List<Schedule> schedules, List<Dose> answers) => [
      for (var d = 7; d <= 24; d++)
        ...dosesOn(
          dec(d),
          medicines: [medicine('iron')],
          schedules: schedules,
          doses: answers,
          now: DateTime.utc(2026, 12, 24, 10),
        ),
    ];

    test('one that starts and stops in the middle', () {
      final f = summary(
        blank(),
        period: lastWeek,
        doses: doses(
          [schedule('iron', dec(16), last: dec(18))],
          [
            answer('iron', 16, nine, DoseStatus.taken),
            answer('iron', 16, late, DoseStatus.taken),
            answer('iron', 17, nine, DoseStatus.taken),
            answer('iron', 18, nine, DoseStatus.skipped),
            answer('iron', 18, late, DoseStatus.taken),
          ],
        ),
      ).ofDoses!;
      expect(f.big, ('4 of 6', 'taken'));
      expect(f.lines, ['1 not marked on Thu, 1 skipped on Fri']);
      expect(f.marks[3].dots, [Dot.done, Dot.notDone]);
      expect(f.marks.map((m) => m.short), [
        null, null, '2/2', '1/2', '1/2', null, null, //
      ]);
    });

    test('those taken when needed are in no number and no dot', () {
      final needed = schedule('iron', dec(1)).copyWith(times: const []);
      final taken = answer('iron', 16, nine, DoseStatus.taken);
      expect(
        summary(
          blank(),
          period: lastWeek,
          doses: doses([needed], [taken]),
        ).ofDoses,
        isNull,
      );
      final f = summary(
        blank(),
        period: lastWeek,
        doses: doses(
          [needed.copyWith(lastDay: Value(dec(17))), schedule('iron', dec(17))],
          [taken, answer('iron', 17, const ClockTime(10, 0), DoseStatus.taken)],
        ),
      ).ofDoses!;
      expect(f.marks[3].dots, [Dot.notDone, Dot.notDone]);
      expect(f.marks[2].dots, isEmpty);
    });

    test('today’s open doses are not held against you', () {
      final f = summary(
        blank(),
        doses: doses(
          [schedule('iron', dec(1))],
          [
            for (final d in [14, 21, 22, 23])
              for (final t in [nine, late])
                answer('iron', d, t, DoseStatus.taken),
          ],
        ),
      ).ofDoses!;
      expect(f.big, ('6 of 6', 'taken'));
      expect(f.lines, [
        'Today so far: 0 of 1 taken',
        '1 more due today',
        'Last Mon–Wed: 2 of 6',
      ]);
      expect(f.marks[3].dots, [Dot.notDone, Dot.later]);
      expect(f.marks[3].spoken, '0 of 1 taken, 1 more due');
      expect(f.marks[3].short, '0/1');
    });

    test('nothing is missed while no dose of today is due', () {
      final f = summary(
        blank(),
        now: dec(24),
        doses: dosesOn(
          today,
          medicines: [medicine('iron')],
          schedules: [schedule('iron', today)],
          doses: const [],
          now: DateTime.utc(2026, 12, 24),
        ),
      ).ofDoses!;
      expect(f.big, ('2', 'due today'));
      expect(f.lines, isEmpty);
      expect(f.marks[3].dots, [Dot.later, Dot.later]);
      expect(f.marks[3].spoken, '2 due');
      expect(f.marks[3].short, isNull);
    });

    test('too many doses a day for dots become bars', () {
      FigureShape shape(int medicines) => summary(
        blank(),
        doses: dosesOn(
          today,
          medicines: [for (var i = 0; i < medicines; i++) medicine('$i')],
          schedules: [
            for (var i = 0; i < medicines; i++) schedule('$i', dec(1)),
          ],
          doses: const [],
          now: DateTime.utc(2026, 12, 24, 10),
        ),
      ).ofDoses!.shape;
      expect(shape(2), FigureShape.dots);
      expect(shape(3), FigureShape.bars);
    });

    test('nothing due means no card', () {
      expect(summary(blank(), doses: doses([], [])).ofDoses, isNull);
    });
  });

  group('month', () {
    test('compares as many days, also with a shorter month', () {
      final s = blank();
      for (
        var d = LocalDay(2027, 2, 1);
        d.compareTo(LocalDay(2027, 3, 31)) <= 0;
        d = d.addDays(1)
      ) {
        s.add(s.coffee, d, 8, number: 1);
      }
      String last(LocalDay now) => of(
        summary(s, period: Period.month(now), now: now),
        'tracker:coffee',
      ).lines.last;
      expect(last(LocalDay(2027, 3, 11)), '1 to 10 Feb: 1');
      expect(last(LocalDay(2027, 3, 2)), '1 Feb: 1');
      expect(last(LocalDay(2027, 3, 31)), 'February: 1');
    });

    test('has a day for each bar, and starts sleep at 4 hours', () {
      final s = blank();
      s.health.addAll({
        dec(3): {DayMetric.steps: 9000, DayMetric.asleepMinutes: 480},
        dec(5): {DayMetric.steps: 4500, DayMetric.asleepMinutes: 360},
        dec(24): {DayMetric.steps: 90},
      });
      final p = summary(s, period: Period.month(today));
      final steps = of(p, 'health:steps').marks;
      expect(steps, hasLength(31));
      expect([steps[2].height, steps[4].height], [1, .5]);
      final sleep = of(p, 'health:asleep_minutes');
      expect([sleep.marks[2].height, sleep.marks[4].height], [1, .5]);
      expect(sleep.big, ('7 h', 'a night'));
      // A much shorter night still has a bar.
      s.health[dec(6)] = {DayMetric.asleepMinutes: 120};
      expect(
        of(
          summary(s, period: Period.month(today)),
          'health:asleep_minutes',
        ).marks[5].height,
        greaterThan(0),
      );
    });

    test('four steps of colour, the strongest for a goal you reached', () {
      final s = blank();
      final amounts = [1250, 1500, 1750, 2000, 2500];
      for (final (i, ml) in amounts.indexed) {
        s.add(s.water, dec(i + 1), 9, number: ml.toDouble());
      }
      Figure water(GoalKind? kind, double? goal) => of(
        summary(
          s,
          period: Period.month(today),
          trackers: [
            s.water.copyWith(goalKind: Value(kind), goalValue: Value(goal)),
          ],
        ),
        'tracker:water',
      );
      List<int> steps(Figure f) => [for (final m in f.marks.take(5)) m.step];
      final least = water(GoalKind.atLeast, 2000);
      expect(steps(least), [0, 1, 2, 3, 3]);
      expect(least.ends, ('1.25 L', '2 L or more'));
      // Always reached, so there is only one colour.
      final easy = water(GoalKind.atLeast, 1000);
      expect(steps(easy), [3, 3, 3, 3, 3]);
      expect(easy.ends, isNull);
      // A limit says nothing about the colour: more is darker, as without one.
      for (final f in [water(null, null), water(GoalKind.atMost, 2000)]) {
        expect(steps(f), [0, 0, 1, 2, 3]);
        expect(f.ends, ('1.25 L', '2.5 L'));
      }
    });

    test('the choice of colour, and what it falls back to', () {
      final s = blank()..add(blank().coffee, dec(2), 8, number: 1);
      var p = summary(s, period: Period.month(today));
      expect(p.choose(null).id, 'logged');
      expect(p.choose('tracker:coffee').id, 'tracker:coffee');
      expect(p.choose('tracker:gone').id, 'logged');
      s.health[dec(2)] = {DayMetric.asleepMinutes: 400};
      p = summary(s, period: Period.month(today));
      expect(p.choose(null).id, 'health:asleep_minutes');
      // Something from last month can still be chosen in an empty one.
      p = summary(
        s,
        period: Period.month(LocalDay(2027, 1, 1)),
        now: LocalDay(2027, 1, 9),
      );
      expect(p.isEmpty, isTrue);
      expect(
        p.choose('tracker:coffee').marks.every((m) => m.value == null),
        isTrue,
      );
      expect(p.choose('tracker:coffee').ends, isNull);
    });
  });

  group('the best and the hardest day', () {
    ({MoodDay best, MoodDay hardest})? days(
      Map<int, double> moods, {
      Period? period,
    }) {
      final s = blank();
      for (final MapEntry(key: d, value: v) in moods.entries) {
        s.add(s.mood, dec(d), 20, number: v);
      }
      s.health[dec(18)] = {DayMetric.asleepMinutes: 493};
      return summary(s, period: period ?? lastWeek).moodDays;
    }

    test('with the night before, when there is one', () {
      final found = days({14: 2, 16: 3, 18: 5})!;
      expect(
        (found.best.title, found.best.detail, found.best.day),
        ('Friday', 'Mood 5, slept 8 h 13 min', dec(18)),
      );
      expect((found.hardest.title, found.hardest.detail), ('Monday', 'Mood 2'));
      final month = days({14: 2, 18: 5, 23: 3}, period: Period.month(today))!;
      expect(month.best.title, 'Friday 18');
    });

    test('several alike are all named, or counted', () {
      final found = days({14: 2, 16: 5, 18: 5})!;
      expect(
        (found.best.title, found.best.detail, found.best.day),
        ('Wed, Fri', 'Mood 5 each', null),
      );
      final month = days({
        for (var d = 1; d <= 4; d++) d: 5,
        5: 1,
        9: 1,
      }, period: Period.month(today))!;
      expect(month.best.title, '4 days');
      expect(month.hardest.title, '5, 9 Dec');
    });

    test('not with fewer than three days, or all alike', () {
      expect(days({14: 2, 16: 5}), isNull);
      expect(days({14: 4, 16: 4, 18: 4}), isNull);
      // Today isn't over.
      final thisWeek = Period.week(today, firstWeekday: _monday);
      expect(days({21: 2, 22: 5, 24: 1}, period: thisWeek), isNull);
      expect(days({21: 2, 22: 5, 23: 3, 24: 1}, period: thisWeek), isNotNull);
    });

    test('only for a name that is surely good, whatever its icon', () {
      bool found(String name, {TrackerType type = TrackerType.rating}) {
        final s = blank();
        final t = s
            .tracker('own', type)
            .copyWith(name: name, icon: const Value('mood'));
        for (final (d, v) in [(14, 2.0), (16, 3.0), (18, 5.0)]) {
          s.add(t, dec(d), 20, number: v);
        }
        return summary(s, period: lastWeek, trackers: [t]).moodDays != null;
      }

      for (final name in ['Mood', ' my MOOD ', 'Happiness', 'Well-being']) {
        expect(found(name), isTrue, reason: name);
      }
      for (final name in [
        'Low mood',
        'Bad mood',
        'Mood swings',
        'Feeling anxious',
        'Stress',
      ]) {
        expect(found(name), isFalse, reason: name);
      }
      expect(found('Mood', type: TrackerType.amount), isFalse);
    });
  });

  test('without any entry nothing is claimed', () {
    for (final period in [
      Period.week(today, firstWeekday: _sunday),
      Period.month(today),
    ]) {
      final p = summary(blank(), period: period);
      expect(p.isEmpty, isTrue);
      expect(p.headline, 'Nothing logged yet this ${period.kind.word}');
      expect(p.ofTrackers, isEmpty);
      expect(p.choices.single.marks, hasLength(period.length));
    }
    expect(
      summary(blank(), period: lastWeek).headline,
      'Nothing recorded that week',
    );
  });

  test('short numbers fit into a day', () {
    expect(
      [
        0.25,
        1.75,
        12.46,
        250,
        1500,
        9949,
        12757,
        2500000,
      ].map((v) => shortNumber(v.toDouble())),
      ['0.25', '1.75', '12.5', '250', '1.5k', '9.9k', '13k', '2.5M'],
    );
    expect(shortMinutes(425), '7:05');
  });
}
