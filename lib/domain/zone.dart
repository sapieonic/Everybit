import 'day.dart';

/// A time zone's clock, with its summer and winter time.
///
/// Fitbit's daily numbers run from midnight to midnight, and on two days a
/// year that isn't 24 hours. Tests use a real zone of their own.
abstract class Zone {
  const Zone();

  Duration offsetAt(DateTime at);

  /// The instant at which [day] starts.
  DateTime startOf(LocalDay day);

  /// The calendar date at [at]. Unlike your own entries, 00:30 already counts
  /// as the new day.
  LocalDay dayOf(DateTime at) => dayAtOffset(at, offsetAt(at));

  static LocalDay dayAtOffset(DateTime at, Duration offset) {
    final wall = at.toUtc().add(offset);
    return LocalDay(wall.year, wall.month, wall.day);
  }
}

/// The zone the phone is in now.
class PhoneZone extends Zone {
  const PhoneZone();

  @override
  Duration offsetAt(DateTime at) => at.toLocal().timeZoneOffset;

  @override
  DateTime startOf(LocalDay day) =>
      DateTime(day.date.year, day.date.month, day.date.day).toUtc();
}
