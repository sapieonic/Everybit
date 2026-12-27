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
      String week(LocalDay d) =>
          Period.week(d, firstWeekday: _monday).title(today);
      expect(week(today), 'This week, 21 to 27 Dec');
      expect(week(dec(17)), 'Last week, 14 to 20 Dec');
      expect(week(dec(2)), '30 Nov to 6 Dec');
      expect(week(LocalDay(2025, 12, 30)), '29 Dec 2025 to 4 Jan 2026');
      expect(week(LocalDay(2025, 6, 4)), '2 to 8 Jun 2025');
      String month(int y, int m) =>
          Period.month(LocalDay(y, m, 5)).title(today);
      expect(month(2026, 12), 'This month, December');
      expect(month(2026, 11), 'Last month, November');
      expect(month(2026, 10), 'October');
      expect(month(2025, 12), 'December 2025');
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
        'Logged on 2 of 3 days.',
        'Today so far: 250 ml.',
        'First 3 days of the week before: 1 L, logged on 2 of 3 days.',
      ]);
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
      expect(f.lines, [
        'Logged on 2 of 7 days.',
        'Week before: 1 cup, logged on 2 of 7 days.',
      ]);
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
      expect(
        of(p, 'tracker:water').lines,
        contains('Goal of at least 2 L: reached on 2 of 3 logged days.'),
      );
      expect(
        of(p, 'tracker:coffee').lines,
        contains('Goal of at most 2 cups: kept on 3 of 4 logged days.'),
      );
      expect(
        p.headline,
        'You stayed within your coffee goal on 3 of the 4 days you logged it',
      );
    });

    test('today alone is shown as today', () {
      final s = blank()..add(blank().water, dec(21), 9, number: 250);
      final p = summary(s, now: dec(21));
      final f = of(p, 'tracker:water');
      expect(f.big, ('250 ml', 'so far today'));
      expect(f.lines, isEmpty);
      expect(
        p.note,
        'This week begins today. Averages and comparisons start tomorrow.',
      );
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
      expect(f.lines, ['Logged on 2 of 3 days since you added it.']);
    });
  });

  group('the other types', () {
    test('yes or no', () {
      final s = blank();
      for (final (d, v) in [(14, 1), (15, 0), (18, 1), (7, 1)]) {
        s.add(s.ateOut, dec(d), 20, number: v.toDouble());
      }
      final f = of(summary(s, period: lastWeek), 'tracker:ate_out');
      expect(f.big, ('2 days', 'with a yes'));
      expect(f.lines, [
        'Logged on 3 of 7 days.',
        'Week before: yes on 1, logged on 1 of 7 days.',
      ]);
      expect(f.marks.map((m) => m.short), [
        'Yes', 'No', null, null, 'Yes', null, null, //
      ]);
    });

    test('ratings go by the average of each day', () {
      final s = blank();
      s
        ..add(s.mood, dec(14), 9, number: 5)
        ..add(s.mood, dec(14), 20, number: 2)
        ..add(s.mood, dec(15), 9, number: 2);
      final f = of(summary(s, period: lastWeek), 'tracker:mood');
      expect(f.big.$1, '2.8 of 5'); // 3.5 and 2.
      expect(f.shape, FigureShape.line);
      expect(f.ends, ('1 of 5', '5 of 5'));
    });

    test('words with the most frequent tags', () {
      final s = blank();
      void meal(int d, List<String> tags) =>
          s.add(s.meals, dec(d), 13, words: 'Dosa', tags: tags);
      meal(14, ['late', 'outside food']);
      meal(14, ['outside food']);
      meal(16, ['late']);
      meal(17, ['late', 'spicy']);
      var f = of(summary(s, period: lastWeek), 'tracker:meals');
      expect(f.big, ('4', 'logged'));
      expect(f.lines, [
        'Logged on 3 of 7 days.',
        'Most used tags: late (3), outside food (2).',
      ]);
      // Used once each, they are named without a claim.
      s.entries.clear();
      meal(14, ['spicy', 'late']);
      f = of(summary(s, period: lastWeek), 'tracker:meals');
      expect(f.lines.last, 'Tags: late, spicy.');
    });

    test('a hidden tracker has no card, but its entries still count', () {
      final s = blank();
      s
        ..add(s.water, dec(21), 9, number: 250)
        ..add(s.coffee, dec(21), 9, number: 1);
      final p = summary(
        s,
        trackers: [s.water.copyWith(hidden: true), s.coffee, s.mood],
      );
      expect(p.ofTrackers.map((f) => f.name), ['Coffee']);
      expect(p.silent.map((t) => t.name), ['Mood']);
      expect(p.choices.map((f) => f.id), ['logged', 'tracker:coffee']);
      // As on Today.
      expect(p.loggedOn(dec(21)), 2);
      expect(p.headline, '2 things logged on 1 day so far');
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
      expect(sleep.lines, [
        'Recorded on 2 of 4 nights.',
        'First 4 days of the week before: 6 h 50 min.',
      ]);
      final steps = of(p, 'health:steps');
      expect(steps.big, ('7,000', 'a day'));
      expect(steps.lines, [
        'Recorded on 2 of 3 days.',
        'Today so far: 100 steps.',
        'First 3 days of the week before: 5,000.',
      ]);
      expect(steps.marks[4].value, isNull);
      expect(
        p.note,
        'Today isn’t over, so these figures go up to yesterday. Last night’s '
        'sleep and today’s resting heart rate are in already.',
      );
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
      expect(f.lines, [
        'Workouts on 2 days. Your Fitbit has readings for 5 of 7 days.',
      ]);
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
      expect(
        of(clear, 'health:asleep_minutes').lines.last,
        endsWith('longer now, a bigger gap than your usual ups and downs.'),
      );
      final small = weeks(3);
      expect(small.headline, startsWith('You slept 7 h '));
      expect(small.headline, endsWith('a night on average'));
      expect(
        of(small, 'health:asleep_minutes').lines.last,
        isNot(contains('gap')),
      );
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
      expect(f.lines, [
        '1 not marked, on 1 day: Thu.',
        '1 skipped, on 1 day: Fri.',
      ]);
      expect(f.marks.map((m) => m.short), [
        null, null, '2/2', '1/2', '1/2', null, null, //
      ]);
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
        'Every dose that was due is marked as taken.',
        'Today so far: 0 of 2 taken.',
        'First 3 days of the week before: 2 of 6 taken.',
      ]);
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
      expect(
        last(LocalDay(2027, 3, 11)),
        'First 10 days of the month before: 1 cup, logged on 10 of 10 days.',
      );
      expect(
        last(LocalDay(2027, 3, 2)),
        'First day of the month before: 1 cup, logged on 1 of 1 day.',
      );
      expect(
        last(LocalDay(2027, 3, 31)),
        'Month before: 1 cup, logged on 28 of 28 days.',
      );
    });

    test('says which days were lowest and highest', () {
      final s = blank();
      s.health.addAll({
        dec(3): {DayMetric.steps: 9000},
        dec(5): {DayMetric.steps: 4000},
        dec(24): {DayMetric.steps: 50},
      });
      final f = of(summary(s, period: Period.month(today)), 'health:steps');
      expect(f.lines[1], 'From 4,000 on 5 Dec to 9,000 on 3 Dec.');
      expect(f.marks, hasLength(31));
      expect((f.marks[2].level, f.marks[23].level), (1, 0));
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

  test('without any entry nothing is claimed', () {
    for (final period in [
      Period.week(today, firstWeekday: _sunday),
      Period.month(today),
    ]) {
      final p = summary(blank(), period: period);
      expect(p.isEmpty, isTrue);
      expect(p.headline, 'Nothing logged yet this ${period.kind.word}');
      expect(p.note, isNull);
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
