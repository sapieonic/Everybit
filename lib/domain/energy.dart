import 'dart:convert';
import 'dart:math';

import '../data/database.dart';
import 'day.dart';
import 'food_estimate.dart';
import 'health.dart';
import 'summary.dart';
import 'tracker_type.dart';

// Food is set against what you burned on the same date. The two days differ a
// little: food counts from 04:00 to 04:00, as everything you log does, and what
// you burned from midnight to midnight, as in Google Health. Only the small
// hours fall on another side, and those burn about the same every night, so the
// totals can be compared as they are.

/// Whether [unit] is the calorie of food labels, whichever way it was typed.
/// Strictly "cal" is a thousand times less, but nobody counts food in those.
bool isKcal(String? unit) => const {
  'kcal', 'kcals', 'kilocalorie', 'kilocalories', 'cal', 'cals', //
  'calorie', 'calories',
}.contains((unit ?? '').trim().toLowerCase());

/// Whether food can be logged on [t] as it is now.
bool canHoldFood(Tracker t) => !t.hidden && countsKcal(t);

/// Whether what was logged on [t] is in kcal.
bool countsKcal(Tracker t) => t.type == TrackerType.amount && isKcal(t.unit);

/// For the energy a body needs at rest, which differs between the two.
enum Sex {
  female('female', 'Female'),
  male('male', 'Male'),

  /// Counts as halfway between the two.
  unsaid('unsaid', 'Rather not say');

  const Sex(this.code, this.label);
  final String code;
  final String label;

  static Sex fromCode(Object? code) =>
      values.firstWhere((s) => s.code == code, orElse: () => unsaid);
}

/// What an estimate can't do without.
enum BodyFact { height, birthYear, weight }

/// What you told about your body, for days that the Fitbit didn't measure. One
/// line in the Preferences table, so it is in the backup.
class BodyFacts {
  const BodyFacts({
    this.heightCm,
    this.birthYear,
    this.weightKg,
    this.sex = Sex.unsaid,
  });

  static const key = 'body_facts';

  final double? heightCm;
  final int? birthYear;

  /// Only used for days without a weight from your scales.
  final double? weightKg;
  final Sex sex;

  // The limits that the form checks too.
  static const lowestHeight = 100.0, highestHeight = 230.0;
  static const lowestWeight = 25.0, highestWeight = 300.0;
  static const lowestAge = 13, highestAge = 110;

  /// Whether someone born in [birthYear] has an age on [day] that the sums are
  /// made for. Only the year is known, so the age can be a year too high.
  static bool isBirthYear(int birthYear, LocalDay day) =>
      _within(day.date.year - birthYear, lowestAge, highestAge) != null;

  /// Text that can't be read gives empty facts; a value outside the limits is
  /// left out. An age depends on the day, so [missing] looks at that.
  factory BodyFacts.decode(String? text) {
    Object? json;
    try {
      json = jsonDecode(text ?? '');
    } on FormatException {
      return const BodyFacts();
    }
    if (json is! Map) return const BodyFacts();
    final map = json;
    num? number(String key) => switch (map[key]) {
      final num n => n,
      _ => null,
    };
    final year = number('birth_year');
    return BodyFacts(
      heightCm: _within(number('height_cm'), lowestHeight, highestHeight),
      birthYear: year is int ? _within(year, 1900, 2100)?.toInt() : null,
      weightKg: _within(number('weight_kg'), lowestWeight, highestWeight),
      sex: Sex.fromCode(json['sex']),
    );
  }

  String encode() => jsonEncode({
    'height_cm': _height,
    'birth_year': birthYear,
    'weight_kg': _weight,
    'sex': sex.code,
  });

  double? get _height => _within(heightCm, lowestHeight, highestHeight);
  double? get _weight => _within(weightKg, lowestWeight, highestWeight);

  /// What is still needed to estimate what you burned on [day]. With
  /// [hasScales], your scales tell the weight.
  Set<BodyFact> missing(LocalDay day, {required bool hasScales}) => {
    if (_height == null) BodyFact.height,
    if (birthYear == null || !isBirthYear(birthYear!, day)) BodyFact.birthYear,
    if (!hasScales && _weight == null) BodyFact.weight,
  };

  @override
  bool operator ==(Object other) =>
      other is BodyFacts &&
      other.heightCm == heightCm &&
      other.birthYear == birthYear &&
      other.weightKg == weightKg &&
      other.sex == sex;
  @override
  int get hashCode => Object.hash(heightCm, birthYear, weightKg, sex);
}

/// [v], or null when it lies outside the limits or isn't a number at all.
double? _within(num? v, num lowest, num highest) =>
    v != null && v >= lowest && v <= highest ? v.toDouble() : null;

