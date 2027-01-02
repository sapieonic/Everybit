import '../data/database.dart';
import 'day.dart';
import 'health.dart';
import 'sleep.dart';
import 'zone.dart';

typedef _Span = ({DateTime from, DateTime to});

/// Turns Health Connect records into one simple number per day.
///
/// Days run from midnight to midnight, to match Google Health. How each number
/// is made:
///
/// * Steps, distance, floors, calories: the sum. A record that crosses midnight
///   is shared between the two days by time.
/// * Calories: each moment counts once, because a record of them holds all you
///   burned in its time. One of a workout is in that of the whole day already.
/// * Exercise: the minutes covered by workouts, so that two overlapping
///   workouts don't count twice.
/// * Sleep: the night you woke up from that day, by the rules of [DaySleep],
///   also when it has a part that ended before midnight.
///   Naps are not in it. The Sleep screen lists them separately.
/// * Average heart rate: the average of the day's minutes, so that a workout
///   measured every second doesn't outweigh the rest of the day.
/// * Variability, breathing and skin temperature: the average of the day's
///   readings. They are taken while you sleep, so a reading at 23:30 counts
///   towards the morning you wake up.
/// * Resting heart rate, VO2 max, weight, body fat: the latest of the day.
///   These are results rather than samples, and a newer one replaces the last.
class HealthSummary {
  const HealthSummary(this.zone);
  final Zone zone;

  static const _atNight = {
    HealthKind.variability,
    HealthKind.breathing,
    HealthKind.skinTemperature,
  };

  /// The numbers that come from [kind].
  static Set<DayMetric> metricsOf(HealthKind kind) => switch (kind) {
    HealthKind.steps => const {DayMetric.steps},
    HealthKind.distance => const {DayMetric.distance},
    HealthKind.floors => const {DayMetric.floors},
    HealthKind.calories => const {DayMetric.calories},
    HealthKind.exercise => const {DayMetric.exerciseMinutes},
    HealthKind.sleep => const {
      DayMetric.asleepMinutes,
      DayMetric.inBedMinutes,
      DayMetric.deepMinutes,
      DayMetric.remMinutes,
      DayMetric.lightMinutes,
      DayMetric.awakeMinutes,
    },
    HealthKind.heartRate => const {DayMetric.averageHeartRate},
    HealthKind.restingHeartRate => const {DayMetric.restingHeartRate},
    HealthKind.variability => const {DayMetric.variability},
    HealthKind.breathing => const {DayMetric.breathing},
    HealthKind.skinTemperature => const {DayMetric.skinTemperature},
    HealthKind.vo2max => const {DayMetric.vo2max},
    HealthKind.weight => const {DayMetric.weight},
    HealthKind.bodyFat => const {DayMetric.bodyFat},
  };

  /// The kinds whose numbers may change when a record of [kind] does. A night
  /// also decides which day the readings taken during it belong to.
  static Set<HealthKind> affectedBy(HealthKind kind) =>
      kind == HealthKind.sleep ? {kind, ..._atNight} : {kind};

  /// Whether [kind] can only be added up with the sleep records at hand.
  static bool needsSleep(HealthKind kind) => _atNight.contains(kind);

  /// Whether half a day of [kind] gives a number that is simply too low, or
  /// too one-sided, and not just a smaller choice of readings.
  static bool needsWholeDay(HealthKind kind) => const {
    HealthKind.steps,
    HealthKind.distance,
    HealthKind.floors,
    HealthKind.calories,
    HealthKind.exercise,
    HealthKind.heartRate,
  }.contains(kind);

  /// The day stored with a record. A night, and what is measured during it,
  /// counts towards the day it ends.
  static bool countsWhereItEnds(HealthKind kind) =>
      kind == HealthKind.sleep || _atNight.contains(kind);

  /// The day each of these [sleep] records counts towards, by its ID. A record
  /// at the edge may need one from outside the list, so leave some room.
  Map<String, LocalDay> daysOfSleep(List<HealthRecord> sleep) =>
      DaySleep.daysOf(sleep, (r) => _dayAt(r, r.endAt));

  /// Every day whose numbers may change when [r] is added, edited or deleted.
  Set<LocalDay> daysTouchedBy(HealthRecord r) {
    final first = _dayAt(r, r.startAt);
    // A reading in the evening may belong to a night that ends tomorrow.
    final last = _dayAt(r, r.endAt).addDays(_atNight.contains(r.kind) ? 1 : 0);
    return {
      // Sleep counts towards the day that was saved with it.
      r.day,
      for (var d = first; d.compareTo(last) <= 0; d = d.addDays(1)) d,
    };
  }

