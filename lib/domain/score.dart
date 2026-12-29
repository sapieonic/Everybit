import 'dart:convert';
import 'dart:math';

import '../data/health_store.dart' show DayNumbers;
import 'daily.dart';
import 'day.dart';
import 'health.dart';
import 'metrics.dart';
import 'summary.dart';
import 'trends.dart';

/// What can count towards your own score. The [code] is stored in the database
/// and in backups, so never change an existing one.
enum ScoreMeasure {
  sleep(
    'sleep',
    'Sleep',
    DayMetric.asleepMinutes,
    usualTarget: 450,
    step: 15,
    lowest: 180,
    highest: 720,
  ),
  steps(
    'steps',
    'Steps',
    DayMetric.steps,
    usualTarget: 8000,
    step: 500,
    lowest: 500,
    highest: 40000,
  ),
  exercise(
    'exercise',
    'Exercise',
    DayMetric.exerciseMinutes,
    usualTarget: 30,
    step: 5,
    lowest: 5,
    highest: 240,
  ),
  restingHeartRate(
    'resting_heart_rate',
    'Resting heart rate',
    DayMetric.restingHeartRate,
    usualTarget: 1,
    step: 1,
    lowest: 0,
    highest: 10,
  ),
  variability(
    'variability',
    'Heart rate variability',
    DayMetric.variability,
    usualTarget: 90,
    step: 5,
    lowest: 50,
    highest: 100,
  );

  const ScoreMeasure(
    this.code,
    this.label,
    this.metric, {
    required this.usualTarget,
    required this.step,
    required this.lowest,
    required this.highest,
  });

  final String code;
  final String label;
  final DayMetric metric;

  /// Minutes, steps, beats above your normal, or percent of your normal.
  final double usualTarget;
  final double step;
  final double lowest;
  final double highest;

  /// Steps and exercise come from the day before, because the current day
  /// isn't over. So every morning has a complete score.
  bool get fromDayBefore => growsUntilMidnight(metric);

  /// Compared with your own normal in place of a fixed number.
  bool get usesNormal => this == restingHeartRate || this == variability;

  String formatTarget(double t) => switch (this) {
    restingHeartRate => t == 0 ? 'Your normal' : 'Normal +${formatNumber(t)}',
    variability => '${formatNumber(t)}% of normal',
    steps => '${formatMetric(metric, t)} steps',
    _ => formatMetric(metric, t),
  };

  /// The whole rule in one sentence.
  String explain(double t) => switch (this) {
    sleep =>
      'Full points from ${formatMetric(metric, t)}. Less sleep gets that '
          'share of the points.',
    steps || exercise =>
      'Full points from ${formatTarget(t)} the day before. Less gets '
          'that share of the points.',
    restingHeartRate =>
      '${t == 0 ? 'Full points up to your normal.' : 'Full points up to ${formatNumber(t)} bpm above your normal.'} '
          'Each beat above that takes away a tenth.',
    variability =>
      'Full points from ${formatNumber(t)}% of your normal. Less gets that '
          'share of the points.',
  };

  /// From 0 to 1. Goes by the numbers as they are shown, so that "60 bpm.
  /// Your normal is 60 bpm" never loses a point.
  double _share(double value, double target, NormalRange? normal) {
    final v = shownValue(metric, value);
    final middle = normal == null ? 0.0 : shownValue(metric, normal.middle);
    final share = switch (this) {
      restingHeartRate => 1 - (v - middle - target) / 10,
      variability => v / (middle * target / 100),
      _ => v / target,
    };
    // A tiny margin, because 90% of 50 is not quite 45 to a computer.
    return share.isNaN
        ? 0
        : share > 1 - 1e-9
        ? 1
        : max(0, share.toDouble());
  }
}

/// One rule of your score.
class ScorePart {
  const ScorePart(this.measure, {required this.target, this.weight = 2});
  ScorePart.usual(this.measure) : target = measure.usualTarget, weight = 2;

  final ScoreMeasure measure;
  final double target;

