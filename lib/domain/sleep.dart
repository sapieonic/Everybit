import '../data/database.dart';
import 'day.dart';
import 'health.dart';
import 'zone.dart';

/// One stretch of a stage, as wall-clock times.
typedef StageStretch = ({SleepStage stage, DateTime from, DateTime to});

/// Sleep that belongs together: one record, or several with breaks between.
class SleepBlock {
  SleepBlock._(this._records);

  final List<HealthRecord> _records;

  /// Oldest first. Empty when the Fitbit shared none. The time between two
  /// records isn't in here, as nothing was measured then.
  late final List<StageStretch> stages = [
    for (final r in _records)
      if (r.detail case final detail?)
        for (final s in SleepDetail.decode(detail).stages)
          if (s.to > s.from)
            (
              stage: s.stage,
              from: _place(r.startAt).add(Duration(seconds: s.from)),
              to: _place(r.startAt).add(Duration(seconds: s.to)),
            ),
  ];

  DateTime get start => _wallStart(_records.first);
  DateTime get end => _place(_records.last.endAt);

  /// Where [at] is on a clock that is not changed during the night, so that
  /// every length stays right.
  DateTime _place(DateTime at) =>
      start.add(at.difference(_records.first.startAt));

  /// When you woke up, as the clock said. When the clocks change during the
  /// night, that isn't [end], which keeps the length of the night right.
  DateTime wokeAt([Zone zone = const PhoneZone()]) {
    final r = _records.last;
    return zone.clockAt(r.endAt, start: r.startAt, saved: r.offsetMinutes);
  }

  /// How many records it is made of. The time between them is not sleep.
  int get pieces => _records.length;

  /// Each record by itself, oldest first.
  late final List<SleepBlock> parts = [
    for (final r in _records) SleepBlock._([r]),
  ];

  /// Minutes awake between each part and the next one.
  late final List<double> breaks = [
    for (var i = 1; i < _records.length; i++)
      _records[i].startAt.difference(_records[i - 1].endAt).inSeconds / 60,
  ];

  /// Minutes between the start and end of each record.
  late final double inBed = _records.fold(0, (sum, r) => sum + _length(r));

  /// Whether light, deep and REM are known.
  bool get hasStages => stages.any(
    (s) => s.stage != SleepStage.asleep && s.stage != SleepStage.awake,
  );

  /// Whether light, deep and REM are known for nearly all of it. The Fitbit
  /// shares none for a part under about three hours, and what the rest of the
  /// night had is not what the whole night had.
  bool get stagesTellAll =>
      hasStages &&
      parts.where((p) => !p.hasStages).fold(0.0, (sum, p) => sum + p.inBed) <=
          inBed / 4;

  /// With stages, their sum without the time awake. Without any, the whole
  /// time, as nothing says how much of it you were awake. Each part counts by
  /// itself, as one can have stages and another none.
  late final double asleep = _records.length > 1
      ? parts.fold(0, (sum, p) => sum + p.asleep)
      : stages.any((s) => s.stage.isAsleep)
      ? SleepStage.values
            .where((s) => s.isAsleep)
            .fold(0, (sum, s) => sum + minutesOf(s))
      : inBed - minutesOf(SleepStage.awake);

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

  /// Sleep with a break up to this long, such as an hour awake at 03:00,
  /// always belongs together.
  static const shortBreak = Duration(hours: 2);

  /// Between two parts that are both sleep of the same night, the break can be
  /// this long. More is no longer lying awake: someone who sleeps in the
  /// evening, works all night and goes to bed in the morning sleeps twice.
  static const longestBreak = Duration(hours: 6);

  /// Sleep that starts between these hours and is shorter than
  /// [longestNap] is a nap. Longer sleep by day is a night, for anyone who
  /// works nights.
  static const napFrom = 9, napUntil = 20, longestNap = 3 * 60;

  /// From [napUntil] to this hour, and early in the morning, sleep shorter than
  /// [longestDoze] is a doze on the sofa, unless the rest of the night follows
  /// after a [shortBreak].
  static const nightFrom = 22, longestDoze = 90;

  /// Whether [b] is sleep by day, or a doze in the evening.
  static bool _isNap(SleepBlock b) => _isByDay(b.start)
      ? b.inBed < longestNap
      : b.start.hour >= napUntil &&
            b.start.hour < nightFrom &&
            b.inBed < longestDoze;

  static bool _isByDay(DateTime start) =>
      start.hour >= napFrom && start.hour < napUntil;

  /// Whether [b] can be a part of a night that goes on after a long break. An
  /// early start, as after a long flight, only counts when it was a long sleep.
  static bool _isOfTheNight(SleepBlock b) => switch (b.start.hour) {
    >= nightFrom || < 6 => true,
    >= napUntil || < napFrom => b.inBed >= longestDoze,
    >= 18 => b.inBed >= longestNap,
    _ => false,
  };

  /// From noon to noon, by the date it starts on.
  static LocalDay _nightOf(SleepBlock b) {
    final at = b.start.subtract(const Duration(hours: 12));
    return LocalDay(at.year, at.month, at.day);
  }

  static bool _isOneNight(SleepBlock a, SleepBlock b) =>
      b._records.first.startAt.difference(a._records.last.endAt) <=
          longestBreak &&
      _nightOf(a) == _nightOf(b) &&
      _isOfTheNight(a) &&
      _isOfTheNight(b);

