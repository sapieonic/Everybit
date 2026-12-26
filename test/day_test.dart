import 'package:everybit/domain/day.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('a day runs from 04:00 to 04:00', () {
    final dec26 = LocalDay(2026, 12, 26);
    expect(at(2026, 12, 26, 3, 59).day, LocalDay(2026, 12, 25));
    expect(at(2026, 12, 26, 4).day, dec26);
    expect(at(2026, 12, 26, 23, 59).day, dec26);
    expect(at(2026, 12, 27, 0).day, dec26);
    expect(at(2026, 12, 27, 3, 59).day, dec26);
    expect(at(2026, 12, 27, 4).day, LocalDay(2026, 12, 27));
  });

  test('early hours cross month, year and leap day ends', () {
    expect(at(2027, 1, 1, 1).day, LocalDay(2026, 12, 31));
    expect(at(2028, 3, 1, 1).day, LocalDay(2028, 2, 29));
    expect(at(2027, 3, 1, 1).day, LocalDay(2027, 2, 28));
  });

  test('wallAt gives a time that belongs to the day', () {
    final day = LocalDay(2026, 12, 31);
    expect(day.wallAt(0, 30), DateTime.utc(2027, 1, 1, 0, 30));
    expect(day.wallAt(4, 0), DateTime.utc(2026, 12, 31, 4));
    for (var h = 0; h < 24; h++) {
      expect(LocalDay.ofWall(day.wallAt(h, 15)), day);
    }
  });

  test('the same instant can be a different day in another time zone', () {
    final instant = DateTime.utc(2026, 12, 26, 22);
    expect(Moment(instant, Duration.zero).day, LocalDay(2026, 12, 26));
    // 03:30 on the 27th in India still counts towards the 26th.
    expect(Moment(instant, india).day, LocalDay(2026, 12, 26));
    expect(
      Moment(instant, const Duration(hours: 9)).day,
      LocalDay(2026, 12, 27),
    );
  });

  test('changing the wall time keeps the offset exact', () {
    final m = at(2026, 12, 26, 0, 30);
    expect(m.utc, DateTime.utc(2026, 12, 25, 19));
    expect(m.wall, DateTime.utc(2026, 12, 26, 0, 30));
  });

  // Only bites where clocks change, so also run the tests with, for example,
  // TZ=Europe/Athens.
  test('an earlier day uses the offset the phone had then', () {
    for (var month = 1; month <= 12; month++) {
      final m = Moment.fromPhoneWall(DateTime.utc(2026, month, 15, 12));
      expect(m.offset, DateTime(2026, month, 15, 12).timeZoneOffset);
      expect(m.wall, DateTime.utc(2026, month, 15, 12));
    }
  });

  test('parse accepts real days only', () {
    expect(LocalDay.parse('2026-12-26'), LocalDay(2026, 12, 26));
    for (final bad in ['2026-02-30', '2026-13-01', '26-12-2026', '']) {
      expect(() => LocalDay.parse(bad), throwsFormatException);
    }
  });
}