  /// 1, 2 or 3. A part with weight 2 counts twice as much as one with 1.
  final int weight;

  ScorePart copyWith({double? target, int? weight}) => ScorePart(
    measure,
    target: target ?? this.target,
    weight: weight ?? this.weight,
  );
}

/// The rules you chose. Off until you switch them on.
class ScoreRules {
  const ScoreRules({this.on = false, required this.parts});

  static const key = 'own_score';
  static const notGoogles =
      'This is your own score. It won’t match the ones in Google Health, which '
      'use rules Google doesn’t share.';

  static final ScoreRules initial = ScoreRules(
    parts: [
      ScorePart.usual(ScoreMeasure.sleep),
      ScorePart.usual(ScoreMeasure.restingHeartRate),
      ScorePart.usual(ScoreMeasure.steps),
    ],
  );

  final bool on;

  /// At most one for each measure, in the order of [ScoreMeasure].
  final List<ScorePart> parts;

  ScorePart? part(ScoreMeasure m) =>
      parts.where((p) => p.measure == m).firstOrNull;

  ScoreRules withOn(bool on) => ScoreRules(on: on, parts: parts);

  /// Adds or replaces the rule for a measure, or removes it with null.
  ScoreRules withPart(ScoreMeasure m, ScorePart? part) => ScoreRules(
    on: on,
    parts: [
      for (final x in ScoreMeasure.values) ?(x == m ? part : this.part(x)),
    ],
  );

  String encode() => jsonEncode({
    'on': on,
    'parts': [
      for (final p in parts)
        {'measure': p.measure.code, 'target': p.target, 'weight': p.weight},
    ],
  });

  /// Keeps what it understands. A part it doesn't know is left out, and a
  /// number that makes no sense becomes the usual one. Text that can't be read
  /// at all gives the first rules, switched off.
  factory ScoreRules.decode(String? text) {
    Object? json;
    try {
      json = jsonDecode(text ?? '');
    } on FormatException {
      return initial;
    }
    if (json is! Map || json['parts'] is! List) return initial;
    final found = <ScoreMeasure, ScorePart>{};
    for (final p in json['parts'] as List) {
      if (p is! Map) continue;
      final m = ScoreMeasure.values
          .where((m) => m.code == p['measure'])
          .firstOrNull;
      if (m == null) continue;
      final (target, weight) = (p['target'], p['weight']);
      found[m] = ScorePart(
        m,
        target: target is num && target >= m.lowest && target <= m.highest
            ? target.toDouble()
            : m.usualTarget,
        weight: weight is int && weight >= 1 && weight <= 3 ? weight : 2,
      );
    }
    return ScoreRules(
      on: json['on'] == true,
      parts: [for (final m in ScoreMeasure.values) ?found[m]],
    );
  }
}

/// How one rule counted.
class ScoredPart {
  const ScoredPart(
    this.part, {
    this.value,
    this.normal,
    this.points,
    this.outOf,
  });

  final ScorePart part;
  final double? value;
  final NormalRange? normal;

  /// Null when this part could not be counted.
  final int? points;
  final int? outOf;

  bool get counted => points != null;

  /// "6 h 50 min of 7 h 30 min", or why it is missing.
  String get detail {
    final m = part.measure;
    final v = value;
    if (v == null) {
      return m.fromDayBefore
          ? 'Not counted: no reading for the day before'
          : 'Not counted: no reading for this day';
    }
    final shown = formatMetric(m.metric, v);
    if (!m.usesNormal) {
      final target = m.formatTarget(part.target);
      return '$shown of $target${m.fromDayBefore ? ', the day before' : ''}';
    }
    final n = normal;
    return n == null
        ? 'Not counted: your normal needs ${NormalRange.minimumDays} days of '
              'readings in the last four weeks'
        : '$shown. Your normal is ${formatMetric(m.metric, n.middle)}';
  }
}

/// Your score for one day, from 0 to 100, and where it came from.
class Score {
  const Score._(this.total, this.parts);

