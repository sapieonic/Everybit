import 'dart:math';

import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wall_clocks.dart';

// The evening reminder over months of logging now and then, on the clock of a
// real zone. As in dose_months_test.dart, the test has its own idea of which
// evenings need one.

typedef _Alarm = ({EveningReminder reminder, DateTime setFor, DateTime moment});

void main() {
  for (final (city, start) in [
    ('Europe/Berlin', LocalDay(2026, 9, 14)),
    ('America/New_York', LocalDay(2027, 10, 2)),
    ('Australia/Lord_Howe', LocalDay(2027, 9, 1)),
    ('Asia/Kolkata', LocalDay(2027, 11, 20)),
  ]) {
    test('$city: one on each evening without an entry, and on no other', () {
      final clock = WallClock(city);
      var stayedAway = 0, rang = 0, most = 0;
      for (var seed = 0; seed < 12; seed++) {
        final random = Random(seed);
        final minute = const [1260, 1439, 0, 150, 239, 240, 300][seed % 7];
        final choice = EveningChoice(
          on: true,
          at: ClockTime(minute ~/ 60, minute % 60),
        );
        final first = indexOf(start), logged = <int>{};
        var now = clock.momentOf(wallOf(first, 241));
        final alarms = <int, _Alarm>{};
        final came = <(int, DateTime)>[];
        DateTime wall() => clock.wallAt(now);

        void sync() {
          final plan = planEvenings(
            choice,
            done: {for (final d in logged) dayAt(d)},
            now: wall(),
          );
          alarms.clear();
          for (final r in plan) {
            expect(r.id, greaterThan(eveningNumbers), reason: '$r');
            final at = r.next(wall())!;
            alarms[r.id] = (
              reminder: r,
              setFor: at,
              moment: clock.momentOf(at),
            );
          }
          // No two share a number, or one would push out the other.
          expect(alarms, hasLength(plan.length), reason: '$city, seed $seed');
          most = max(most, alarms.length);
        }

        sync();
        final expected = <int>[];
        while (now.isBefore(clock.momentOf(wallOf(first + 270, 600)))) {
          final before = wall();
          final minutes = random.nextInt(12) == 0
              ? random.nextInt(54 * 24 * 60)
              : 1 + random.nextInt(24 * 60);
          var to = now.add(Duration(minutes: minutes, seconds: 30));
          while (clock.isRepeating(to)) {
            to = to.add(const Duration(hours: 1));
          }
          while (true) {
            final due =
                alarms.entries
                    .where((a) => !a.value.moment.isAfter(to))
                    .toList()
                  ..sort((a, b) => a.value.moment.compareTo(b.value.moment));
            if (due.isEmpty) break;
            final MapEntry(key: id, value: a) = due.first;
            now = a.moment;
            final about = a.reminder.dayShownAt(wall());
            came.add((indexOf(about), wall()));
            expect(
              a.reminder.title,
              contains(weekdayNames[weekdayOf(indexOf(about)) - 1]),
            );
            // It stays until 04:00, when its day is over.
            expect(
              a.reminder.endOf(about),
              wallOf(indexOf(about) + 1, 240),
              reason: '${a.reminder}',
            );
            if (a.reminder.repeats) {
              final week = a.setFor.add(const Duration(days: 7));
              alarms[id] = (
                reminder: a.reminder,
                setFor: week,
                moment: clock.momentOf(week),
              );
            } else {
              alarms.remove(id);
            }
          }
          now = to;
          final from = indexOf(LocalDay.ofWall(before)) - 1;
          final today = indexOf(LocalDay.ofWall(wall()));
          for (var day = from; day <= today; day++) {
            final at = wallOf(day, minute);
            if (!at.isAfter(before) || at.isAfter(wall())) continue;
            logged.contains(day) ? stayedAway++ : expected.add(day);
          }
          if (random.nextInt(3) > 0) logged.add(today);
          // Taken back at once. After its time it doesn't come any more, but
          // it does when that is still ahead.
          if (random.nextInt(6) == 0) logged.remove(today);
          // Forgotten earlier, and added now.
          if (random.nextInt(4) == 0) logged.add(today - 1 - random.nextInt(9));
          sync();
        }
        expect(
          [for (final (day, _) in came) day],
          expected,
          reason: '$city, seed $seed, at $minute',
        );
        for (final (day, at) in came) {
          final due = wallOf(day, minute);
          expect(
            at.difference(due).inMinutes,
            clock.isSkipped(due) ? inInclusiveRange(0, 60) : 0,
            reason: '$city, seed $seed: $at',
          );
        }
        rang += came.length;
      }
      expect(rang, greaterThan(1000));
      expect(stayedAway, greaterThan(100));
      // The README counts on this for Android's limit.
      expect(most, 14);
    });
  }

  test('its numbers never meet those of medicines, in any year', () {
    final seen = <int>{};
    for (var weekday = 1; weekday <= 7; weekday++) {
      seen.add(
        EveningReminder(due: const ClockTime(21, 0), weekday: weekday).id,
      );
    }
    // 1 January 2020 is day 0. No phone with this app has an older clock.
    for (var day = 0; day < 40 * 366; day++) {
      seen.add(
        EveningReminder(due: const ClockTime(21, 0), day: dayAt(day)).id,
      );
    }
    expect(seen, hasLength(7 + 40 * 366));
    // Android keeps them in 32 bits.
    expect(seen.reduce(min), greaterThan(eveningNumbers));
    expect(seen.reduce(max), lessThan(1 << 31));
  });
}