  /// The numbers for [day] that come from [kind], given its [records] around
  /// that day and, for readings taken at night, the [sleep] records. Numbers
  /// without any reading are left out, never 0.
  Map<DayMetric, double> numbers(
    LocalDay day,
    HealthKind kind,
    List<HealthRecord> records, {
    List<HealthRecord> sleep = const [],
  }) {
    Map<DayMetric, double> one(double? value) => {
      metricsOf(kind).single: ?value,
    };
    return switch (kind) {
      HealthKind.steps ||
      HealthKind.distance ||
      HealthKind.floors => one(_sum(day, records)),
      HealthKind.calories => one(_sum(day, records, eachMomentOnce: true)),
      HealthKind.exercise => one(_exercise(day, records)),
      HealthKind.sleep => _sleep(day, records),
      HealthKind.heartRate => one(_heartRate(day, records)),
      HealthKind.variability ||
      HealthKind.breathing ||
      HealthKind.skinTemperature => one(
        _average([
          for (final r in records)
            if (r.number != null && _nightDay(r, sleep) == day) r.number!,
        ]),
      ),
      HealthKind.restingHeartRate ||
      HealthKind.vo2max ||
      HealthKind.weight ||
      HealthKind.bodyFat => one(_latest(day, records)),
    };
  }

  // Days -------------------------------------------------------------------

  // A record keeps the offset the phone had when it was first saved, so that a
  // flight doesn't move old steps to other days. As long as the phone is still
  // in that zone, the zone's own midnights are used, because they know about
  // summer time.
  bool _atHome(HealthRecord r) =>
      zone.offsetAt(r.startAt).inMinutes == r.offsetMinutes;

  LocalDay _dayAt(HealthRecord r, DateTime at) => _atHome(r)
      ? zone.dayOf(at)
      : Zone.dayAtOffset(at, Duration(minutes: r.offsetMinutes));

  /// [day] from midnight to midnight, on the clock of [r].
  _Span _span(HealthRecord r, LocalDay day) {
    DateTime start(LocalDay d) => _atHome(r)
        ? zone.startOf(d)
        : d.date.subtract(Duration(minutes: r.offsetMinutes));
    return (from: start(day), to: start(day.addDays(1)));
  }

  /// The part of [r] that falls on [day], or null.
  _Span? _part(HealthRecord r, LocalDay day) {
    final d = _span(r, day);
    final from = r.startAt.isAfter(d.from) ? r.startAt : d.from;
    final to = r.endAt.isBefore(d.to) ? r.endAt : d.to;
    return from.isBefore(to) ? (from: from, to: to) : null;
  }

  // Numbers ----------------------------------------------------------------

  /// With [eachMomentOnce], the longest record at a moment is the one that
  /// counts.
  double? _sum(
    LocalDay day,
    List<HealthRecord> records, {
    bool eachMomentOnce = false,
  }) {
    double? sum;
    var counted = <_Span>[];
    final inOrder = eachMomentOnce
        ? ([...records]..sort(_longestFirst))
        : records;
    for (final r in inOrder) {
      if (r.number == null) continue;
      final length = r.endAt.difference(r.startAt).inMilliseconds;
      final double share;
      if (length <= 0) {
        if (_dayAt(r, r.startAt) != day) continue;
        share = 1;
      } else {
        final part = _part(r, day);
        if (part == null) continue;
        var time = part.to.difference(part.from).inMilliseconds;
        if (eachMomentOnce) {
          time -= _shared(part, counted);
          counted = _with(part, counted);
        }
        share = time / length;
      }
      sum = (sum ?? 0) + r.number! * share;
    }
    return sum;
  }

  double? _exercise(LocalDay day, List<HealthRecord> records) {
    final parts = [for (final r in records) ?_part(r, day)];
    return parts.isEmpty ? null : _minutes(_merged(parts));
  }

  double? _heartRate(LocalDay day, List<HealthRecord> records) {
    final byMinute = <int, List<double>>{};
    for (final r in records) {
      if (r.detail == null) continue;
      final d = _span(r, day);
      for (final s in HeartDetail.decode(r.detail!).samples) {
        final at = r.startAt.add(Duration(seconds: s.second));
        if (at.isBefore(d.from) || !at.isBefore(d.to)) continue;
        (byMinute[at.millisecondsSinceEpoch ~/ 60000] ??= []).add(s.bpm);
      }
    }
    return _average([for (final m in byMinute.values) _average(m)!]);
  }

  double? _latest(LocalDay day, List<HealthRecord> records) {
    HealthRecord? latest;
    for (final r in records) {
      if (r.number == null || _dayAt(r, r.startAt) != day) continue;
      if (latest == null || !r.startAt.isBefore(latest.startAt)) latest = r;
    }
    return latest?.number;
  }

