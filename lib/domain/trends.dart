import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'health.dart';
import 'metrics.dart';
import 'noise.dart';
import 'summary.dart';
import 'tracker_type.dart';

/// Something with one value a day that can be drawn over time.
sealed class TrendMetric {
  const TrendMetric();

  /// Remembers a choice. Stored, so never change how it is made.
  String get id;
  String get label;

  /// Null when there is nothing for that day. Never a guess, and never 0.
  double? valueOn(DailySummary day);

  /// True when the current day isn't complete yet.
  bool get growsDuringDay;
  bool get isYesNo => false;

  /// One value, or an average of several.
  String format(double v);

  /// A short form for the side of the chart.
  String formatAxis(double v) => format(v);
}

class HealthTrend extends TrendMetric {
  const HealthTrend(this.metric);
  final DayMetric metric;

  @override
  String get id => 'health:${metric.code}';
  @override
  String get label => healthLabel(metric);
  @override
  double? valueOn(DailySummary day) => day.health[metric];
  @override
  bool get growsDuringDay => growsUntilMidnight(metric);
  @override
  String format(double v) => formatMetric(metric, v);
  @override
  String formatAxis(double v) => switch (metric) {
    DayMetric.distance => format(v),
    _ when metric.unit == 'min' && v >= 60 => '${formatNumber(v / 60)} h',
    _ when metric.unit == 'min' => '${formatNumber(v)} min',
    _ => formatNumber(v),
  };
}

class TrackerTrend extends TrendMetric {
  const TrackerTrend(this.tracker);
  final Tracker tracker;

  @override
  String get id => 'tracker:${tracker.id}';
  @override
  String get label => tracker.name;
  @override
  double? valueOn(DailySummary day) {
    final s = day.trackers[tracker.id];
    if (s == null) return null;
    return switch (tracker.type) {
      TrackerType.amount => s.total,
      TrackerType.rating => s.average,
      TrackerType.yesNo => s.anyYes! ? 1 : 0,
      TrackerType.words => null,
    };
  }

  @override
  bool get growsDuringDay => true;
  @override
  bool get isYesNo => tracker.type == TrackerType.yesNo;
  @override
  String format(double v) => switch (tracker.type) {
    TrackerType.yesNo => '${(v * 100).round()}%',
    TrackerType.rating => '${formatNumber(roundForReading(v))} of 5',
    _ => formatAmount(roundForReading(v), tracker.unit),
  };
  @override
  String formatAxis(double v) => switch (tracker.type) {
    TrackerType.yesNo => v == 1 ? 'Yes' : (v == 0 ? 'No' : ''),
    _ => formatNumber(v),
  };
}

/// One metric over some days, with what can honestly be said about it.
class Trend {
  Trend._(this.metric, this.length, this.days, this.values);

  /// [days] must be in order without holes, and end on the current day.
  factory Trend.of(
    TrendMetric metric,
    List<DailySummary> days, {
    required int length,
  }) {
    // Half a day of steps would look like a sudden drop.
    final end = metric.growsDuringDay ? days.length - 1 : days.length;
    final start = end - length < 0 ? 0 : end - length;
    final shown = days.sublist(start, end < 0 ? 0 : end);
    return Trend._(metric, length, shown, [
      for (final d in shown) metric.valueOn(d),
    ]);
  }

  /// Days with a value that the start and the end must each have before the
  /// app compares them.
  static const needed = 5;

  final TrendMetric metric;
  final int length;
  final List<DailySummary> days;

  /// One for each day, or null where it is missing.
  final List<double?> values;

  late final Group all = Group(values.nonNulls);
  double? get average => all.average;

  /// The first and the last third of the period.
  int get _part => length ~/ 3;
  bool get longEnough => _part >= needed;
  late final Comparison comparison = Comparison(
    values.take(_part).nonNulls,
    values.skip(values.length < _part ? 0 : values.length - _part).nonNulls,
  );

  bool get enoughToCompare =>
      longEnough &&
      values.length >= 2 * _part &&
      comparison.before.count >= needed &&
      comparison.after.count >= needed;

  /// Whether it went up or down by more than its usual ups and downs. A change
  /// too small to see in the numbers on screen is not worth a word either.
  bool get hasChanged =>
      enoughToCompare &&
      comparison.isClear(atLeast: needed) &&
      metric.format(comparison.before.average!) !=
          metric.format(comparison.after.average!);

  /// "Resting heart rate fell from 61 bpm to 58 bpm".
  String get headline {
    if (all.count == 0) return '${metric.label}: nothing in this time';
    if (!hasChanged) {
      return enoughToCompare
          ? '${metric.label}: no clear change'
          : metric.label;
    }
    final word = comparison.change > 0 ? 'rose' : 'fell';
    final (from, to) = (
      metric.format(comparison.before.average!),
      metric.format(comparison.after.average!),
    );
    return metric.isYesNo
        ? '${metric.label}: yes on $from of days, then on $to'
        : '${metric.label} $word from $from to $to';
  }

  /// Says how sure the headline is, and why.
  String get detail {
    if (all.count == 0) return 'Try a longer time, or another number.';
    if (!longEnough) {
      return 'A week is too short to tell a change from normal ups and downs.';
    }
    if (!enoughToCompare) {
      return 'There are too few days yet to say whether it is changing. The '
          'start and the end of this time each need $needed.';
    }
    return hasChanged
        ? 'This compares the average of the first $_part days with the last '
              '$_part. The gap is bigger than your usual ups and downs.'
        : 'The first $_part days and the last $_part differ by no more than '
              'your usual ups and downs.';
  }

  /// "Average 7 h 2 min, from 26 of 28 days".
  String get averageText => all.count == 0
      ? ''
      : metric.isYesNo
      ? 'Yes on ${values.where((v) => v == 1).length} of the ${all.count} days '
            'you answered'
      : 'Average ${metric.format(average!)}, from ${all.count} of '
            '${days.length} days';
}

/// The range you are in on most days: the middle eight out of ten days.
class NormalRange {
  const NormalRange._(this.low, this.middle, this.high, this.count);

  static const lookBack = 28;
  static const minimumDays = 14;

  final double low;
  final double middle;
  final double high;
  final int count;

  /// From the four weeks before [day], or null with fewer than [minimumDays]
  /// values. The day itself is left out, so that it can be compared.
  static NormalRange? before(
    LocalDay day,
    List<DailySummary> days,
    DayMetric metric,
  ) {
    final values = [
      for (final d in days)
        if (d.day.compareTo(day) < 0 && day.daysSince(d.day) <= lookBack)
          ?d.health[metric],
    ]..sort();
    if (values.length < minimumDays) return null;
    double at(double part) {
      final x = part * (values.length - 1);
      final i = x.floor();
      if (i + 1 >= values.length) return values.last;
      return values[i] + (x - i) * (values[i + 1] - values[i]);
    }

    return NormalRange._(at(.1), at(.5), at(.9), values.length);
  }
}

/// Every metric that has at least one value in [days].
List<TrendMetric> metricsWithData(
  List<DailySummary> days,
  List<Tracker> trackers,
) => [
  for (final m in [
    for (final m in DayMetric.values) HealthTrend(m),
    for (final t in trackers)
      if (t.type != TrackerType.words) TrackerTrend(t),
  ])
    if (days.any((d) => m.valueOn(d) != null)) m,
];
