import '../data/database.dart';
import 'day.dart';
import 'health.dart';
import 'zone.dart';

/// One stretch of a stage, as wall-clock times.
typedef StageStretch = ({SleepStage stage, DateTime from, DateTime to});

/// Sleep that belongs together: one record, or several with short breaks.
class SleepBlock {
  SleepBlock._(this._records) {
    for (final r in _records) {
      final start = _wallStart(r);
      final detail = r.detail;
      if (detail == null) continue;
      for (final s in SleepDetail.decode(detail).stages) {
        if (s.to <= s.from) continue;
        stages.add((
          stage: s.stage,
          from: start.add(Duration(seconds: s.from)),
          to: start.add(Duration(seconds: s.to)),
        ));
      }
    }
  }

  final List<HealthRecord> _records;

  /// Oldest first. Empty when the Fitbit shared none.
  final List<StageStretch> stages = [];

  DateTime get start => _wallStart(_records.first);
  DateTime get end =>
      start.add(_records.last.endAt.difference(_records.first.startAt));

  /// When you woke up, as the clock said. When the clocks change during the
  /// night, that isn't [end], which keeps the length of the night right.
  DateTime wokeAt([Zone zone = const PhoneZone()]) {
    final r = _records.last;
    return zone.clockAt(r.endAt, start: r.startAt, saved: r.offsetMinutes);
  }

  /// How many records it is made of. The time between them is not sleep.
  int get pieces => _records.length;

  /// Minutes between the start and end of each record.
  late final double inBed = _records.fold(0, (sum, r) => sum + _length(r));

  /// Minutes awake, as far as the stages say.
  double get _awake => minutesOf(SleepStage.awake);

  /// Whether light, deep and REM are known.
  bool get hasStages => stages.any(
    (s) => s.stage != SleepStage.asleep && s.stage != SleepStage.awake,
  );

  /// With stages, their sum without the time awake. Without any, the whole
  /// time, as nothing says how much of it you were awake.
  late final double asleep = stages.any((s) => s.stage.isAsleep)
      ? SleepStage.values
            .where((s) => s.isAsleep)
            .fold(0, (sum, s) => sum + minutesOf(s))
      : inBed - _awake;

  double minutesOf(SleepStage stage) => stages
      .where((s) => s.stage == stage)
      .fold(0, (sum, s) => sum + s.to.difference(s.from).inSeconds / 60);

  static DateTime _wallStart(HealthRecord r) =>
      r.startAt.add(Duration(minutes: r.offsetMinutes));
  static double _length(HealthRecord r) =>
      r.endAt.difference(r.startAt).inSeconds / 60;
}

/// The night you woke up from on a day, and the naps of that day.
class DaySleep {
  DaySleep._(this.night, this.naps);

  final SleepBlock? night;
  final List<SleepBlock> naps;

  /// Breaks shorter than this, such as an hour awake at 03:00, are part of the
  /// same night.
  static const longestBreak = Duration(hours: 2);

  /// Sleep that starts between these hours and is shorter than
  /// [longestNap] is a nap. Longer sleep by day is a night, for anyone who
  /// works nights.
  static const napFrom = 9, napUntil = 20, longestNap = 3 * 60;

  /// The day each of [records] counts towards, by its ID. That is the day it
  /// ends on, [endDay]. But when you fall asleep at 22:00 and are up from 23:40
  /// to 00:30, the first part belongs to the same night as the rest, and so to
  /// the next day. Sleep from before [napUntil] stays an evening nap.
  static Map<String, LocalDay> daysOf(
    List<HealthRecord> records,
    LocalDay Function(HealthRecord) endDay,
  ) {
    final sorted =
        [
          for (final r in records)
            if (r.endAt.isAfter(r.startAt)) r,
        ]..sort((a, b) {
          final byStart = a.startAt.compareTo(b.startAt);
          return byStart != 0 ? byStart : a.endAt.compareTo(b.endAt);
        });
    final days = {for (final r in records) r.id: endDay(r)};
    // From the last to the first, as a night can have more than two parts.
    for (var i = sorted.length - 1; i >= 0; i--) {
      final r = sorted[i];
      final start = SleepBlock._wallStart(r);
      final evening = LocalDay(start.year, start.month, start.day);
      if (start.hour < napUntil || days[r.id] != evening) continue;
      final latest = r.endAt.add(longestBreak);
      for (final next in sorted.skip(i + 1)) {
        if (next.startAt.isAfter(latest)) break;
        if (days[next.id]!.compareTo(days[r.id]!) > 0) {
          days[r.id] = days[next.id]!;
        }
      }
    }
    return days;
  }

  factory DaySleep.of(List<HealthRecord> records) {
    final sorted = [...records]..sort((a, b) => a.startAt.compareTo(b.startAt));
    // The same sleep can be there twice, for example as an edited copy. The
    // longer one wins, so that no hour counts twice. But one that knows the
    // stages wins from one that doesn't, unless it is only a small part of it.
    bool better(HealthRecord a, HealthRecord b) {
      final (x, y) = (SleepBlock._([a]), SleepBlock._([b]));
      if (x.hasStages == y.hasStages) return x.inBed > y.inBed;
      return x.hasStages ? x.inBed * 2 >= y.inBed : x.inBed > y.inBed * 2;
    }

    final kept = <HealthRecord>[];
    for (final r in sorted) {
      if (!r.endAt.isAfter(r.startAt)) continue;
      if (kept.isEmpty || !r.startAt.isBefore(kept.last.endAt)) {
        kept.add(r);
      } else if (better(r, kept.last)) {
        kept.last = r;
      }
    }
    final groups = <List<HealthRecord>>[];
    for (final r in kept) {
      if (groups.isNotEmpty &&
          r.startAt.difference(groups.last.last.endAt) <= longestBreak) {
        groups.last.add(r);
      } else {
        groups.add([r]);
      }
    }
    final blocks = [for (final g in groups) SleepBlock._(g)];
    bool isNap(SleepBlock b) =>
        b.start.hour >= napFrom &&
        b.start.hour < napUntil &&
        b.inBed < longestNap;
    SleepBlock? night;
    for (final b in blocks) {
      if (!isNap(b) && (night == null || b.asleep > night.asleep)) night = b;
    }
    return DaySleep._(night, [
      for (final b in blocks)
        if (b != night) b,
    ]);
  }
}
