import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/day_arc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final day = LocalDay(2026, 12, 27);
  DateTime at(int d, int h, [int m = 0]) => DateTime.utc(2026, 12, d, h, m);

  group('the arc runs', () {
    test('from the hour you fell asleep to midnight', () {
      final arc = DayArc(
        day,
        asleepFrom: at(26, 23, 31),
        things: [at(27, 9), at(27, 21)],
      );
      expect((arc.start, arc.end), (at(26, 23), at(28, 0)));
      expect(arc.at(at(27, 11, 30)), .5);
    });

    test('from 04:00 without a night', () {
      final arc = DayArc(day);
      expect((arc.start, arc.end), (at(27, 4), at(28, 0)));
    });

    test('to 04:00 when something happened after midnight', () {
      final arc = DayArc(day, things: [at(28, 1, 15)]);
      expect(arc.end, at(28, 4));
    });

    test('from before the night when something was logged before it', () {
      // Asleep only at 05:20, after a last glass of water at 04:10.
      final arc = DayArc(
        day,
        asleepFrom: at(27, 5, 20),
        things: [at(27, 4, 10)],
      );
      expect(arc.start, at(27, 4));
    });

    test('from the first half of a broken night', () {
      final arc = DayArc(
        day,
        asleepFrom: at(27, 1, 30),
        things: [at(26, 22, 10)],
      );
      expect(arc.start, at(26, 22));
    });
  });

  group('marks on the arc', () {
    List<(double, int)> groups(List<double> places, {double limit = 400}) => [
      for (final g in arcGroups([
        for (final p in places) (p, p.round()),
      ], limit: limit))
        (g.centre, g.things.length),
    ];

    test('share one where they would touch', () {
      expect(groups([100, 110, 131, 132, 200]), [
        (115.5, 3),
        (147.5, 1),
        (200, 1),
      ]);
    });

    test('move apart, and stay before the limit', () {
      final close = groups([100, 131, 133, 160], limit: 150);
      expect(close.map((g) => g.$2), [2, 2]);
      expect(close.last.$1, lessThanOrEqualTo(150));
      expect(close.last.$1 - close.first.$1, greaterThanOrEqualTo(32));
    });

    test('never start before the arc does', () {
      expect(groups([0, 33, 66], limit: 50).map((g) => g.$1), [0, 32, 64]);
      expect(groups([]), isEmpty);
    });
  });
}