  /// [records], which are in order and don't overlap, as the sleep that belongs
  /// together. A nap by day is not a part of the night after it when
  /// [splitNaps] is set.
  static List<SleepBlock> _together(
    List<HealthRecord> records, {
    bool splitNaps = false,
  }) {
    final close = <SleepBlock>[];
    for (final r in records) {
      final last = close.lastOrNull;
      if (last != null &&
          r.startAt.difference(last._records.last.endAt) <= shortBreak &&
          !(splitNaps &&
              _isByDay(last.start) &&
              last.inBed < longestNap &&
              !_isByDay(SleepBlock._wallStart(r)))) {
        close.last = SleepBlock._([...last._records, r]);
      } else {
        close.add(SleepBlock._([r]));
      }
    }
    final blocks = <SleepBlock>[];
    for (final b in close) {
      if (blocks.isNotEmpty && _isOneNight(blocks.last, b)) {
        blocks.last = SleepBlock._([...blocks.last._records, ...b._records]);
      } else {
        blocks.add(b);
      }
    }
    return blocks;
  }

  /// [records] that last some time, by when they start.
  static List<HealthRecord> _inOrder(List<HealthRecord> records) =>
      [
        for (final r in records)
          if (r.endAt.isAfter(r.startAt)) r,
      ]..sort((a, b) {
        final byStart = a.startAt.compareTo(b.startAt);
        return byStart != 0 ? byStart : a.endAt.compareTo(b.endAt);
      });

  /// Groups of [records] that overlap, each with when its last one ends.
  static List<({List<HealthRecord> records, DateTime end})> _overlapping(
    List<HealthRecord> records,
  ) {
    final groups = <({List<HealthRecord> records, DateTime end})>[];
    for (final r in _inOrder(records)) {
      final last = groups.lastOrNull;
      if (last != null && r.startAt.isBefore(last.end)) {
        groups.last = (
          records: [...last.records, r],
          end: r.endAt.isAfter(last.end) ? r.endAt : last.end,
        );
      } else {
        groups.add((records: [r], end: r.endAt));
      }
    }
    return groups;
  }

  /// The day each of [records] counts towards, by its ID. That is the day it
  /// ends on, [endDay]. But when you fall asleep at 22:00 and are up from 23:40
  /// to 00:30, the first part belongs to the same night as the rest, and so to
  /// the next day. A nap in the evening stays on its own day.
  static Map<String, LocalDay> daysOf(
    List<HealthRecord> records,
    LocalDay Function(HealthRecord) endDay,
  ) {
    final days = {for (final r in records) r.id: endDay(r)};
    // Copies of the same sleep count as one stretch, from the first start to
    // the last end.
    final copies = {
      for (final g in _overlapping(records)) g.records.first.id: g,
    };
    final blocks = _together([
      for (final g in copies.values) g.records.first.copyWith(endAt: g.end),
    ], splitNaps: true);
    for (final b in blocks) {
      final all = [for (final r in b._records) ...copies[r.id]!.records];
      for (final r in all) {
        final start = SleepBlock._wallStart(r);
        final evening = LocalDay(start.year, start.month, start.day);
        if (start.hour < 18 || days[r.id] != evening) continue;
        // The first morning after it. Someone ill can doze off every two hours
        // for a whole day, up to the morning after that.
        final mornings = [
          for (final x in all)
            if (days[x.id]!.compareTo(evening) > 0) days[x.id]!,
        ];
        if (mornings.isNotEmpty) days[r.id] = mornings.reduce(_earlier);
      }
    }
    return days;
  }

  static LocalDay _earlier(LocalDay a, LocalDay b) =>
      a.compareTo(b) <= 0 ? a : b;

  /// [copies] of the same sleep, for example from two devices or after an edit,
  /// without any hour twice. The longer one wins.
  static List<HealthRecord> _once(List<HealthRecord> copies) {
    Duration length(HealthRecord r) => r.endAt.difference(r.startAt);
    final kept = <HealthRecord>[];
    for (final r in copies) {
      if (kept.isEmpty || !r.startAt.isBefore(kept.last.endAt)) {
        kept.add(r);
      } else if (length(r) > length(kept.last)) {
        kept.last = r;
      }
    }
    return kept;
  }

  /// As [_once], but what knows the stages wins from what doesn't, unless it is
  /// only a small part of it.
  static List<HealthRecord> _best(List<HealthRecord> copies) {
    if (copies.length == 1) return copies;
    final staged = <HealthRecord>[], plain = <HealthRecord>[];
    for (final r in copies) {
      (SleepBlock._([r]).hasStages ? staged : plain).add(r);
    }
    if (staged.isEmpty || plain.isEmpty) return _once(copies);
    final (a, b) = (SleepBlock._(_once(staged)), SleepBlock._(_once(plain)));
    return (a.inBed * 2 >= b.inBed ? a : b)._records;
  }

  factory DaySleep.of(List<HealthRecord> records) {
    final blocks = _together([
      for (final g in _overlapping(records)) ..._best(g.records),
    ]);
    SleepBlock? night;
    for (final b in blocks) {
      if (!_isNap(b) && (night == null || b.asleep > night.asleep)) night = b;
    }
    return DaySleep._(night, [
      for (final b in blocks)
        if (b != night) b,
    ]);
  }
}
