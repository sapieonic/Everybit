import 'dart:math';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'health.dart';
import 'links.dart';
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

  /// One value, or an average of several. Next to [beside], both are rounded
  /// alike, and as exactly as it takes to tell them apart.
  String format(double v, [double? beside]);

  /// A short form for the side of the chart.
  String formatAxis(double v) => format(v);

  /// "3 bpm lower", or null when both look the same. Goes by the values as
  /// [format] shows them next to each other, so that it always agrees.
  String? describeChange(double from, double to);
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
  String format(double v, [double? beside]) => formatMetric(metric, v, beside);
  @override
  String formatAxis(double v) => switch (metric) {
    DayMetric.distance => format(v),
    // "6 h 50", short enough to stand beside a chart.
    _ when metric.unit == 'min' && v >= 60 => formatMinutes(
      v,
    ).replaceFirst(RegExp(r' min$'), ''),
    _ when metric.unit == 'min' => formatMinutes(v),
    _ => formatNumber(v),
  };
  @override
  String? describeChange(double from, double to) =>
      describeGap(metric, from, to);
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
  String format(double v, [double? beside]) => _write(_shown(v, beside));

  /// Shares of days are shown in percent.
  double _shown(double v, [double? beside]) => isYesNo
      ? (v * 100).roundToDouble()
      : roundTo(
          v,
          decimalsForAmounts(
            [v, ?beside],
            // From 1,000 ml up, it is shown in litres.
            inLitres:
                max(v, beside ?? 0) >= 999.5 &&
                tracker.unit?.trim().toLowerCase() == 'ml',
          ),
        );

  /// Writes a number that is rounded already.
  String _write(double v) => switch (tracker.type) {
    TrackerType.yesNo => '${v.round()}%',
    TrackerType.rating => '${formatNumber(v, 6)} of 5',
    _ => formatAmount(v, tracker.unit, 6),
  };

  @override
  String formatAxis(double v) => switch (tracker.type) {
    TrackerType.yesNo => v == 1 ? 'Yes' : (v == 0 ? 'No' : ''),
    _ => formatNumber(v),
  };
  @override
  String? describeChange(double from, double to) {
    final gap = roundTo(_shown(to, from) - _shown(from, to), 6);
    if (gap == 0) return null;
    final size = switch (tracker.type) {
      TrackerType.yesNo => '${formatNumber(gap.abs())} percentage points',
      TrackerType.rating => formatNumber(gap.abs(), 6),
      _ => _write(gap.abs()),
    };
    return '$size ${gap > 0 ? 'higher' : 'lower'}';
  }
}

