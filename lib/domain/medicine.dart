import 'day.dart';
import 'tracker_type.dart' show InputField, InvalidValue;

/// What happened to a dose. The [code] is stored in the database and in
/// backups, so never change an existing one.
enum DoseStatus {
  taken('taken', 'Taken'),
  skipped('skipped', 'Skipped');

  const DoseStatus(this.code, this.label);
  final String code;
  final String label;

  static DoseStatus fromCode(String code) => values.firstWhere(
    (s) => s.code == code,
    orElse: () => throw FormatException('Unknown dose status', code),
  );
}

/// A time on the clock, without a date.
class ClockTime implements Comparable<ClockTime> {
  const ClockTime(this.hour, this.minute);

  /// Reads the `HH:mm` form used in the database and in backups.
  factory ClockTime.parse(String s) {
    final m = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch(s);
    if (m == null) throw FormatException('Not a time', s);
    return ClockTime(int.parse(m[1]!), int.parse(m[2]!));
  }

  final int hour;
  final int minute;

  @override
  int compareTo(ClockTime other) =>
      (hour * 60 + minute).compareTo(other.hour * 60 + other.minute);
  @override
  bool operator ==(Object other) =>
      other is ClockTime && other.hour == hour && other.minute == minute;
  @override
  int get hashCode => Object.hash(hour, minute);
  @override
  String toString() =>
      '${'$hour'.padLeft(2, '0')}:${'$minute'.padLeft(2, '0')}';
}

/// The one place that decides whether a schedule makes sense. Used when saving
/// and again when reading a backup. Weekdays run from 1, Monday, to 7. No times
/// at all means "when needed".
void checkSchedule(
  List<ClockTime> times,
  Set<int> weekdays, {
  int? everyDays,
  LocalDay? countFrom,
}) {
  if (times.toSet().length != times.length) {
    throw InvalidValue(
      'Each time can be there only once.',
      field: InputField.times,
    );
  }
  Never bad(String m) => throw InvalidValue(m, field: InputField.days);
  if (weekdays.isEmpty) bad('Choose at least one day.');
  if (weekdays.any((d) => d < 1 || d > 7)) {
    bad('Choose days from Monday to Sunday.');
  }
  if ((everyDays == null) != (countFrom == null) ||
      everyDays != null &&
          (everyDays < 2 || everyDays > 366 || weekdays.length != 7)) {
    bad('Choose how many days there are between two doses.');
  }
}