enum BurnSource { fitbit, estimate }

/// What a body used in a day, all of it, resting included.
class Burn {
  const Burn(this.kcal, this.source);
  final double kcal;
  final BurnSource source;
}

/// One day of food against what you burned.
class EnergyDay {
  const EnergyDay({
    required this.day,
    required this.isOver,
    this.eaten,
    this.burned,
  });

  final LocalDay day;

  /// False for the current day, whose numbers still grow.
  final bool isOver;

  /// Null when no food was logged, which is not the same as 0.
  final double? eaten;
  final Burn? burned;

  /// Eaten less burned. Null for a day that isn't over, or misses one of them.
  double? get difference => switch ((eaten, burned)) {
    (final e?, final b?) when isOver => e - b.kcal,
    _ => null,
  };
}

/// The middle of some days, over those that have a [EnergyDay.difference].
class EnergyAverage {
  const EnergyAverage({
    required this.days,
    required this.eaten,
    required this.burned,
  });
  final int days;
  final double eaten;
  final double burned;
  double get difference => eaten - burned;

  /// Null when no day counts.
  static EnergyAverage? of(List<EnergyDay> days) {
    final whole = [
      for (final d in days)
        if (d.difference != null) d,
    ];
    if (whole.isEmpty) return null;
    double average(double Function(EnergyDay) of) =>
        whole.fold(0.0, (sum, d) => sum + of(d)) / whole.length;
    return EnergyAverage(
      days: whole.length,
      eaten: average((d) => d.eaten!),
      burned: average((d) => d.burned!.kcal),
    );
  }
}

/// One [EnergyDay] for each day from [from] to [to], oldest first.
List<EnergyDay> energyDays({
  required LocalDay from,
  required LocalDay to,

  /// The app's current day, and the time as the phone's clock shows it.
  required LocalDay today,
  required DateTime now,

  /// The food tracker, or null when there is none yet.
  required String? foodTrackerId,
  required List<Entry> entries,
  required Map<LocalDay, Map<DayMetric, double>> health,

  /// Records of [HealthKind.exercise] on these days, with those of the evening
  /// before, as they may run past midnight.
  required List<HealthRecord> workouts,

  /// Weights from the scales, by day, in kg. May start long before [from].
  required Map<LocalDay, double> weights,
  required BodyFacts facts,
}) {
  final eaten = <LocalDay, double>{};
  for (final e in entries) {
    final kcal = _real(e.number);
    if (e.trackerId != foodTrackerId || kcal == null) continue;
    eaten[e.day] = (eaten[e.day] ?? 0) + kcal;
  }
  final weighed = [
    for (final MapEntry(key: day, value: kg) in weights.entries)
      if (_within(kg, BodyFacts.lowestWeight, BodyFacts.highestWeight)
          case final kg?)
        (day: day, kg: kg),
  ]..sort((a, b) => a.day.compareTo(b.day));
  final sessions = [
    for (final r in workouts)
      if (r.kind == HealthKind.exercise) _Session.of(r),
  ];

  final days = <EnergyDay>[];
  var known = 0; // How many of the weights are from this day or before.
  for (var day = from; day.compareTo(to) <= 0; day = day.addDays(1)) {
    while (known < weighed.length && weighed[known].day.compareTo(day) <= 0) {
      known++;
    }
    final isOver = day.compareTo(today) < 0;
    days.add(
      EnergyDay(
        day: day,
        isOver: isOver,
        eaten: eaten[day],
        burned: _burned(
          day,
          isOver: isOver,
          share: _shareGone(day, now),
          synced: isOver
              ? 1
              : _shareGone(
                  day,
                  now.subtract(const Duration(hours: _syncDelay)),
                ),
          metrics: health[day] ?? const {},
          sessions: sessions,
          facts: facts,
          // Before the first time on the scales, that first time is the
          // closest there is.
          scalesKg: known > 0 ? weighed[known - 1].kg : weighed.firstOrNull?.kg,
          isOldKg:
              known > 0 &&
              weighed[known - 1].day.compareTo(day.addDays(-_oldWeight)) < 0,
        ),
      ),
    );
  }
  return days;
}

/// [v] when it is an amount that can be counted: a number above 0.
double? _real(double? v) => v != null && v.isFinite && v > 0 ? v : null;

/// How much of the calendar day [day] has gone by at [now]. Between midnight
/// and 04:00 the app is still at the day before, and that one is complete.
double _shareGone(LocalDay day, DateTime now) {
  final date = LocalDay(now.year, now.month, now.day);
  return switch (day.compareTo(date)) {
    < 0 => 1,
    0 => (now.hour * 60 + now.minute) / (24 * 60),
    _ => 0,
  };
}