/// One metric over some days, with what can honestly be said about it.
class Trend {
  Trend._(this.metric, this.length, this.days, this.values, this._logged);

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
    return Trend._(
      metric,
      length,
      shown,
      [for (final d in shown) metric.valueOn(d)],
      switch (metric) {
        TrackerTrend(:final tracker) when tracker.type == TrackerType.amount =>
          _loggedOn(tracker, days, shown),
        _ => null,
      },
    );
  }

  /// 1 for a day with an entry and 0 for a day without, or null before the
  /// tracker was there.
  static List<double?> _loggedOn(
    Tracker t,
    List<DailySummary> all,
    List<DailySummary> shown,
  ) {
    final known = knownDays(Habit.logged(t.id), all, [t]);
    return [
      for (final d in shown)
        if (!known(d.day)) null else d.trackers.containsKey(t.id) ? 1 : 0,
    ];
  }

  /// Days with a value that the start and the end must each have before the
  /// app compares them.
  static const needed = 5;

  final TrendMetric metric;
  final int length;
  final List<DailySummary> days;

  /// One for each day, or null where it is missing.
  final List<double?> values;

  /// Only for amounts. Going from a beer each day to one every other day
  /// leaves the average of the days with a beer as it was.
  final List<double?>? _logged;

  late final Group all = Group(values.nonNulls);
  double? get average => all.average;

  /// How many days the start and the end of the period have: whole weeks, so
  /// that both have the same number of weekends, and four of them at most.
  late final int part = min(4, length ~/ 14) * 7;
  bool get longEnough => part >= needed;

  Comparison _compare(List<double?>? v) {
    Iterable<DayValue> some(bool Function(int) isIn) => [
      if (v != null)
        for (final (i, x) in v.indexed)
          if (x != null && isIn(i)) (day: i, value: x),
    ];
    return Comparison(
      some((i) => i < part),
      some((i) => i >= days.length - part),
    );
  }

  bool _isEnough(Comparison c) =>
      longEnough &&
      days.length >= 2 * part &&
      c.before.count >= needed &&
      c.after.count >= needed;

  /// The averages at the start and at the end.
  late final Comparison comparison = _compare(values);

  /// The share of days it was logged on, at the start and at the end.
  late final Comparison _daysLogged = _compare(_logged);

  bool get hasAverages => _isEnough(comparison);
  bool get _hasDaysLogged => _isEnough(_daysLogged);
  bool get enoughToCompare => hasAverages || _hasDaysLogged;

  /// "3 bpm lower" at the end than at the start, by the values on screen. Null
  /// when they look the same or there are too few days.
  String? get difference => hasAverages
      ? metric.describeChange(
          comparison.before.average!,
          comparison.after.average!,
        )
      : null;

  /// Whether it went up or down by more than its usual ups and downs. A change
  /// too small to see in the numbers on screen is not worth a word either.
  late final bool averageChanged =
      difference != null && comparison.isClear(atLeast: needed);

  /// Whether it was logged on clearly more or fewer days than before.
  late final bool daysChanged =
      _hasDaysLogged && _daysLogged.isClear(atLeast: needed);

  bool get hasChanged => averageChanged || daysChanged;

  /// "Resting heart rate fell from 61 bpm to 58 bpm".
  String get headline {
    if (all.count == 0) return '${metric.label}: nothing in this time';
    if (averageChanged) {
      final (a, b) = (comparison.before.average!, comparison.after.average!);
      final (from, to) = (metric.format(a, b), metric.format(b, a));
      if (metric.isYesNo) {
        return '${metric.label}: yes on $from of days, then on $to';
      }
      final up = b > a;
      return '${metric.label} ${up ? 'rose' : 'fell'} from $from to $to'
          '${_logged == null ? '' : ' on days you logged it'}';
    }
    if (daysChanged) {
      final up = _daysLogged.after.average! > _daysLogged.before.average!;
      return '${metric.label}: logged on ${up ? 'more' : 'fewer'} days';
    }
    return enoughToCompare ? '${metric.label}: no clear change' : metric.label;
  }

  /// "Logged on 14 of 14 days at the start, and on 7 of 14 at the end", or
  /// null when that says nothing.
  String? get daysText {
    if (!_hasDaysLogged) return null;
    String on(Group g) => '${g.values.where((v) => v == 1).length} of';
    final (a, b) = (_daysLogged.before, _daysLogged.after);
    return 'Logged on ${on(a)} ${a.count} days at the start, and on '
        '${on(b)} ${b.count} at the end';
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
    if (!hasChanged) {
      return 'The first $part days and the last $part differ by no more than '
          'your usual ups and downs.';
    }
    return [
      if (averageChanged)
        'This compares the average of the first $part days with the last '
            '$part. The gap is bigger than your usual ups and downs.',
      if (daysChanged) ...[
        '$daysText.',
        if (!averageChanged)
          'That is more than your usual ups and downs. '
              '${hasAverages ? 'The average on days you logged it shows no clear change.' : 'There are too few of those days to compare the averages.'}',
      ],
    ].join(' ');
  }

  /// "Average 7 h 2 min, from 26 of 28 days".
  String get averageText {
    if (all.count == 0) return '';
    if (metric.isYesNo) {
      return 'Yes on ${values.where((v) => v == 1).length} of the '
          '${all.count} days you answered';
    }
    final average = 'Average ${metric.format(this.average!)}';
    return _logged == null
        ? '$average, from ${all.count} of ${days.length} days'
        : '$average on days you logged it (${all.count} of ${days.length})';
  }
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
