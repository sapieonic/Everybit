import 'dart:math';

import 'package:everybit/data/database.dart';
import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// What the entries of one day come to.

void main() {
  final day = LocalDay(2026, 12, 24);

  DaySummary summary(Tracker t, List<double> numbers) {
    final log = MadeUpLog();
    for (final (i, n) in numbers.indexed) {
      log.addAt(t, day.wallAt(8, i), number: n);
    }
    return DaySummary(t, log.entries);
  }

  group('a goal', () {
    Tracker goal(GoalKind kind, double value) => trackerOf(
      't',
      TrackerType.amount,
      unit: 'cup',
      goalKind: kind,
      goal: value,
    );

    test('is reached exactly at its number, however it adds up', () {
      for (final (parts, value) in [
        (List.filled(10, .1), 1.0),
        ([.1, .2], .3),
        ([.7, .1], .8),
        (List.filled(3, .33) + [.01], 1.0),
        (List.filled(100, .01), 1.0),
        ([1e9, .1, .2], 1000000000.3),
      ]) {
        final most = summary(goal(GoalKind.atMost, value), parts);
        final least = summary(goal(GoalKind.atLeast, value), parts);
        expect(most.overBy, 0, reason: '$parts');
        expect(least.stillToGo, 0, reason: '$parts');
        // Only the kind that is set has something to say.
        expect(most.stillToGo, isNull);
        expect(least.overBy, isNull);
      }
    });

    test('is missed by the smallest amount that can be typed', () {
      final most = summary(goal(GoalKind.atMost, 2), [1.5, .51]);
      expect(most.overBy, closeTo(.01, 1e-9));
      final least = summary(goal(GoalKind.atLeast, 2), [1.5, .49]);
      expect(least.stillToGo, closeTo(.01, 1e-9));
    });

    test('of a day without an entry is open, and no limit is broken', () {
      expect(summary(goal(GoalKind.atLeast, 8), []).stillToGo, 8);
      expect(summary(goal(GoalKind.atMost, 8), []).overBy, 0);
      expect(summary(goal(GoalKind.atLeast, 8), []).value, ('0', 'of 8 cups'));
    });

    test('of a reading goes by the latest one', () {
      final t = trackerOf(
        't',
        TrackerType.amount,
        unit: 'kg',
        goalKind: GoalKind.atMost,
        goal: 70,
      );
      expect(summary(t, [71, 70]).overBy, 0);
      expect(summary(t, [70, 71]).overBy, 1);
      expect(summary(t, [70, 71]).value, ('71', 'of at most 70 kg'));
      // Nobody weighs nothing.
      expect(summary(t, []).value, ('–', null));
    });
  });

  group('the latest reading', () {
    final weight = trackerOf('weight', TrackerType.amount, unit: 'kg');

    test('is the latest by time, whatever order they come in', () {
      final log = MadeUpLog()
        ..addAt(weight, day.wallAt(7, 0), number: 70)
        ..addAt(weight, day.wallAt(1, 0), number: 72) // after midnight
        ..addAt(weight, day.wallAt(21, 0), number: 71);
      final random = Random(1);
      for (var i = 0; i < 20; i++) {
        final s = DaySummary(weight, [...log.entries]..shuffle(random));
        expect(s.total, 72);
        expect([for (final e in s.entries) e.number], [70, 71, 72]);
      }
    });

    test('of the same minute is the one you saved last', () {
      final log = MadeUpLog()
        ..addAt(
          weight,
          day.wallAt(7, 0),
          number: 71,
          createdAt: DateTime.utc(2026, 12, 24, 9, 1),
        )
        ..addAt(
          weight,
          day.wallAt(7, 0),
          number: 70,
          createdAt: DateTime.utc(2026, 12, 24, 9),
        );
      expect(DaySummary(weight, log.entries).total, 71);
      expect(DaySummary(weight, log.entries.reversed.toList()).total, 71);
    });

    test('after a flight goes by what came later, not by the clock', () {
      // 22:00 in India, and an hour later at 12:30 in New York.
      final log = MadeUpLog()
        ..addAt(weight, day.wallAt(12, 30), offset: -300, number: 73)
        ..addAt(weight, day.wallAt(22, 0), offset: 330, number: 70);
      expect({for (final e in log.entries) e.day}, {day});
      expect(DaySummary(weight, log.entries).total, 73);
    });
  });

  test('takes only the entries of its own tracker', () {
    final (a, b) = (
      trackerOf('a', TrackerType.amount),
      trackerOf('b', TrackerType.amount),
    );
    final log = MadeUpLog()
      ..add(a, day, number: 1)
      ..add(b, day, number: 100);
    expect(DaySummary(a, log.entries).total, 1);
  });

  test('says yes, no and nothing apart', () {
    final t = trackerOf('t', TrackerType.yesNo);
    expect(summary(t, []).value, ('–', null));
    expect(summary(t, [0]).value, ('No', null));
    expect(summary(t, [0, 1, 0]).value, ('Yes', null));
  });

  test('reads well for any day, on Today and on the home screen', () {
    final random = Random(4);
    double amount() =>
        (1 + random.nextInt(random.nextBool() ? 300 : 300000)) / 100;
    for (var i = 0; i < 3000; i++) {
      final type = TrackerType.values[random.nextInt(4)];
      final isAmount = type == TrackerType.amount;
      final hasGoal = isAmount && random.nextBool();
      final t = trackerOf(
        't',
        type,
        unit: isAmount
            ? [null, 'ml', 'cup', 'glasses', 'kg'][random.nextInt(5)]
            : null,
        goalKind: hasGoal ? GoalKind.values[random.nextInt(2)] : null,
        goal: hasGoal ? amount() : null,
      );
      final log = MadeUpLog();
      for (var n = random.nextInt(5); n > 0; n--) {
        log.addAt(
          t,
          day.wallAt(8, n),
          number: switch (type) {
            TrackerType.amount => amount(),
            TrackerType.rating => 1.0 + random.nextInt(5),
            TrackerType.yesNo => random.nextInt(2).toDouble(),
            TrackerType.words => null,
          },
          words: type == TrackerType.words ? 'Secret soup' : null,
        );
      }
      final reason = 'case $i: ${t.unit} ${t.goalKind} ${t.goalValue}';
      final s = DaySummary(t, log.entries);
      expectReadable(s.value.$1, reason);
      expectReadable(s.value.$2, reason);
      final onHome = HomeNumber.of(s);
      expectReadable(onHome.value, reason);
      expectReadable(onHome.empty, reason);
      expect(onHome.value, isNot(contains('Secret')));
      // Once the day is over, it shows a day without entries.
      if (log.entries.isEmpty) expect(onHome.value, onHome.empty);
    }
  });

  group('many days', () {
    test('have each entry once, on its own day, and no holes', () {
      final random = Random(8);
      final trackers = [
        trackerOf('water', TrackerType.amount, unit: 'ml'),
        trackerOf('mood', TrackerType.rating),
        trackerOf('meals', TrackerType.words),
      ];
      final (from, to) = (LocalDay(2028, 2, 20), LocalDay(2028, 3, 10));
      final log = MadeUpLog();
      // From the evening before to the morning after, by any clock.
      for (var i = 0; i < 600; i++) {
        final t = trackers[random.nextInt(3)];
        log.addAt(
          t,
          from.date.add(Duration(minutes: random.nextInt(21 * 24 * 60))),
          offset: (random.nextInt(105) - 48) * 15,
          number: t.type == TrackerType.words ? null : 1.0 + random.nextInt(5),
          words: t.type == TrackerType.words ? 'Dosa $i' : null,
          note: i.isEven ? 'note $i' : null,
          tags: i % 7 == 0 ? ['tag $i'] : const [],
        );
      }
      final days = log.days(from, to, trackers);
      expect(
        [for (final d in days) '${d.day}'],
        [
          for (var d = 20; d <= 29; d++) '2028-02-$d',
          for (var d = 1; d <= 10; d++) '2028-03-${'$d'.padLeft(2, '0')}',
        ],
      );
      final found = <String>{};
      for (final d in days) {
        final own = [for (final s in d.trackers.values) ...s.entries];
        for (final e in own) {
          expect(found.add(e.id), isTrue);
          final wall = e.at.add(Duration(minutes: e.offsetMinutes));
          final early = wall.subtract(const Duration(hours: 4));
          expect('$early'.substring(0, 10), '${d.day}');
        }
        expect(d.loggedAnything, own.isNotEmpty);
        // Words and notes, in any order.
        expect(
          [...d.words]..sort(),
          [
            for (final e in own) ...[?e.words, ?e.note],
          ]..sort(),
        );
        expect(d.tags, {for (final e in own) ...e.tags});
      }
      bool isWithin(Entry e) =>
          !e.day.date.isBefore(from.date) && !e.day.date.isAfter(to.date);
      expect(found, {
        for (final e in log.entries)
          if (isWithin(e)) e.id,
      });
    });

    test('know how late an entry was, by the clock where you were', () {
      final t = trackerOf('coffee', TrackerType.amount);
      for (final offset in [-660, -210, 0, 330, 345, 840]) {
        final log = MadeUpLog();
        for (final (hour, minute, into) in [
          (4, 0, 0),
          (15, 30, 690),
          (23, 59, 1199),
          (0, 30, 1230),
          (3, 59, 1439),
        ]) {
          final e = log.addAt(t, day.wallAt(hour, minute), offset: offset);
          expect(minuteOfDay(e), into, reason: '$hour:$minute at $offset');
        }
      }
      // Coffee at 14:30 in New York isn't one after 15:00, though the clock at
      // home says 01:00.
      final log = MadeUpLog()
        ..addAt(t, day.wallAt(14, 30), offset: -300, number: 1);
      final d = log.days(day, day, [t]).single;
      expect(Habit.after(t.id, 15 * 60).happenedOn(d), isFalse);
      expect(Habit.after(t.id, 14 * 60).happenedOn(d), isTrue);
    });

    test('of a tracker that is gone do no harm', () {
      final log = MadeUpLog()
        ..add(trackerOf('gone', TrackerType.amount), day, number: 1);
      final d = log.days(day, day, []).single;
      expect(d.trackers, isEmpty);
      expect(d.tags, isEmpty);
    });

    test('the end before the start gives none', () {
      expect(MadeUpLog().days(day, day.addDays(-1), []), isEmpty);
    });

    test('a scale alone doesn’t mean the Fitbit was worn', () {
      expect(wasWorn({}), isFalse);
      expect(wasWorn({DayMetric.weight: 70, DayMetric.bodyFat: 20}), isFalse);
      expect(wasWorn({DayMetric.weight: 70, DayMetric.steps: 0}), isTrue);
    });
  });
}