  /// The day a reading taken at night counts towards: the day you woke up from
  /// the sleep around it, or its own date if there was none.
  LocalDay _nightDay(HealthRecord r, List<HealthRecord> sleep) {
    HealthRecord? around;
    for (final s in sleep) {
      if (r.endAt.isBefore(s.startAt) || r.startAt.isAfter(s.endAt)) continue;
      if (around == null || s.endAt.isAfter(around.endAt)) around = s;
    }
    return around?.day ?? _dayAt(r, r.endAt);
  }

  Map<DayMetric, double> _sleep(LocalDay day, List<HealthRecord> records) {
    // The records and the rules of the Sleep screen, so that every screen says
    // the same.
    final night = DaySleep.of([
      for (final r in records)
        if (r.day == day) r,
    ]).night;
    if (night == null) return const {};
    return {
      DayMetric.asleepMinutes: night.asleep,
      DayMetric.inBedMinutes: night.inBed,
      // "No deep sleep" or "never awake" is only known when it was measured.
      // Nor are the stages of a night known when a good part of it has none.
      if (night.stagesTellAll ||
          !night.hasStages &&
              night.stages.any((s) => s.stage == SleepStage.awake))
        DayMetric.awakeMinutes: night.minutesOf(SleepStage.awake),
      if (night.stagesTellAll) ...{
        DayMetric.deepMinutes: night.minutesOf(SleepStage.deep),
        DayMetric.remMinutes: night.minutesOf(SleepStage.rem),
        DayMetric.lightMinutes: night.minutesOf(SleepStage.light),
      },
    };
  }

  // Sums over time -----------------------------------------------------------

  static double? _average(List<double> v) =>
      v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;

  static double _minutes(List<_Span> spans) =>
      spans.fold(0, (sum, s) => sum + s.to.difference(s.from).inMilliseconds) /
      60000;

  /// Of two about the same time, the highest first. In the order of the clock,
  /// so that the time counted so far stays one piece.
  static int _longestFirst(HealthRecord a, HealthRecord b) {
    Duration length(HealthRecord r) => r.endAt.difference(r.startAt);
    return switch (length(b).compareTo(length(a))) {
      0 => switch (a.startAt.compareTo(b.startAt)) {
        0 => (b.number ?? 0).compareTo(a.number ?? 0),
        final order => order,
      },
      final order => order,
    };
  }

  /// How many milliseconds of [s] are in [spans], of which none overlap.
  static int _shared(_Span s, List<_Span> spans) {
    var sum = 0;
    for (final other in spans) {
      final from = s.from.isAfter(other.from) ? s.from : other.from;
      final to = s.to.isBefore(other.to) ? s.to : other.to;
      if (from.isBefore(to)) sum += to.difference(from).inMilliseconds;
    }
    return sum;
  }

  /// [spans] with [s], joined to those that it touches.
  static List<_Span> _with(_Span s, List<_Span> spans) {
    var (:from, :to) = s;
    final apart = <_Span>[];
    for (final other in spans) {
      if (other.to.isBefore(from) || other.from.isAfter(to)) {
        apart.add(other);
      } else {
        if (other.from.isBefore(from)) from = other.from;
        if (other.to.isAfter(to)) to = other.to;
      }
    }
    return apart..add((from: from, to: to));
  }

  /// [spans] in order, with overlapping ones joined.
  static List<_Span> _merged(List<_Span> spans) {
    final sorted = [...spans]..sort((a, b) => a.from.compareTo(b.from));
    final out = <_Span>[];
    for (final s in sorted) {
      if (out.isNotEmpty && !s.from.isAfter(out.last.to)) {
        final last = out.removeLast();
        out.add((from: last.from, to: s.to.isAfter(last.to) ? s.to : last.to));
      } else {
        out.add(s);
      }
    }
    return out;
  }
}

/// Averages heart rate samples to one per minute. A Fitbit can measure every
/// second, which is far more than any chart or daily number needs. Each minute
/// keeps the time of its first sample.
List<({DateTime at, double bpm})> onePerMinute(
  Iterable<({DateTime at, double bpm})> samples,
) {
  final minutes = <int, ({DateTime at, double sum, int count})>{};
  for (final s in samples) {
    final minute = s.at.millisecondsSinceEpoch ~/ 60000;
    final m = minutes[minute];
    minutes[minute] = m == null
        ? (at: s.at, sum: s.bpm, count: 1)
        : (
            at: s.at.isBefore(m.at) ? s.at : m.at,
            sum: m.sum + s.bpm,
            count: m.count + 1,
          );
  }
  final keys = minutes.keys.toList()..sort();
  return [
    for (final k in keys)
      (at: minutes[k]!.at, bpm: minutes[k]!.sum / minutes[k]!.count),
  ];
}
