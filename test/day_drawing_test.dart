import 'dart:math';

import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/day_arc.dart';
import 'package:everybit/domain/day_readings.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/zone.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart' show CityZone, saved;

// What is drawn of one day: the arc on Today, and the lines of the Fitbit.

void main() {
  final day = LocalDay(2026, 12, 27);
  final start = day.wallAt(4, 0);

  group('the arc', () {
    test('has everything on it, in the order it happened', () {
      final random = Random(1);
      for (var i = 0; i < 500; i++) {
        // From the evening before to the end of the day.
        final things = [
          for (var n = random.nextInt(8); n > 0; n--)
            start.add(Duration(minutes: random.nextInt(24 * 60))),
        ]..sort();
        final asleepFrom = random.nextBool()
            ? start.subtract(Duration(minutes: random.nextInt(12 * 60)))
            : null;
        final arc = DayArc(day, asleepFrom: asleepFrom, things: things);
        final reason = 'case $i: $asleepFrom $things';
        for (final t in [?asleepFrom, ...things]) {
          expect(t.isBefore(arc.start), isFalse, reason: reason);
          expect(t.isAfter(arc.end), isFalse, reason: reason);
        }
        final places = [for (final t in things) arc.at(t)];
        expect(places, [...places]..sort(), reason: reason);
        expect(arc.at(arc.start), 0);
        expect(arc.at(arc.end), 1);
        expect(arc.at(arc.start.subtract(const Duration(days: 1))), 0);
        expect(arc.at(arc.end.add(const Duration(days: 1))), 1);
        // It ends at one of two times, and starts on a full hour.
        expect(arc.end, anyOf(day.wallAt(0, 0), day.addDays(1).wallAt(4, 0)));
        expect((arc.start.minute, arc.start.second), (0, 0));
      }
    });

    test('at midnight itself still ends at midnight', () {
      expect(DayArc(day, things: [day.wallAt(0, 0)]).end, day.wallAt(0, 0));
      expect(
        DayArc(day, things: [day.wallAt(0, 1)]).end,
        day.addDays(1).wallAt(4, 0),
      );
    });

    test('keeps every mark, in order and apart, with room for them', () {
      final random = Random(2);
      for (var i = 0; i < 1000; i++) {
        final limit = 100.0 + random.nextInt(500);
        final places = [
          for (var n = random.nextInt(25); n > 0; n--)
            random.nextDouble() * limit,
        ]..sort();
        final groups = arcGroups([
          for (final (i, p) in places.indexed) (p, i),
        ], limit: limit);
        final reason = 'case $i: $places up to $limit';
        expect(
          [for (final g in groups) ...g.things],
          [for (var i = 0; i < places.length; i++) i],
          reason: reason,
        );
        for (final (i, g) in groups.indexed) {
          expect(g.centre, inInclusiveRange(0, limit + 1e-9), reason: reason);
          if (i > 0) {
            expect(
              g.centre - groups[i - 1].centre,
              greaterThanOrEqualTo(markGap - 1e-9),
              reason: reason,
            );
          }
        }
      }
    });
  });

  group('the Fitbit', () {
    const offset = Duration(hours: 5, minutes: 30);
    final zone = CityZone('Asia/Kolkata');

    /// A record that starts [from] minutes into the day.
    HealthRecord record(
      HealthKind kind,
      int from,
      int minutes, {
      double? number,
      String? detail,
    }) {
      final at = start.subtract(offset).add(Duration(minutes: from));
      return saved(
        zone,
        kind,
        at,
        at.add(Duration(minutes: minutes)),
        number: number,
        detail: detail,
        offset: offset,
      );
    }

    DayReadings read(List<HealthRecord> records, [LocalDay? on]) =>
        DayReadings.of(on ?? day, records, zone: zone);

    test('steps are neither lost nor counted twice between days', () {
      final random = Random(3);
      for (var i = 0; i < 300; i++) {
        final records = [
          for (var n = 1 + random.nextInt(6); n > 0; n--)
            record(
              HealthKind.steps,
              // Over the start and the end of the day too.
              random.nextInt(28 * 60) - 120,
              random.nextInt(4) == 0 ? 0 : random.nextInt(300),
              number: random.nextInt(5000).toDouble(),
            ),
        ];
        final hours = [
          for (var d = -1; d <= 1; d++)
            ...read(records, day.addDays(d)).stepsByHour,
        ];
        final all = records.fold(0.0, (sum, r) => sum + r.number!);
        expect(
          hours.nonNulls.fold(0.0, (a, b) => a + b),
          closeTo(all, 1e-6),
          reason: 'case $i',
        );
        // Minute by minute, for the hours of this day.
        final own = List.filled(24, 0.0);
        for (final r in records) {
          final length = r.endAt.difference(r.startAt).inMinutes;
          final from = r.startAt.add(offset).difference(start).inMinutes;
          for (var m = 0; m < max(1, length); m++) {
            final at = from + m;
            if (at < 0 || at >= 24 * 60) continue;
            own[at ~/ 60] += r.number! / max(1, length);
          }
        }
        for (var h = 0; h < 24; h++) {
          expect(
            hours[24 + h] ?? 0,
            closeTo(own[h], 1e-6),
            reason: 'case $i, $h',
          );
        }
      }
    });

    test('an hour with no steps is not one that nothing is known of', () {
      final r = read([record(HealthKind.steps, 60, 60, number: 0)]);
      expect(r.stepsByHour[1], 0);
      expect(r.stepsByHour[2], isNull);
      expect(r.isEmpty, isFalse);
    });

    test('the heart line stays between the lowest and the highest', () {
      final random = Random(5);
      for (var i = 0; i < 200; i++) {
        final samples = <(double, double)>[];
        final records = <HealthRecord>[];
        for (var n = random.nextInt(8); n > 0; n--) {
          final from = random.nextInt(26 * 60) - 60;
          final own = [
            for (var s = 0; s < 1 + random.nextInt(30); s++)
              (second: s * 150, bpm: 45.0 + random.nextInt(120)),
          ];
          records.add(
            record(
              HealthKind.heartRate,
              from,
              90,
              detail: HeartDetail(own).encode(),
            ),
          );
          for (final s in own) {
            final m = from + s.second / 60;
            if (m >= 0 && m < 24 * 60) samples.add((m, s.bpm));
          }
        }
        final r = read(records..shuffle(random));
        final reason = 'case $i';
        if (samples.isEmpty) {
          expect(r.heart, isEmpty, reason: reason);
          expect((r.latestHeart, r.lowest, r.highest), (null, null, null));
          continue;
        }
        final beats = [for (final (_, bpm) in samples) bpm];
        expect(r.lowest, beats.reduce(min), reason: reason);
        expect(r.highest, beats.reduce(max), reason: reason);
        expect(
          r.latestHeart!.minute,
          samples.map((s) => s.$1).reduce(max),
          reason: reason,
        );
        final points = [for (final piece in r.heart) ...piece];
        for (final (i, p) in points.indexed) {
          expect(
            p.bpm,
            inInclusiveRange(r.lowest!, r.highest!),
            reason: reason,
          );
          if (i > 0) expect(p.minute, greaterThan(points[i - 1].minute));
        }
        // No stroke is drawn over a long time without a sample.
        for (final piece in r.heart) {
          for (var i = 1; i < piece.length; i++) {
            expect(
              piece[i].minute - piece[i - 1].minute,
              lessThanOrEqualTo(45),
            );
          }
        }
        for (var i = 1; i < r.heart.length; i++) {
          expect(
            r.heart[i].first.minute - r.heart[i - 1].last.minute,
            greaterThan(45),
          );
        }
      }
    });

    test('a night over a clock change ends when the clock said so', () {
      final berlin = CityZone('Europe/Berlin');
      for (final (d, end) in [
        // From 23:00 to 07:00 is seven hours in March and nine in October.
        (LocalDay(2026, 3, 29), berlin.at(2026, 3, 29, 7)),
        (LocalDay(2026, 10, 25), berlin.at(2026, 10, 25, 7)),
      ]) {
        final before = d.addDays(-1).date;
        final from = berlin.at(before.year, before.month, before.day, 23);
        final night = saved(berlin, HealthKind.sleep, from, end);
        expect(DayReadings.of(d, [night], zone: berlin).asleep, [
          (from: 0.0, to: 180.0),
        ], reason: '$d');
        expect(DayReadings.of(d.addDays(-1), [night], zone: berlin).asleep, [
          (from: 1140.0, to: 1440.0),
        ], reason: '$d');
      }
    });

    test('records without a value are passed over', () {
      final r = read([
        record(HealthKind.steps, 60, 60),
        record(HealthKind.heartRate, 60, 60),
        record(HealthKind.heartRate, 60, 60, detail: '{"samples":[]}'),
        record(HealthKind.sleep, 60, 0),
      ]);
      expect(r.isEmpty, isTrue);
      expect(r.heart, isEmpty);
    });
  });

  test('a zone tells the date at any instant, whatever day it is here', () {
    final at = DateTime.utc(2026, 12, 31, 20);
    expect(Zone.dayAtOffset(at, Duration.zero), LocalDay(2026, 12, 31));
    expect(
      Zone.dayAtOffset(at, const Duration(hours: 5, minutes: 30)),
      LocalDay(2027, 1, 1),
    );
    // The same instant, however it is written down.
    expect(
      Zone.dayAtOffset(at.toLocal(), const Duration(hours: 5, minutes: 30)),
      LocalDay(2027, 1, 1),
    );
  });
}
