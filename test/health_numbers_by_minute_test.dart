import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_summary.dart';
import 'package:everybit/domain/sleep.dart';
import 'package:everybit/domain/zone.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart';

// The daily numbers of made-up records, against the slowest way to get them:
// walk through every minute, look at the clock, and count.

const _minute = Duration(minutes: 1);

void main() {
  final berlin = CityZone('Europe/Berlin');
  final sums = HealthSummary(berlin);

  /// The date on the clock that [r] goes by. It is the phone's own, unless the
  /// record was made in another zone.
  LocalDay dateAt(HealthRecord r, DateTime at) {
    final isHome = berlin.offsetAt(r.startAt).inMinutes == r.offsetMinutes;
    final offset = isHome
        ? berlin.offsetAt(at)
        : Duration(minutes: r.offsetMinutes);
    return Zone.dayAtOffset(at, offset);
  }

  /// Records over the three days around [start], some on top of each other.
  List<HealthRecord> some(
    Random random,
    HealthKind kind,
    DateTime start, {
    int count = 12,
    int longest = 400,
  }) => [
    for (var i = 0; i < count; i++)
      if (start.add(_minute * random.nextInt(3 * 1440)) case final from)
        saved(
          berlin,
          kind,
          from,
          // Now and then without any length.
          from.add(
            _minute * (random.nextInt(6) == 0 ? 0 : random.nextInt(longest)),
          ),
          number: random.nextInt(500).toDouble(),
          offset: random.nextInt(4) == 0
              ? const Duration(hours: 5, minutes: 30)
              : null,
          id: '$i',
        ),
  ];

  // Around both changes of the clocks, a change of year, and any other day.
  final starts = [
    LocalDay(2026, 3, 28),
    LocalDay(2026, 10, 24),
    LocalDay(2026, 12, 30),
    LocalDay(2026, 6, 10),
  ];
  List<LocalDay> around(LocalDay first) => [
    for (var i = -2; i < 6; i++) first.addDays(i),
  ];

  test('steps go to the date of their minute, and none is lost', () {
    for (var seed = 0; seed < 40; seed++) {
      final random = Random(seed), first = starts[seed % 4];
      // Some go on for more than a day, over a change of the clock as well.
      final records = some(
        random,
        HealthKind.steps,
        berlin.startOf(first),
        longest: 2200,
      );
      final expected = <LocalDay, double>{};
      for (final r in records) {
        final minutes = r.endAt.difference(r.startAt).inMinutes;
        for (var m = 0; m < max(1, minutes); m++) {
          expected.update(
            dateAt(r, r.startAt.add(_minute * m)),
            (sum) => sum + r.number! / max(1, minutes),
            ifAbsent: () => r.number! / max(1, minutes),
          );
        }
      }
      for (final day in around(first)) {
        final steps = sums.numbers(day, HealthKind.steps, records);
        expect(
          steps[DayMetric.steps],
          expected[day] == null ? isNull : closeTo(expected[day]!, 1e-6),
          reason: 'seed $seed, $day',
        );
      }
    }
  });

  test('a minute with two workouts is one minute of exercise', () {
    for (var seed = 0; seed < 40; seed++) {
      final random = Random(seed), first = starts[seed % 4];
      final records = some(
        random,
        HealthKind.exercise,
        berlin.startOf(first),
        longest: 200,
      );
      final active = <LocalDay, Set<DateTime>>{};
      for (final r in records) {
        for (var at = r.startAt; at.isBefore(r.endAt); at = at.add(_minute)) {
          (active[dateAt(r, at)] ??= {}).add(at);
        }
      }
      for (final day in around(first)) {
        expect(sums.numbers(day, HealthKind.exercise, records), {
          if (active[day] case final minutes?)
            DayMetric.exerciseMinutes: minutes.length,
        }, reason: 'seed $seed, $day');
      }
    }
  });

  test('the average heart rate has each minute once, from any records', () {
    for (var seed = 0; seed < 40; seed++) {
      final random = Random(seed), first = starts[seed % 4];
      final minutes = <LocalDay, Map<int, List<double>>>{};
      final records = [
        for (final r in some(
          random,
          HealthKind.heartRate,
          berlin.startOf(first),
          longest: 90,
        ))
          () {
            final samples = [
              for (
                var s = 0;
                s <= r.endAt.difference(r.startAt).inSeconds;
                s += 1 + random.nextInt(200)
              )
                (second: s, bpm: 50.0 + random.nextInt(90)),
            ];
            for (final s in samples) {
              final at = r.startAt.add(Duration(seconds: s.second));
              final day = minutes[dateAt(r, at)] ??= {};
              (day[at.millisecondsSinceEpoch ~/ 60000] ??= []).add(s.bpm);
            }
            return r.copyWith(
              detail: Value(HeartDetail(samples).encode()),
              number: const Value(null),
            );
          }(),
      ];
      double mean(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;
      for (final day in around(first)) {
        final found = sums.numbers(day, HealthKind.heartRate, records);
        final own = minutes[day];
        expect(
          found[DayMetric.averageHeartRate],
          own == null ? isNull : closeTo(mean(own.values.map(mean)), 1e-9),
          reason: 'seed $seed, $day',
        );
      }
    }
  });

  test('a record changes no day but those that are added up again for it', () {
    // Only the days that daysTouchedBy names are worked out again when a record
    // comes or goes. Any other day that changes would show an old number.
    for (var seed = 0; seed < 60; seed++) {
      final random = Random(seed), first = starts[seed % 4];
      final start = berlin.startOf(first);
      final nights = [
        for (var i = 0; i < 4; i++)
          if (start.add(
                Duration(hours: 24 * i - 3, minutes: random.nextInt(300)),
              )
              case final from)
            saved(
              berlin,
              HealthKind.sleep,
              from,
              from.add(_minute * (60 + random.nextInt(500))),
              id: 'night $i',
            ),
      ];
      final dayOf = sums.daysOfSleep(nights);
      final sleep = [for (final n in nights) n.copyWith(day: dayOf[n.id])];
      for (final kind in HealthKind.values) {
        if (kind == HealthKind.sleep) continue;
        final others = [
          for (final r in some(
            random,
            kind,
            start,
            // One reading of the night takes no time.
            longest: HealthSummary.needsSleep(kind) ? 2 : 300,
          ))
            if (kind == HealthKind.heartRate)
              r.copyWith(
                detail: Value(
                  HeartDetail([
                    (second: 0, bpm: 60),
                    (second: r.endAt.difference(r.startAt).inSeconds, bpm: 80),
                  ]).encode(),
                ),
              )
            else if (HealthSummary.needsSleep(kind))
              // Measured in the zone of its night, as one watch does both. With
              // two zones, and a night that ends before midnight, a day is
              // missed.
              r.copyWith(offsetMinutes: berlin.offsetAt(r.startAt).inMinutes)
            else
              r,
        ];
        for (final r in others.take(6)) {
          final rest = [
            for (final x in others)
              if (x.id != r.id) x,
          ];
          final touched = sums.daysTouchedBy(r);
          for (final day in around(first)) {
            if (touched.contains(day)) continue;
            expect(
              sums.numbers(day, kind, others, sleep: sleep),
              sums.numbers(day, kind, rest, sleep: sleep),
              reason: 'seed $seed, ${kind.code}, $day: $r',
            );
          }
        }
      }
    }
  });

  group('made-up nights', () {
    // Without a change of the clock, as a night that has one is shown on a clock
    // that goes on, and then seems to run into the sleep after it.
    final delhi = CityZone('Asia/Kolkata');
    final counts = HealthSummary(delhi);

    /// A day and a half of sleep in pieces, from the evening of [day] on. With
    /// [copies], some of it is there twice, a little different.
    List<HealthRecord> pieces(Random random, LocalDay day, bool copies) {
      final out = <HealthRecord>[];
      var at = delhi
          .startOf(day)
          .add(Duration(hours: 17, minutes: random.nextInt(400)));
      while (out.length < 7) {
        final minutes = 5 + random.nextInt(random.nextBool() ? 90 : 420);
        final to = at.add(_minute * minutes);
        final awake = random.nextInt(minutes ~/ 4 + 1);
        final deep = random.nextInt(minutes - awake);
        void add(DateTime from, DateTime to, String id, {bool known = true}) =>
            out.add(
              saved(
                delhi,
                HealthKind.sleep,
                from,
                to,
                id: id,
                detail: known
                    ? stages([
                        (SleepStage.deep, deep),
                        (SleepStage.awake, awake),
                        (SleepStage.light, minutes - awake - deep),
                      ])
                    : null,
              ),
            );
        add(at, to, '${out.length}', known: random.nextInt(3) > 0);
        if (copies && random.nextInt(3) == 0) {
          // As long as the other, or only a piece of it.
          final late = random.nextBool() ? 5 : minutes;
          add(
            at.add(_minute * random.nextInt(late)),
            to.add(_minute * random.nextInt(9)),
            '${out.length}',
            known: false,
          );
          at = to.add(_minute * 10);
        } else {
          at = to;
        }
        at = at.add(_minute * random.nextInt(random.nextBool() ? 100 : 500));
      }
      return out;
    }

    String write(SleepBlock b) =>
        '${b.start} to ${b.end}, ${b.pieces}, ${b.asleep}, ${b.inBed}';

    for (final copies in [false, true]) {
      test('${copies ? 'with copies, ' : ''}no minute is slept twice, and the '
          'order of the records says nothing', () {
        for (var seed = 0; seed < 150; seed++) {
          final random = Random(seed);
          final records = pieces(random, starts[seed % 4], copies);
          final sleep = DaySleep.of(records);
          final all = [?sleep.night, ...sleep.naps];
          // Everything that was recorded is in one of them, once.
          final parts = [for (final b in all) ...b.parts]
            ..sort((a, b) => a.start.compareTo(b.start));
          for (var i = 1; i < parts.length; i++) {
            expect(
              parts[i].start.isBefore(parts[i - 1].end),
              isFalse,
              reason: 'seed $seed',
            );
          }
          if (!copies) expect(parts, hasLength(records.length));
          for (final b in all) {
            expect(b.asleep, inInclusiveRange(0, b.inBed), reason: '$seed');
            expect(
              b.breaks.every((m) => m >= 0 && m <= 6 * 60),
              isTrue,
              reason: 'seed $seed: ${b.breaks}',
            );
            // In bed, and the breaks, make up the whole time.
            expect(
              b.inBed + b.breaks.fold(0.0, (a, b) => a + b),
              b.end.difference(b.start).inMinutes,
              reason: 'seed $seed',
            );
          }
          final days = counts.daysOfSleep(records);
          for (var i = 0; i < 5; i++) {
            final other = [...records]..shuffle(random);
            // Nothing that lasts no time makes a difference, wherever it is.
            final at = other.first.startAt.add(_minute * random.nextInt(300));
            other.insert(
              random.nextInt(other.length),
              saved(delhi, HealthKind.sleep, at, at, id: 'none'),
            );
            final again = DaySleep.of(other);
            expect(
              [
                again.night,
                ...again.naps,
              ].map((b) => b == null ? '' : write(b)),
              [
                sleep.night,
                ...sleep.naps,
              ].map((b) => b == null ? '' : write(b)),
              reason: 'seed $seed',
            );
            expect(
              counts.daysOfSleep(other)..remove('none'),
              days,
              reason: 'seed $seed',
            );
          }
        }
      });
    }

    test('a short copy inside a long one hides nothing that comes later', () {
      DateTime at(int hour, int minute) =>
          delhi.at(2026, 6, hour > 12 ? 9 : 10, hour, minute);
      HealthRecord one(String id, DateTime from, DateTime to) =>
          saved(delhi, HealthKind.sleep, from, to, id: id);
      // The second ends long before the first one does, so the third still runs
      // into the first.
      final night = DaySleep.of([
        one('a', at(22, 0), at(6, 0)),
        one('b', at(23, 0), at(23, 50)),
        one('c', at(5, 30), at(7, 0)),
      ]);
      expect(night.naps, isEmpty);
      expect(night.night!.pieces, 1);
      expect(night.night!.asleep, 8 * 60);
    });

    test('sleep counts for the day it ends, or for the morning after', () {
      for (var seed = 0; seed < 150; seed++) {
        final random = Random(seed);
        final records = pieces(random, starts[seed % 4], false);
        final days = counts.daysOfSleep(records);
        for (final r in records) {
          final ends = delhi.dayOf(r.endAt);
          final began = r.startAt.add(delhi.offsetAt(r.startAt)).hour;
          expect(
            [ends, if (began >= 18) ends.addDays(1)],
            contains(days[r.id]),
            reason: 'seed $seed: $r',
          );
        }
      }
    });
  });
}
