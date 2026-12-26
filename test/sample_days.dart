import 'dart:math';

import 'package:drift/drift.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/tracker_type.dart';

/// Made-up days for tests. Everything repeats for the same [seed].
class SampleDays {
  SampleDays({
    required this.last,
    this.count = 60,
    int seed = 1,
    this.lateCoffeeCosts = 0,
    this.pulseTrend = 0,
  }) : _random = Random(seed) {
    var late = false; // On the day before the night at hand.
    for (var i = 0; i < count; i++) {
      final day = last.addDays(1 - count + i);
      health[day] = {
        DayMetric.asleepMinutes:
            430 + _bell() * 40 - (late ? lateCoffeeCosts : 0),
        DayMetric.restingHeartRate: 60 + _bell() * 1.2 + pulseTrend * i / count,
        DayMetric.steps: (7000 + _bell() * 2000).roundToDouble(),
      };
      add(water, day, 9, number: 250);
      late = _random.nextBool();
      add(coffee, day, 8, number: 1);
      if (late) add(coffee, day, 16, number: 1);
      add(mood, day, 20, number: 1.0 + _random.nextInt(5));
    }
  }

  final LocalDay last;
  final int count;

  /// Minutes of sleep lost the night after a coffee at 16:00.
  final double lateCoffeeCosts;

  /// How much the resting heart rate moves from the first to the last day.
  final double pulseTrend;
  final Random _random;

  LocalDay get first => last.addDays(1 - count);

  late final water = tracker('water', TrackerType.amount, unit: 'ml');
  late final coffee = tracker('coffee', TrackerType.amount, unit: 'cup');
  late final mood = tracker('mood', TrackerType.rating);
  late final ateOut = tracker('ate_out', TrackerType.yesNo);
  late final meals = tracker('meals', TrackerType.words);
  late final trackers = [water, coffee, mood, ateOut, meals];
  final entries = <Entry>[];
  final health = <LocalDay, DayNumbers>{};

  List<DailySummary> get days => summarizeDays(
    from: first,
    to: last,
    trackers: trackers,
    entries: entries,
    health: health,
  );

  Tracker tracker(String id, TrackerType type, {String? unit}) => Tracker(
    id: id,
    name: '${id[0].toUpperCase()}${id.substring(1).replaceAll('_', ' ')}',
    type: type,
    unit: unit,
    showOnToday: true,
    hidden: false,
    sortOrder: 0,
    createdAt: DateTime.utc(2020),
  );

  void add(
    Tracker t,
    LocalDay day,
    int hour, {
    int minute = 0,
    double? number,
    String? words,
    List<String> tags = const [],
  }) {
    final at = Moment.fromPhoneWall(day.wallAt(hour, minute));
    entries.add(
      Entry(
        id: 'e${entries.length}',
        trackerId: t.id,
        at: at.utc,
        offsetMinutes: at.offset.inMinutes,
        day: day,
        number: number,
        words: words,
        tags: tags,
        createdAt: at.utc,
        updatedAt: at.utc,
      ),
    );
  }

  /// Puts everything into a database that has other trackers already.
  Future<void> saveTo(EverybitDatabase db) => db.batch((b) {
    b.insertAll(db.trackers, trackers, mode: InsertMode.insertOrReplace);
    b.insertAll(db.entries, entries);
    b.insertAll(db.healthDays, [
      for (final MapEntry(key: day, value: numbers) in health.entries)
        for (final MapEntry(key: metric, :value) in numbers.entries)
          HealthDay(day: day, metric: metric, value: value),
    ]);
  });

  /// Roughly a bell curve around 0, with a spread of 1.
  double _bell() {
    var sum = 0.0;
    for (var i = 0; i < 12; i++) {
      sum += _random.nextDouble();
    }
    return sum - 6;
  }
}

/// A Health Connect record as the sync saves it, in the zone of this machine.
/// The times are wall-clock times.
HealthRecord healthRecord(
  HealthKind kind,
  DateTime from,
  DateTime to, {
  LocalDay? day,
  double? number,
  String? detail,
  String? id,
}) {
  final (start, end) = (Moment.fromPhoneWall(from), Moment.fromPhoneWall(to));
  final wake = kind == HealthKind.sleep ? to : from;
  return HealthRecord(
    id: id ?? '${kind.code}-$from',
    kind: kind,
    startAt: start.utc,
    endAt: end.utc,
    offsetMinutes: start.offset.inMinutes,
    day: day ?? LocalDay(wake.year, wake.month, wake.day),
    number: number,
    detail: detail,
  );
}

/// Stages one after the other, such as `L20 D30 R18 A6` in minutes.
String stages(String text) {
  const letters = {
    'A': SleepStage.awake,
    'R': SleepStage.rem,
    'L': SleepStage.light,
    'D': SleepStage.deep,
    'S': SleepStage.asleep,
  };
  var at = 0;
  return SleepDetail([
    for (final s in text.split(' '))
      (
        stage: letters[s[0]]!,
        from: at,
        to: at += int.parse(s.substring(1)) * 60,
      ),
  ]).encode();
}

/// The night in the plan's mockup: 462 minutes, 434 of them asleep.
const mockupNight =
    'L20 D30 L38 R18 A6 L42 D24 L30 R32 A8 L45 D18 L25 R40 A14 L38 R34';