  /// Null when less than half of what you chose, by weight, could be counted.
  final int? total;
  final List<ScoredPart> parts;

  bool get isPartial => parts.any((p) => !p.counted);

  /// [days] must be in order without holes.
  factory Score.of(ScoreRules rules, List<DailySummary> days, LocalDay day) {
    double? read(ScoreMeasure m) {
      final wanted = m.fromDayBefore ? day.addDays(-1) : day;
      final health = days.where((d) => d.day == wanted).firstOrNull?.health;
      if (health == null) return null;
      return health[m.metric] ??
          (m == ScoreMeasure.exercise && _wasRestDay(health, days) ? 0 : null);
    }

    final found = [
      for (final p in rules.parts)
        (
          part: p,
          value: read(p.measure),
          normal: p.measure.usesNormal
              ? NormalRange.before(day, days, p.measure.metric)
              : null,
        ),
    ];
    bool counts(({ScorePart part, double? value, NormalRange? normal}) f) =>
        f.value != null && (!f.part.measure.usesNormal || f.normal != null);
    final weights = [for (final f in found) counts(f) ? f.part.weight : 0];
    final known = weights.fold(0, (a, b) => a + b);
    final asked = rules.parts.fold(0, (sum, p) => sum + p.weight);
    // The points of the parts add up to exactly the score you see.
    final outOf = _shareOut(100, weights);
    var total = 0;
    final parts = <ScoredPart>[];
    for (final (i, f) in found.indexed) {
      int? points;
      if (counts(f)) {
        final share = f.part.measure._share(f.value!, f.part.target, f.normal);
        // Close to the target is not on it, so only that gives all points.
        points = share == 1
            ? outOf[i]
            : min((share * outOf[i]).round(), outOf[i] - 1);
        total += points;
      }
      parts.add(
        ScoredPart(
          f.part,
          value: f.value,
          normal: f.normal,
          points: points,
          outOf: points == null ? null : outOf[i],
        ),
      );
    }
    return Score._(known > 0 && known * 2 >= asked ? total : null, parts);
  }

  /// A day without a workout has no exercise number at all. It was a rest day
  /// if the Fitbit measured something else that day, and workouts do reach the
  /// app. Without that, the workout may only be missing.
  static bool _wasRestDay(DayNumbers health, List<DailySummary> days) =>
      wasWorn(health) &&
      days.any((d) => d.health.containsKey(DayMetric.exerciseMinutes));

  /// Splits [whole] by [weights] into whole numbers that add up to it.
  static List<int> _shareOut(int whole, List<int> weights) {
    final sum = weights.fold(0, (a, b) => a + b);
    if (sum == 0) return [for (final _ in weights) 0];
    var given = 0, weight = 0;
    return [
      for (final w in weights)
        () {
          weight += w;
          final upTo = (whole * weight / sum).round();
          final own = upTo - given;
          given = upTo;
          return own;
        }(),
    ];
  }
}

/// Your own score over time.
class ScoreTrend extends Series {
  /// [days] must be in order without holes.
  ScoreTrend(ScoreRules rules, List<DailySummary> days)
    : _totals = {
        for (final d in days) d.day: ?Score.of(rules, days, d.day).total,
      };

  static const note =
      'All days are worked out by the rules you have set now. Where a reading '
      'is missing, the rest counts.';

  final Map<LocalDay, int> _totals;

  bool get isEmpty => _totals.isEmpty;

  @override
  String get id => 'score';
  @override
  String get label => 'Your own score';
  @override
  double? valueOn(DailySummary day) => _totals[day.day]?.toDouble();

  /// Steps and exercise come from the day before, so today is complete.
  @override
  bool get growsDuringDay => false;
  @override
  String format(double v, [double? beside]) => '${v.round()}';
  @override
  String? describeChange(double from, double to) {
    final gap = to.round() - from.round();
    return gap == 0
        ? null
        : '${countOf(gap.abs(), 'point')} ${gap > 0 ? 'higher' : 'lower'}';
  }
}