Burn? _burned(
  LocalDay day, {
  required bool isOver,
  required double share,
  required double synced,
  required Map<DayMetric, double> metrics,
  required List<_Session> sessions,
  required BodyFacts facts,
  required double? scalesKg,
  required bool isOldKg,
}) {
  final canEstimate = facts.missing(day, hasScales: scalesKg != null).isEmpty;
  final kg = isOldKg ? facts._weight ?? scalesKg : scalesKg ?? facts._weight;
  final atRest = canEstimate
      ? _atRest(
          kg: kg!,
          cm: facts._height!,
          age: day.date.year - facts.birthYear!,
          sex: facts.sex,
        )
      : null;

  // The Fitbit's number is all you burned, resting and exercise included, so
  // nothing may be added to it. Nobody burns clearly less than at rest: then
  // the Fitbit has only part of the day, as when it was off or ran empty.
  final measured = _real(metrics[DayMetric.calories]);
  final least = atRest == null ? _leastAtRest : .9 * atRest;
  if (measured != null && measured >= least * synced) {
    return Burn(measured, BurnSource.fitbit);
  }
  if (atRest == null || share == 0) return null;

  final done = [for (final s in sessions) ?s.on(day)];
  final elsewhere = done.any((s) => !s.effort.isOnFoot);
  final kcal =
      atRest * _sitting * share +
      _kilometres(metrics, facts._height!, hasOther: elsewhere) *
          _perKgAndKm *
          kg! +
      _metHours(done) * kg;
  return kcal.isFinite ? Burn(kcal, BurnSource.estimate) : null;
}

/// What a body needs in a day of lying still, in kcal, by the formula of
/// Mifflin and St Jeor. It was made for adults.
double _atRest({
  required double kg,
  required double cm,
  required int age,
  required Sex sex,
}) =>
    10 * kg +
    6.25 * cm -
    5 * age +
    switch (sex) {
      Sex.male => 5,
      Sex.female => -161,
      Sex.unsaid => -78,
    };

/// What even a small and old body needs, for who told nothing about theirs.
const _leastAtRest = 800;

/// How many hours the Fitbit's numbers may be behind on the current day.
const _syncDelay = 4;

/// In days. After this, the weight you typed comes before that of the scales.
const _oldWeight = 180;

/// A day of sitting and standing takes a fifth more than lying still.
const _sitting = 1.2;

/// What walking takes on top of that, for each kilogram and kilometre.
const _perKgAndKm = .5;

/// How far you walked. Steps come first: the distance can have cycling in it,
/// so without steps it only counts when there was no workout of that sort.
double _kilometres(
  Map<DayMetric, double> metrics,
  double cm, {
  required bool hasOther,
}) {
  // A step is about 0.414 of your height.
  if (_real(metrics[DayMetric.steps]) case final steps?) {
    return steps * .414 * cm / 100000;
  }
  return hasOther ? 0 : (_real(metrics[DayMetric.distance]) ?? 0) / 1000;
}

/// A workout that the steps don't show, on the clock of where it was done.
class _Session {
  const _Session(this.from, this.to, this.effort);

  factory _Session.of(HealthRecord r) {
    DateTime clock(DateTime at) =>
        at.toUtc().add(Duration(minutes: r.offsetMinutes));
    return _Session(
      clock(r.startAt),
      clock(r.endAt),
      _effortOf(
        r.detail == null ? null : ExerciseDetail.decode(r.detail!).type,
      ),
    );
  }

  final DateTime from, to;

  final _Effort effort;

  /// The part on [day], or null. One that runs past midnight is cut there, and
  /// each day gets its own part. The night the clocks change, that can be an
  /// hour off.
  _Session? on(LocalDay day) {
    final start = day.date, end = day.addDays(1).date;
    final part = _Session(
      from.isBefore(start) ? start : from,
      to.isAfter(end) ? end : to,
      effort,
    );
    return part.from.isBefore(part.to) ? part : null;
  }
}

/// How many times as much a workout takes as sitting still, and whether it is
/// one that your steps and distance are about.
typedef _Effort = ({double met, bool isOnFoot});

