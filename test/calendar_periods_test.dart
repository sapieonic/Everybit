import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/period.dart';
import 'package:flutter_test/flutter_test.dart';

// Weeks and months over many years, for people whose week starts on any day.

void main() {
  test('every day is in one week, whichever day that starts on', () {
    for (var first = 0; first < 7; first++) {
      var week = Period.week(LocalDay(2027, 12, 1), firstWeekday: first);
      // Over two New Years and a leap day.
      for (
        var day = week.first;
        day.compareTo(LocalDay(2029, 2, 1)) < 0;
        day = day.addDays(1)
      ) {
        final own = Period.week(day, firstWeekday: first);
        if (day.compareTo(week.last) > 0) {
          expect(own.previous, week, reason: '$day, from $first');
          expect(own.first, day, reason: '$day, from $first');
          week = own;
        }
        expect(own, week, reason: '$day, from $first');
        expect(own.hashCode, week.hashCode);
        expect(own.contains(day), isTrue);
        expect(own.first.date.weekday % 7, first);
        expect(own.length, 7);
      }
    }
  });

  test('every day is in one month, and months follow on', () {
    var month = Period.month(LocalDay(2027, 12, 1));
    for (
      var day = month.first;
      day.compareTo(LocalDay(2029, 4, 1)) < 0;
      day = day.addDays(1)
    ) {
      final own = Period.month(day);
      if (day.compareTo(month.last) > 0) {
        expect(day.date.day, 1);
        expect(own.previous, month, reason: '$day');
        month = own;
      }
      expect(own, month, reason: '$day');
      expect(own.contains(day), isTrue);
    }
    // A week is never a month, though both can begin on the same day.
    final day = LocalDay(2027, 2, 1);
    expect(Period.week(day, firstWeekday: 1) == Period.month(day), isFalse);
  });

  test('going back and forth by weeks or months lands in the right one', () {
    for (
      var day = LocalDay(2027, 12, 1);
      day.compareTo(LocalDay(2028, 4, 5)) < 0;
      day = day.addDays(1)
    ) {
      for (var by = 1; by <= 26; by++) {
        // By counting months, with no dates involved.
        final all = day.date.year * 12 + day.date.month - 1 - by;
        final back = Period.move(PeriodKind.month, day, -by);
        expect(
          (back.date.year, back.date.month),
          (all ~/ 12, all % 12 + 1),
          reason: '$day back $by',
        );
        expect(back.date.day, lessThanOrEqualTo(day.date.day));
        final forth = Period.move(PeriodKind.month, back, by);
        expect(Period.month(forth), Period.month(day), reason: '$day $by');
        expect(Period.move(PeriodKind.week, day, -by).daysSince(day), -7 * by);
      }
    }
  });

  test('a title names one week only, as far back as you go', () {
    // After six years, the same dates fall on the same weekdays again.
    for (final today in [
      LocalDay(2026, 12, 31),
      LocalDay(2027, 1, 1),
      LocalDay(2027, 1, 12),
      LocalDay(2028, 2, 29),
    ]) {
      for (final first in [0, 1, 6]) {
        final titles = <String, Period>{};
        for (var by = 0; by < 700; by++) {
          final week = Period.week(today.addDays(-7 * by), firstWeekday: first);
          final title = week.dates(today);
          expect(titles[title], isNull, reason: '$title, seen on $today');
          titles[title] = week;
          expect(week.near(today), switch (by) {
            0 => 'This week',
            1 => 'Last week',
            _ => null,
          });
        }
      }
    }
  });

  test('a country without a table of its own starts on a day of the week', () {
    for (var a = 65; a <= 90; a++) {
      for (var b = 65; b <= 90; b++) {
        final code = String.fromCharCodes([a, b]);
        expect(firstWeekdayIn(code), isIn([0, 1, 5, 6]), reason: code);
      }
    }
    // One letter of a code, or two codes at once, are no country.
    expect(firstWeekdayIn('U'), DateTime.monday);
    expect(firstWeekdayIn('US UM'), DateTime.monday);
    expect(firstWeekdayIn(''), 0);
  });

  test('short numbers stay short, and never fall as the number rises', () {
    double value(String s) => switch (s[s.length - 1]) {
      'k' => double.parse(s.substring(0, s.length - 1)) * 1e3,
      'M' =>
        double.parse(s.substring(0, s.length - 1).replaceAll(',', '')) * 1e6,
      _ => double.parse(s),
    };
    var before = 0.0;
    for (var v = .01; v < 9e6; v *= 1.003) {
      final s = shortNumber(v);
      expect(s.length, lessThanOrEqualTo(4), reason: '$v is $s');
      expect(
        value(s),
        closeTo(v, v < .1 ? .005 : v * .053),
        reason: '$v is $s',
      );
      expect(value(s), greaterThanOrEqualTo(before), reason: '$v is $s');
      before = value(s);
    }
  });

  test('hours and minutes never have a sixtieth minute', () {
    for (var m = 0.0; m < 24 * 60; m += .7) {
      final [h, rest] = shortMinutes(m).split(':');
      expect(rest, hasLength(2));
      expect(int.parse(rest), lessThan(60));
      expect(int.parse(h) * 60 + int.parse(rest), m.round());
    }
  });
}
