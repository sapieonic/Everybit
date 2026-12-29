/// The rules for "which day does this belong to?".
///
/// A day in Everybit runs from 04:00 to 04:00, so a snack at 00:30 counts
/// towards the evening before. Everything that needs a day goes through here.
library;

import 'package:intl/intl.dart';

const int dayStartHour = 4;

/// "21:00" or "9:00 PM". Screens and reminders both use this, so that they
/// always say the same.
String writeTime(DateTime wall, {required bool hours24}) =>
    DateFormat(hours24 ? 'HH:mm' : 'h:mm a').format(wall);

/// A calendar date with no time and no time zone.
class LocalDay implements Comparable<LocalDay> {
  LocalDay(int year, int month, int day) : _d = DateTime.utc(year, month, day);
  LocalDay._(this._d);

  /// Reads the `yyyy-MM-dd` form used in the database and backups.
  factory LocalDay.parse(String s) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
    if (m == null) throw FormatException('Not a day', s);
    final day = LocalDay(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    if (day.toString() != s) throw FormatException('Not a real day', s);
    return day;
  }

  /// The day that a clock-on-the-wall time counts towards.
  factory LocalDay.ofWall(DateTime wall) => LocalDay._(
    DateTime.utc(
      wall.year,
      wall.month,
      wall.hour < dayStartHour ? wall.day - 1 : wall.day,
    ),
  );

  final DateTime _d;

  LocalDay addDays(int n) =>
      LocalDay._(DateTime.utc(_d.year, _d.month, _d.day + n));
  int daysSince(LocalDay other) => _d.difference(other._d).inDays;

  /// Midnight UTC of this date, only for formatting.
  DateTime get date => _d;

  /// The wall time at which [hour]:[minute] happens within this day.
  DateTime wallAt(int hour, int minute) => DateTime.utc(
    _d.year,
    _d.month,
    hour < dayStartHour ? _d.day + 1 : _d.day,
    hour,
    minute,
  );

  @override
  int compareTo(LocalDay other) => _d.compareTo(other._d);
  @override
  bool operator ==(Object other) => other is LocalDay && other._d == _d;
  @override
  int get hashCode => _d.hashCode;
  @override
  String toString() => _d.toIso8601String().substring(0, 10);
}

/// An exact instant, plus the time zone offset the phone had at the time.
///
/// Keeping the offset means an entry still says 08:00 after you fly somewhere
/// else, and still counts towards the same day.
class Moment {
  Moment(DateTime at, this.offset) : utc = at.toUtc();

  factory Moment.fromLocal(DateTime local) =>
      Moment(local, local.timeZoneOffset);

  /// A wall-clock time in the time zone the phone is in now.
  factory Moment.fromPhoneWall(DateTime w) =>
      Moment.fromLocal(DateTime(w.year, w.month, w.day, w.hour, w.minute));

  /// A wall-clock time at a known offset, used when editing an old entry.
  factory Moment.fromWall(DateTime w, Duration offset) => Moment(
    DateTime.utc(w.year, w.month, w.day, w.hour, w.minute).subtract(offset),
    offset,
  );

  final DateTime utc;
  final Duration offset;

  /// What the clock on the wall said. Marked UTC only so that Dart does not
  /// shift it again.
  DateTime get wall => utc.add(offset);
  LocalDay get day => LocalDay.ofWall(wall);

  @override
  bool operator ==(Object other) =>
      other is Moment && other.utc == utc && other.offset == offset;
  @override
  int get hashCode => Object.hash(utc, offset);
}

/// Some days in a row, both ends included.
typedef DaySpan = ({LocalDay from, LocalDay to});
