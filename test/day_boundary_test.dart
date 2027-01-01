import 'dart:math';

import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/zone.dart';
import 'package:flutter_test/flutter_test.dart';

import 'health_helpers.dart' show CityZone;

// Which day something belongs to, where calendars and clocks are awkward.

/// Clocks that change by an hour or half of one, at night, at midnight or
/// never, from the far west to the far east.
const _cities = [
  'Europe/Berlin',
  'America/New_York',
  'America/St_Johns', // -03:30
  'America/Santiago', // changes at midnight
  'Africa/Cairo', // changes at midnight
  'Asia/Kolkata',
  'Asia/Kathmandu', // +05:45
  'Australia/Lord_Howe', // changes by half an hour
  'Pacific/Chatham', // +12:45
  'Pacific/Kiritimati', // +14:00
  'Pacific/Pago_Pago', // -11:00
];

void main() {
  test('a day is the date it was four hours earlier, at any minute', () {
    for (final from in [
      DateTime.utc(2026, 12, 31),
      DateTime.utc(2027, 2, 28),
      DateTime.utc(2028, 2, 28), // a leap year
      DateTime.utc(2100, 2, 28), // none, though it divides by four
      DateTime.utc(2026, 4, 30),
    ]) {
      for (var m = 0; m < 3 * 24 * 60; m += 7) {
        final wall = from.add(Duration(minutes: m));
        final early = wall.subtract(const Duration(hours: 4));
        expect(
          LocalDay.ofWall(wall),
          LocalDay(early.year, early.month, early.day),
          reason: '$wall',
        );
      }
    }
    // To the last moment.
    expect(
      LocalDay.ofWall(DateTime.utc(2027, 1, 1, 3, 59, 59, 999, 999)),
      LocalDay(2026, 12, 31),
    );
  });

  test('counting days forth and back ends where it began', () {
    final random = Random(1);
    for (var i = 0; i < 500; i++) {
      final a = LocalDay(
        1990 + random.nextInt(130),
        1,
        1 + random.nextInt(366),
      );
      final n = random.nextInt(4000) - 2000;
      final b = a.addDays(n);
      final reason = '$a and $n days';
      expect(b.daysSince(a), n, reason: reason);
      expect(b.addDays(-n), a, reason: reason);
      expect(b.compareTo(a).sign, n.sign, reason: reason);
      expect(LocalDay.parse('$b'), b, reason: reason);
      // Seven days on is the same weekday.
      expect(b.addDays(7).date.weekday, b.date.weekday, reason: reason);
      // As text, days sort as they do on a calendar. The database relies on it.
      expect('$b'.compareTo('$a').sign, n.sign, reason: reason);
    }
  });

  test('changing clocks never repeat, skip or turn back a day', () {
    for (final city in _cities) {
      final zone = CityZone(city);
      final hours = <LocalDay, double>{};
      LocalDay? before;
      for (
        var at = DateTime.utc(2026);
        at.isBefore(DateTime.utc(2027));
        at = at.add(const Duration(minutes: 15))
      ) {
        final m = Moment(at, zone.offsetAt(at));
        final day = m.day;
        if (before != null && day != before) {
          expect(day, before.addDays(1), reason: '$city at $at');
          expect((m.wall.hour, m.wall.minute), (4, 0), reason: '$city at $at');
        }
        before = day;
        hours[day] = (hours[day] ?? 0) + .25;
      }
      final whole = hours.values.skip(1).toList()..removeLast();
      expect(whole, hasLength(greaterThanOrEqualTo(363)), reason: city);
      final odd = whole.where((h) => h != 24).toList()..sort();
      expect(odd, switch (city) {
        'Asia/Kolkata' ||
        'Asia/Kathmandu' ||
        'Pacific/Kiritimati' ||
        'Pacific/Pago_Pago' => isEmpty,
        'Australia/Lord_Howe' => [23.5, 24.5],
        _ => [23, 25],
      }, reason: city);
    }
  });

  test('a time keeps its clock and its day, however far the zone', () {
    for (var minutes = -12 * 60; minutes <= 14 * 60; minutes += 15) {
      final offset = Duration(minutes: minutes);
      for (final wall in [
        DateTime.utc(2027, 1, 1, 0, 30),
        DateTime.utc(2028, 2, 29, 23, 59),
        DateTime.utc(2028, 3, 1, 3, 59),
        DateTime.utc(2028, 3, 1, 4),
      ]) {
        final m = Moment.fromWall(wall, offset);
        expect(m.wall, wall, reason: '$offset');
        expect(m.utc.difference(wall), -offset, reason: '$offset');
        expect(m.day, LocalDay.ofWall(wall), reason: '$offset');
        // The same instant told by another clock is another saved time.
        final elsewhere = Moment(m.utc, offset + const Duration(minutes: 15));
        expect(elsewhere == m, isFalse);
        expect(Moment(m.utc, offset), m);
        expect(Moment(m.utc, offset).hashCode, m.hashCode);
      }
    }
  });

  test('every time of a day is within it, in the order you live it', () {
    for (final day in [LocalDay(2026, 12, 31), LocalDay(2028, 2, 28)]) {
      DateTime? before;
      for (var i = 0; i < 24 * 60; i++) {
        final minute = (dayStartHour * 60 + i) % (24 * 60);
        final wall = day.wallAt(minute ~/ 60, minute % 60);
        expect(LocalDay.ofWall(wall), day);
        expect(minuteAfterDayStart(wall), i);
        if (before != null) {
          expect(wall.difference(before), const Duration(minutes: 1));
        }
        before = wall;
      }
    }
  });

  test('a date of the Fitbit begins at midnight, also when there is none', () {
    void check(Zone zone, String name) {
      for (
        var day = LocalDay(2026, 1, 1);
        day.date.year == 2026;
        day = day.addDays(1)
      ) {
        final start = zone.startOf(day);
        expect(zone.dayOf(start), day, reason: '$name $day');
        expect(
          zone.dayOf(start.subtract(const Duration(seconds: 1))),
          day.addDays(-1),
          reason: '$name $day',
        );
      }
    }

    // Whatever zone this machine is in.
    check(const PhoneZone(), 'this machine');
    for (final city in _cities) {
      check(CityZone(city), city);
    }
  });

  test('a night over a clock change ends when the clock said so', () {
    final zone = CityZone('Europe/Berlin');
    for (final (start, end, clock) in [
      // Forward at 02:00 on 29 March: 23:00 and seven hours is 07:00.
      (zone.at(2026, 3, 28, 23), 7, DateTime.utc(2026, 3, 29, 7)),
      // Back at 03:00 on 25 October: 23:00 and seven hours is 05:00.
      (zone.at(2026, 10, 24, 23), 7, DateTime.utc(2026, 10, 25, 5)),
      (zone.at(2026, 6, 1, 23), 7, DateTime.utc(2026, 6, 2, 6)),
    ]) {
      final saved = zone.offsetAt(start).inMinutes;
      final at = start.add(Duration(hours: end));
      expect(zone.clockAt(at, start: start, saved: saved), clock);
      // A night in India, looked at in Berlin, keeps the clock of India.
      expect(
        zone.clockAt(at, start: start, saved: 330),
        at.add(const Duration(hours: 5, minutes: 30)),
      );
    }
  });
}
