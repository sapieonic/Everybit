import 'package:everybit/domain/day.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// Days as plain numbers, and the clock on a wall, for tests that work out by
// themselves what should happen when.

final _zero = DateTime.utc(2020); // A Wednesday.

/// How many days [day] is after 1 January 2020.
int indexOf(LocalDay day) => day.date.difference(_zero).inDays;
LocalDay dayAt(int index) {
  final d = DateTime.utc(2020, 1, 1 + index);
  return LocalDay(d.year, d.month, d.day);
}

/// 1 for Monday to 7.
int weekdayOf(int index) => (index + 2) % 7 + 1;

/// What the clock shows at [minute] after midnight, for the day that runs from
/// 04:00 to 04:00.
DateTime wallOf(int index, int minute) =>
    DateTime.utc(2020, 1, 1 + index + (minute < 240 ? 1 : 0), 0, minute);

/// The clock on a wall in [city]. Like Android, it takes the first of two
/// moments that show the same time, and moves one that is skipped forward by as
/// much as the clock is.
class WallClock {
  WallClock(this.city) {
    tzdata.initializeTimeZones();
    _place = tz.getLocation(city);
  }
  final String city;
  late final tz.Location _place;

  Duration _offset(DateTime moment) => Duration(
    milliseconds: _place
        .timeZone(moment.millisecondsSinceEpoch)
        .offset
        .inMilliseconds,
  );

  DateTime wallAt(DateTime moment) => moment.toUtc().add(_offset(moment));

  static const _day = Duration(days: 1);

  DateTime momentOf(DateTime wall) {
    final before = wall.subtract(_offset(wall.subtract(_day)));
    final after = wall.subtract(_offset(wall.add(_day)));
    final fits = [
      for (final m in [before, after])
        if (wallAt(m) == wall) m,
    ]..sort();
    return fits.firstOrNull ?? before;
  }

  /// Whether no clock ever shows [wall].
  bool isSkipped(DateTime wall) => wallAt(momentOf(wall)) != wall;

  /// Whether the clock shows this for the second time.
  bool isRepeating(DateTime moment) =>
      momentOf(wallAt(moment)).isBefore(moment);
}