/// In round numbers for an ordinary effort, after the Compendium of Physical
/// Activities. The names are those of Health Connect.
///
/// What is done on foot is in the steps already, but only as if you had walked
/// on level ground. So that has a lower number here than in the Compendium, for
/// what comes on top, as do games with a lot of running.
_Effort _effortOf(String? type) {
  final onFoot = switch (type) {
    'WALKING' || 'WALKING_TREADMILL' || 'GOLF' => 1.0,
    'HIKING' || 'SNOWSHOEING' => 3.0,
    'RUNNING' || 'RUNNING_TREADMILL' => 5.0,
    'STAIRS' || 'STAIR_CLIMBING' || 'STAIR_CLIMBING_MACHINE' => 6.0,
    _ => null,
  };
  if (onFoot != null) return (met: onFoot, isOnFoot: true);
  final met = switch (type) {
    'HIGH_INTENSITY_INTERVAL_TRAINING' || 'MARTIAL_ARTS' || 'WATER_POLO' => 8.0,
    'BIKING' ||
    'BIKING_STATIONARY' ||
    'ICE_SKATING' ||
    'ROWING' ||
    'ROWING_MACHINE' ||
    'SKATING' ||
    'SKIING' => 7.0,
    'BOXING' ||
    'FENCING' ||
    'ROCK_CLIMBING' ||
    'SWIMMING' ||
    'SWIMMING_OPEN_WATER' ||
    'SWIMMING_POOL' => 6.0,
    'AMERICAN_FOOTBALL' ||
    'AUSTRALIAN_FOOTBALL' ||
    'HANDBALL' ||
    'HOCKEY' ||
    'RACQUETBALL' ||
    'RUGBY' ||
    'SOCCER' ||
    'SQUASH' ||
    'TENNIS' ||
    'PADDLE_SPORTS' ||
    'SNOWBOARDING' => 5.0,
    'FRISBEE_DISC' || 'PILATES' || 'SAILING' || 'SURFING' || 'YOGA' => 3.0,
    'GUIDED_BREATHING' => 1.0,
    // Strength training, lighter games, dancing, and whatever has no name of
    // its own.
    _ => 4.0,
  };
  return (met: met, isOnFoot: false);
}

/// What [sessions] take on top of sitting still, in kcal for each kilogram.
/// Two apps can save the same workout, so each minute counts once, as the
/// hardest of what was going on.
double _metHours(List<_Session> sessions) {
  final times = {
    for (final s in sessions) ...[s.from, s.to],
  }.toList()..sort();
  var sum = 0.0;
  for (var i = 1; i < times.length; i++) {
    final (from, to) = (times[i - 1], times[i]);
    final hardest = [
      for (final s in sessions)
        if (!s.from.isAfter(from) && !s.to.isBefore(to)) s.effort.met,
    ].fold(1.0, max);
    sum += (hardest - 1) * to.difference(from).inMilliseconds / 3600000;
  }
  return sum;
}

/// What [items] come to together. One whose number can't be read counts as 0.
double totalOf(List<FoodItem> items) =>
    _twoDecimals(items.fold(0, (sum, i) => sum + (_real(i.kcal) ?? 0)));

/// Without what a computer adds, as in 0.1 + 0.2.
double _twoDecimals(double v) => double.parse(v.toStringAsFixed(2));

/// What [items] come to as the note of an entry, such as "Roti (2 pieces) 240,
/// Dal (1 bowl) 180". One food goes without its number, which is that of the
/// entry. Empty when it would say no more than the entry itself.
String noteOf(List<FoodItem> items) {
  String clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
  final parts = <(String, String)>[];
  for (final i in items) {
    final (name, portion) = (clean(i.name), clean(i.portion));
    final kcal = _real(i.kcal);
    final what = name.isEmpty
        ? portion
        : portion.isEmpty
        ? name
        : '$name ($portion)';
    if (what.isEmpty && kcal == null) continue;
    // No commas within a number, as they stand between the foods.
    parts.add((what, plainNumber(_twoDecimals(kcal ?? 0))));
  }
  if (parts case [(final what, _)]) return what;
  return [
    for (final (what, number) in parts) what.isEmpty ? number : '$what $number',
  ].join(', ');
}

/// What [noteOf] made the note of, to change it again. [total] is the number of
/// the entry. Words of your own, or a list that doesn't come to that number,
/// become one food.
List<FoodItem> itemsOf(String? note, double? total) {
  final text = (note ?? '').trim();
  final items = <FoodItem>[];
  for (final m in _listed.allMatches(text)) {
    items.add(_named(m[1]!.trim(), double.parse(m[2]!)));
  }
  // Only what would be written the same way has been read right.
  if (items.length > 1 && noteOf(items) == text && totalOf(items) == total) {
    return items;
  }
  return [_named(text, total)];
}

final _listed = RegExp(r'(.*?)(?<![^ ])(\d+(?:\.\d+)?)(?:, |$)');

FoodItem _named(String what, double? kcal) =>
    switch (RegExp(r'^(.*\S) \(([^()]+)\)$').firstMatch(what)) {
      null => FoodItem(name: what, kcal: kcal),
      final m => FoodItem(name: m[1]!, portion: m[2]!, kcal: kcal),
    };
