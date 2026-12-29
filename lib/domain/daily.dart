import '../data/database.dart';
import '../data/health_store.dart' show DayNumbers;
import 'day.dart';
import 'health.dart';
import 'summary.dart';

/// Everything known about one day: what you logged, your words and notes, and
/// what your Fitbit measured.
///
/// Trends, links and explanations read only this, never single readings.
///
/// Two clocks meet here. What you logged runs from 04:00 to 04:00. The health
/// numbers run from midnight to midnight, and the sleep in them is the night
/// you woke up from on [day].
class DailySummary {
  DailySummary._(this.day, this.trackers, this.health, this.leftOut);

  final LocalDay day;

  /// Results by tracker ID. A tracker without an entry that day is not in here.
  final Map<String, DaySummary> trackers;

  /// Empty when nothing was measured. A missing metric is not in here.
  final DayNumbers health;

  /// What was measured, but can't be compared with the other days. See
  /// [_oddHeartRates].
  final DayNumbers leftOut;

  /// Whether your Fitbit saw the night you woke up from.
  bool get hasNight => health.containsKey(DayMetric.asleepMinutes);

  /// Whether you logged anything at all. If not, nobody can say what you did
  /// or didn't do that day.
  bool get loggedAnything => trackers.isNotEmpty;

  late final Set<String> tags = {
    for (final s in trackers.values)
      for (final e in s.entries) ...e.tags,
  };

  /// Your words and notes, such as "travel" or "unwell". They explain an odd
  /// number later.
  late final List<String> words = [
    for (final s in trackers.values)
      for (final e in s.entries) ...[?e.words, ?e.note],
  ];
}

/// Whether the Fitbit measured anything on a day with these numbers. Weight
/// and body fat come from a scale or are typed in.
bool wasWorn(DayNumbers health) =>
    health.keys.any((m) => m != DayMetric.weight && m != DayMetric.bodyFat);

/// How far into its 04:00-to-04:00 day an entry is, in minutes. 00:30 is late
/// in the day, not early.
int minuteOfDay(Entry e) =>
    minuteAfterDayStart(e.at.add(Duration(minutes: e.offsetMinutes)));

int minuteAfterDayStart(DateTime wall) =>
    (wall.hour - dayStartHour) % 24 * 60 + wall.minute;

/// One summary for every day from [from] to [to], both included, oldest first.
/// Days with nothing in them are there too, so that gaps stay visible.
List<DailySummary> summarizeDays({
  required LocalDay from,
  required LocalDay to,
  required List<Tracker> trackers,
  required List<Entry> entries,
  required Map<LocalDay, DayNumbers> health,
}) {
  final byDay = <LocalDay, Map<String, List<Entry>>>{};
  for (final e in entries) {
    ((byDay[e.day] ??= {})[e.trackerId] ??= []).add(e);
  }
  final odd = _oddHeartRates(health);
  return [
    for (var day = from; day.compareTo(to) <= 0; day = day.addDays(1))
      DailySummary._(
        day,
        {
          for (final t in trackers)
            if (byDay[day]?[t.id] case final own?) t.id: DaySummary(t, own),
        },
        {
          for (final MapEntry(key: m, :value) in (health[day] ?? {}).entries)
            if (m != DayMetric.averageHeartRate || !odd.contains(day)) m: value,
        },
        {
          if (odd.contains(day))
            DayMetric.averageHeartRate:
                health[day]![DayMetric.averageHeartRate]!,
        },
      ),
  ];
}

/// The days whose average heart rate has the night in it while the days around
/// it don't, or the other way round. Without the calm hours of the night the
/// average is some beats higher, which would look like a bad day. Someone who
/// only ever wears the watch by day can still compare those days.
Set<LocalDay> _oddHeartRates(Map<LocalDay, DayNumbers> health) {
  const around = 7, enough = 3;
  bool? hasNight(LocalDay day) => switch (health[day]) {
    final n? when n.containsKey(DayMetric.averageHeartRate) => n.containsKey(
      DayMetric.asleepMinutes,
    ),
    _ => null,
  };
  return {
    for (final day in health.keys)
      if (hasNight(day) case final night?)
        if ([
              for (var i = -around; i <= around; i++)
                if (i != 0) ?hasNight(day.addDays(i)),
            ]
            case final others)
          if (others.where((n) => n != night).length case final odd
              when odd >= enough && odd > others.length - odd)
            day,
  };
}
