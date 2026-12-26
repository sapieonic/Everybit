import '../data/database.dart';
import 'day.dart';
import 'health.dart';
import 'zone.dart';

typedef _Span = ({DateTime from, DateTime to});

/// Turns Health Connect records into one simple number per day.
///
/// Days run from midnight to midnight, to match Google Health. How each number
/// is made:
///
/// * Steps, distance, floors, calories: the sum. A record that crosses midnight
///   is shared between the two days by time.
/// * Exercise: the minutes covered by workouts, so that two overlapping
///   workouts don't count twice.
/// * Sleep: everything you woke up from that day, naps included. Where two
///   records overlap, the more detailed one counts and the other only fills in
///   the rest.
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

  /// The day stored with a record. A night, and what is measured during it,
  /// counts towards the day it ends.
  static bool countsWhereItEnds(HealthKind kind) =>
      kind == HealthKind.sleep || _atNight.contains(kind);

  /// Every day whose numbers may change when [r] is added, edited or deleted.
  Set<LocalDay> daysTouchedBy(HealthRecord r) {
    final first = _dayAt(r, r.startAt);
    // A reading in the evening may belong to a night that ends tomorrow.
    final last = _dayAt(r, r.endAt).addDays(_atNight.contains(r.kind) ? 1 : 0);
    return {for (var d = first; d.compareTo(last) <= 0; d = d.addDays(1)) d};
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
      HealthKind.floors ||
      HealthKind.calories => one(_sum(day, records)),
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

  double? _sum(LocalDay day, List<HealthRecord> records) {
    double? sum;
    for (final r in records) {
      if (r.number == null) continue;
      final length = r.endAt.difference(r.startAt).inMilliseconds;
      final double share;
      if (length <= 0) {
        if (_dayAt(r, r.startAt) != day) continue;
        share = 1;
      } else {
        final part = _part(r, day);
        if (part == null) continue;
        share = part.to.difference(part.from).inMilliseconds / length;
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
    return around == null ? _dayAt(r, r.endAt) : _dayAt(around, around.endAt);
  }

  Map<DayMetric, double> _sleep(LocalDay day, List<HealthRecord> records) {
    final nights = <({HealthRecord record, List<_Stage> stages})>[
      for (final r in records)
        if (r.endAt.isAfter(r.startAt) && _dayAt(r, r.endAt) == day)
          (record: r, stages: _stages(r)),
    ];
    if (nights.isEmpty) return const {};
    // The best record first: with stages, and then the longest.
    nights.sort((a, b) {
      if (a.stages.isEmpty != b.stages.isEmpty) {
        return a.stages.isEmpty ? 1 : -1;
      }
      final byLength = b.record.endAt
          .difference(b.record.startAt)
          .compareTo(a.record.endAt.difference(a.record.startAt));
      return byLength != 0
          ? byLength
          : a.record.startAt.compareTo(b.record.startAt);
    });

    final bed = <_Span>[];
    final slept = {for (final s in SleepStage.values) s: 0.0};
    for (final (:record, :stages) in nights) {
      for (final free in _without((
        from: record.startAt,
        to: record.endAt,
      ), _merged(bed))) {
        for (final s in stages) {
          final from = s.from.isAfter(free.from) ? s.from : free.from;
          final to = s.to.isBefore(free.to) ? s.to : free.to;
          if (from.isBefore(to)) {
            slept[s.stage] = slept[s.stage]! + _minutes([(from: from, to: to)]);
          }
        }
        // Without stages, all we know is that you slept.
        if (stages.isEmpty) {
          slept[SleepStage.asleep] =
              slept[SleepStage.asleep]! + _minutes([free]);
        }
      }
      bed.add((from: record.startAt, to: record.endAt));
    }

    final seen = {
      for (final n in nights)
        for (final s in n.stages) s.stage,
    };
    // "No deep sleep" or "never awake" is only known when the stages were measured at all.
    final measured =
        seen.contains(SleepStage.light) ||
        seen.contains(SleepStage.deep) ||
        seen.contains(SleepStage.rem);
    return {
      DayMetric.inBedMinutes: _minutes(_merged(bed)),
      DayMetric.asleepMinutes: [
        for (final s in SleepStage.values)
          if (s.isAsleep) slept[s]!,
      ].reduce((a, b) => a + b),
      if (measured || seen.contains(SleepStage.awake))
        DayMetric.awakeMinutes: slept[SleepStage.awake]!,
      if (measured) ...{
        DayMetric.deepMinutes: slept[SleepStage.deep]!,
        DayMetric.remMinutes: slept[SleepStage.rem]!,
        DayMetric.lightMinutes: slept[SleepStage.light]!,
      },
    };
  }

  /// The stages of [r] as times. When only the time awake was noted, the rest
  /// of the night was sleep.
  static List<_Stage> _stages(HealthRecord r) {
    if (r.detail == null) return const [];
    final stages = [
      for (final s in SleepDetail.decode(r.detail!).stages)
        (
          stage: s.stage,
          from: r.startAt.add(Duration(seconds: s.from)),
          to: r.startAt.add(Duration(seconds: s.to)),
        ),
    ];
    if (stages.isEmpty || stages.any((s) => s.stage.isAsleep)) return stages;
    final awake = _merged([for (final s in stages) (from: s.from, to: s.to)]);
    return [
      ...stages,
      for (final rest in _without((from: r.startAt, to: r.endAt), awake))
        (stage: SleepStage.asleep, from: rest.from, to: rest.to),
    ];
  }

  // Sums over time -----------------------------------------------------------

  static double? _average(List<double> v) =>
      v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;

  static double _minutes(List<_Span> spans) =>
      spans.fold(0, (sum, s) => sum + s.to.difference(s.from).inMilliseconds) /
      60000;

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

  /// What is left of [span] without the [taken] parts, which are in order and
  /// don't overlap.
  static List<_Span> _without(_Span span, List<_Span> taken) {
    final out = <_Span>[];
    var from = span.from;
    for (final t in taken) {
      if (!t.to.isAfter(from) || !t.from.isBefore(span.to)) continue;
      if (t.from.isAfter(from)) out.add((from: from, to: t.from));
      from = t.to;
    }
    if (from.isBefore(span.to)) out.add((from: from, to: span.to));
    return out;
  }
}

typedef _Stage = ({SleepStage stage, DateTime from, DateTime to});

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
