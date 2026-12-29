import 'dart:math';

import 'package:intl/intl.dart';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'health.dart';
import 'links.dart';
import 'metrics.dart';
import 'noise.dart';
import 'summary.dart';
import 'tracker_type.dart';
import 'units.dart';

/// Something with one value a day that can be drawn over time.
abstract class Series {
  const Series();

  /// Remembers a choice. Stored, so never change how it is made.
  String get id;
  String get label;

  /// Null when there is nothing for that day. Never a guess, and never 0.
  double? valueOn(DailySummary day);

  /// True when the current day isn't complete yet.
  bool get growsDuringDay;
  bool get isYesNo => false;

  /// From 1 to 5, in whole steps.
  bool get isRating => false;

  /// Whether each value stands for itself, as with your weight. Then the first
  /// and the last one say more than an average, and how often you weighed
  /// yourself says nothing.
  bool get isReading => false;

  /// One value, or an average of several. Next to [beside], both are rounded
  /// alike, and as exactly as it takes to tell them apart.
  String format(double v, [double? beside]);

  /// A short form for the side of the chart.
  String formatAxis(double v) => format(v);

  /// "3 bpm lower", or null when both look the same. Goes by the values as
  /// [format] shows them next to each other, so that it always agrees.
  String? describeChange(double from, double to);
}

/// Something you logged, or that was measured.
sealed class TrendMetric extends Series {
  const TrendMetric();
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
  bool get isReading =>
      metric == DayMetric.weight || metric == DayMetric.bodyFat;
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
  String get label => nameInHistory(tracker);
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
  bool get growsDuringDay => !isReading;
  @override
  bool get isYesNo => tracker.type == TrackerType.yesNo;
  @override
  bool get isRating => tracker.type == TrackerType.rating;
  @override
  bool get isReading => showsLatest(tracker);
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
            inLitres: inLitres(
              tracker.unit,
              max(v, beside ?? 0).roundToDouble(),
            ),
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

/// For something you do on some days only: 1 for a day you did, 0 for a day you
/// didn't, and null when nobody can tell. Null for all other metrics.
///
/// The average of the days you did it says nothing about how many there were.
/// From a workout each day to one a week, it can stay the same.
double? Function(DailySummary)? didOn(Series m, List<DailySummary> all) {
  switch (m) {
    case HealthTrend(metric: DayMetric.exerciseMinutes):
      // A day without a workout has no number at all. It was a rest day if the
      // Fitbit measured something else. But before the first workout, they may
      // not have reached the app.
      final first = all.where((d) => m.valueOn(d) != null).firstOrNull?.day;
      return (d) => m.valueOn(d) != null
          ? 1
          : first == null || d.day.compareTo(first) < 0 || !wasWorn(d.health)
          ? null
          : 0;
    case TrackerTrend(:final tracker)
        when tracker.type == TrackerType.amount && !m.isReading || m.isYesNo:
      final known = knownDays(Habit.logged(tracker.id), all, [tracker]);
      return (d) => !known(d.day)
          ? null
          : m.isYesNo
          ? m.valueOn(d) ?? 0
          : m.valueOn(d) == null
          ? 0
          : 1;
    case _:
      return null;
  }
}

/// A yes/no tracker at the start of some time, next to its end.
///
/// Add saves a yes with one tap, and a no takes more. So many people never log
/// a no, and then every answer is a yes, however few there are. For them the
/// days with a yes are compared, out of all days.
///
/// If you do log a no now and then, a day without an answer can be either. Then
/// the answers are compared. But when you stop logging a no, or answer less
/// often after a bad day, they change without anything else changing. So you
/// must have answered about as often, or the days with a yes must say the same.
class YesNoComparison {
  YesNoComparison({required this.answered, required this.all});

  /// Only days with an answer.
  final Comparison answered;

  /// All days, where one without an answer counts as "no yes".
  final Comparison all;

  late final bool saysNo = [
    ...answered.before.values,
    ...answered.after.values,
  ].contains(0);

  /// The one to go by.
  Comparison get fair => saysNo ? answered : all;

  static bool _isClear(Comparison c) =>
      _change(c) != 0 && c.isClear(atLeast: Trend.needed);

  /// 1 for more, -1 for less, 0 when it looks the same in percent.
  static int _change(Comparison c) {
    int percent(Group g) => ((g.average ?? 0) * 100).round();
    return percent(c.after).compareTo(percent(c.before));
  }

  /// How far the share of days with an answer may move.
  static const sameShare = .25;

  bool get _isFair {
    if (!saysNo) return true;
    double share(Group answered, Group all) => answered.count / all.count;
    final moved =
        share(answered.after, all.after) - share(answered.before, all.before);
    return _change(answered) == _change(all) &&
        (moved.abs() <= sameShare || _isClear(all));
  }

  late final bool isClear = _isClear(fair) && _isFair;

  late final bool isDoubtful =
      !isUnfair && !isClear && fair.isDoubtful(atLeast: Trend.needed);

  /// Something changed, but it may only be how often you answered.
  late final bool isUnfair =
      saysNo && !isClear && (_isClear(answered) || _isClear(all));
}

/// A value to draw: that of one day, or the average of [count] days from [from]
/// to [to]. Those two are places in [Trend.days].
typedef TrendPoint = ({int from, int to, double value, int count});

/// One metric over some days, with what can honestly be said about it.
class Trend {
  Trend._(
    this.metric,
    this.length,
    this.days,
    this.values,
    this._did,
    this._onlyToday,
  );

  /// [days] must be in order without holes, and end on the current day.
  factory Trend.of(
    Series metric,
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
      switch (didOn(metric, days)) {
        final did? => [for (final d in shown) did(d)],
        _ => null,
      },
      metric.growsDuringDay &&
          days.isNotEmpty &&
          metric.valueOn(days.last) != null &&
          shown.every((d) => metric.valueOn(d) == null),
    );
  }

  /// Days with a value that the start and the end must each have before the
  /// app compares them.
  static const needed = 5;

  final Series metric;
  final int length;
  final List<DailySummary> days;

  /// One for each day, or null where it is missing.
  final List<double?> values;

  /// Why some days with a value aren't in here, or null when all are.
  String? get leftOutText => whyLeftOut(metric, days);

  /// By [didOn].
  final List<double?>? _did;

  /// There is a value, but only for the current day, which isn't in here yet.
  final bool _onlyToday;

  late final Group all = Group(values.nonNulls);
  double? get average => all.average;

  /// Whether a [Series.isRating] is drawn week by week. Single days, with gaps
  /// between them, make loose strokes that nobody can read over so long a time.
  bool get isWeekly => metric.isRating && length >= 90;

  /// What to draw. Null where there is nothing, so that a gap stays a gap.
  late final List<TrendPoint?> points = isWeekly
      ? [
          // Counted back from the last day, so that this week is a whole one.
          for (var to = (days.length - 1) % 7; to < days.length; to += 7)
            _average(max(0, to - 6), to),
        ]
      : [for (var i = 0; i < days.length; i++) _average(i, i)];

  TrendPoint? _average(int from, int to) {
    final some = Group(values.sublist(from, to + 1).nonNulls);
    return some.average == null
        ? null
        : (from: from, to: to, value: some.average!, count: some.count);
  }

  /// The first and the last value, with their place in [days]. Null without
  /// any.
  late final (DayValue, DayValue)? _ends = switch (values.indexWhere(
    (v) => v != null,
  )) {
    -1 => null,
    final i => (
      (day: i, value: values[i]!),
      (
        day: values.lastIndexWhere((v) => v != null),
        value: values.nonNulls.last,
      ),
    ),
  };

  /// How many days the start and the end of the period have: whole weeks, so
  /// that both have the same number of weekends, and four of them at most.
  ///
  /// Many people weigh themselves once a week. Four weeks then hold too few
  /// values to compare, so for readings it is the first half and the second.
  late final int part = metric.isReading
      ? length ~/ 2
      : min(4, length ~/ 14) * 7;
  bool get longEnough => part >= needed;

  Comparison _compare(List<double?>? v) {
    final step = metric.isReading ? _usualStep : 1;
    Iterable<DayValue> some(bool Function(int) isIn) => [
      if (v != null)
        for (final (i, x) in v.indexed)
          if (x != null && isIn(i)) (day: (i / step).round(), value: x),
    ];
    return Comparison(
      some((i) => i < part),
      some((i) => i >= days.length - part),
    );
  }

  /// How many days there usually are from one value to the next. A comparison
  /// looks at how alike neighbours are, and those of a weekly value are a week
  /// apart.
  int get _usualStep {
    final at = [
      for (final (i, v) in values.indexed)
        if (v != null) i,
    ];
    final steps = [for (var i = 1; i < at.length; i++) at[i] - at[i - 1]]
      ..sort();
    return steps.isEmpty ? 1 : steps[steps.length ~/ 2];
  }

  bool _isEnough(Comparison c) =>
      longEnough &&
      days.length >= 2 * part &&
      c.before.count >= needed &&
      c.after.count >= needed;

  /// The averages at the start and at the end.
  late final Comparison comparison = _compare(values);

  /// The share of days you did it on, at the start and at the end.
  late final Comparison _daysDone = _compare(_did);

  late final YesNoComparison? _yesNo = metric.isYesNo
      ? YesNoComparison(answered: comparison, all: _daysDone)
      : null;

  bool get hasAverages => _isEnough(comparison);
  bool get _hasDaysDone => _isEnough(_daysDone);
  bool get enoughToCompare =>
      hasAverages || cannotTell || _hasDaysDone && !(_yesNo?.saysNo ?? false);

  /// Whether days without an answer leave open if anything changed.
  bool get cannotTell => _hasDaysDone && (_yesNo?.isUnfair ?? false);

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
      difference != null &&
      (_yesNo?.isClear ?? comparison.isClear(atLeast: needed));

  /// Whether you did it on clearly more or fewer days than before.
  late final bool daysChanged =
      _hasDaysDone &&
      switch (_yesNo) {
        null => _daysDone.isClear(atLeast: needed),
        final c => !c.saysNo && c.isClear,
      };

  /// Whether how often you did it may have changed, or not.
  late final bool _daysDoubtful =
      _hasDaysDone &&
      (_yesNo?.isDoubtful ?? _daysDone.isDoubtful(atLeast: needed));

  bool get hasChanged => averageChanged || daysChanged;

  /// Whether only the number of days was compared, as there are too few of them
  /// to compare what you logged.
  bool get _onlyDaysCompared => !hasAverages && _yesNo == null && _hasDaysDone;

  /// "Resting heart rate fell from 61 bpm to 58 bpm".
  String get headline {
    if (_onlyToday) return '${metric.label}: nothing in this time yet';
    if (all.count == 0) return '${metric.label}: nothing in this time';
    if (metric.isReading) return _readingHeadline;
    if (averageChanged) {
      final (a, b) = (comparison.before.average!, comparison.after.average!);
      final (from, to) = (metric.format(a, b), metric.format(b, a));
      if (metric.isYesNo) {
        return '${metric.label}: yes on $from of the days you answered, then '
            'on $to';
      }
      final up = b > a;
      return '${metric.label} ${up ? 'rose' : 'fell'} from $from to $to'
          '${_did == null ? '' : ' $_onDaysDone'}';
    }
    if (daysChanged) {
      final up = _daysDone.after.average! > _daysDone.before.average!;
      final what = switch (metric) {
        HealthTrend() => '',
        _ => metric.isYesNo ? 'yes ' : 'logged ',
      };
      return '${metric.label}: ${what}on ${up ? 'more' : 'fewer'} days';
    }
    if (cannotTell) return '${metric.label}: can’t be compared fairly';
    if (_daysDoubtful) return '${metric.label}: can’t say for sure';
    if (_onlyDaysCompared) {
      return '${metric.label}: ${metric is HealthTrend ? '' : 'logged '}about '
          'as often as before';
    }
    return enoughToCompare ? '${metric.label}: no clear change' : metric.label;
  }

  /// Whether a change of a reading can't be told from its usual ups and downs.
  late final bool readingDoubtful =
      hasAverages &&
      !averageChanged &&
      difference != null &&
      comparison.isDoubtful(atLeast: needed);

  /// "Weight fell from 87.2 kg to 80 kg", from the first value to the last.
  /// Without a clear change, it gives only the two.
  String get _readingHeadline {
    var ((value: a, day: _), (value: b, day: _)) = _ends!;
    if (all.count == 1) return '${metric.label}: ${metric.format(a)}';
    if (averageChanged) {
      final (c, d) = (comparison.before.average!, comparison.after.average!);
      // One odd value at an end must not turn it around.
      if ((b - a).sign != (d - c).sign || metric.describeChange(a, b) == null) {
        (a, b) = (c, d);
      }
      return '${metric.label} ${d > c ? 'rose' : 'fell'} from '
          '${metric.format(a, b)} to ${metric.format(b, a)}';
    }
    if (hasAverages && !readingDoubtful) {
      return '${metric.label}: no clear change';
    }
    return metric.describeChange(a, b) == null
        ? '${metric.label}: ${metric.format(a)}, as at the start'
        : '${metric.label}: ${metric.format(a, b)}, then ${metric.format(b, a)}';
  }

  String get _readingDetail {
    final (first, last) = _ends!;
    DateTime date(DayValue v) => days[v.day].day.date;
    final format = DateFormat(
      date(first).year == date(last).year ? 'd MMM' : 'd MMM y',
    );
    String on(DayValue v, DayValue beside) =>
        '${metric.format(v.value, beside.value)} on ${format.format(date(v))}';
    if (all.count == 1) {
      return 'The only value in this time, from ${format.format(date(first))}.';
    }
    final (before, after) = (
      comparison.before.average,
      comparison.after.average,
    );
    return '${on(first, last)} and ${on(last, first)}. ${switch (0) {
      _ when !longEnough => _tooShort,
      _ when !hasAverages => 'There are too few values to say whether that is a change or only '
          'ups and downs. Each half of this time needs $needed.',
      _ when readingDoubtful => 'That could be a change, or only your usual ups and downs.',
      _ when averageChanged => 'On average it was ${metric.format(before!, after!)} in the first '
          '$part days and ${metric.format(after, before)} in the last $part. '
          'The gap is bigger than your usual ups and downs.',
      _ => _sameAverages,
    }}';
  }

  static const _tooShort =
      'A week is too short to tell a change from normal ups and downs.';

  /// Only for values that were compared.
  String get _sameAverages =>
      'The first $part days and the last $part differ by no more than your '
      'usual ups and downs.';

  String get _onDaysDone => metric is HealthTrend
      ? 'on days with a workout'
      : 'on days you logged it';

  /// "Logged on 14 of 14 days at the start, and on 7 of 14 at the end", or
  /// null when that says nothing.
  String? get daysText {
    if (!_hasDaysDone) return null;
    final (what, which) = switch (metric) {
      HealthTrend() => ('Workouts', 'days with readings'),
      _ when _yesNo == null => ('Logged', 'days'),
      _ when _yesNo.saysNo => ('Yes', 'days with an answer'),
      _ => ('Yes', 'days'),
    };
    final Comparison(:before, :after) = _yesNo?.fair ?? _daysDone;
    String on(Group g) =>
        'on ${g.values.where((v) => v == 1).length} of ${g.count}';
    // "0 of 0 days" would read like a no.
    if (before.count == 0) {
      return 'No answers at the start, and yes ${on(after)} $which at the end';
    }
    final start = '$what ${on(before)} $which at the start';
    return after.count == 0
        ? '$start, and no answers at the end'
        : '$start, and ${on(after)} at the end';
  }

  static const doubt =
      'That could be a change, or only your usual ups and downs. There are too '
      'few days to tell.';

  /// Says how sure the headline is, and why.
  String get detail {
    if (_onlyToday) {
      return 'Today isn’t in here yet, because it isn’t over. You will see it '
          'here tomorrow.';
    }
    if (all.count == 0) return 'Try a longer time, or another number.';
    if (metric.isReading) return _readingDetail;
    if (!longEnough) return _tooShort;
    if (!enoughToCompare) {
      return 'There are too few days yet to say whether it is changing. The '
          'start and the end of this time each need $needed.';
    }
    if (cannotTell && !hasChanged) {
      return '$daysText. On the other days it could be either. So this can’t '
          'say whether it is changing.';
    }
    if (_daysDoubtful && !hasChanged) return '$daysText. $doubt';
    if (_onlyDaysCompared && !hasChanged) {
      return '$daysText. That is about as often. There are too few of those '
          'days to compare the averages.';
    }
    if (!hasChanged) {
      return '${daysText == null ? '' : '$daysText. '}$_sameAverages';
    }
    return [
      if (averageChanged)
        'This compares the average of the first $part days with the last '
            '$part. The gap is bigger than your usual ups and downs.',
      if (_daysDoubtful) '$daysText. $doubt',
      if (daysChanged) ...[
        '$daysText.',
        if (!averageChanged)
          'That is more than your usual ups and downs.'
              '${metric.isYesNo
                  ? ''
                  : hasAverages
                  ? ' The average $_onDaysDone shows no clear change.'
                  : ' There are too few of those days to compare the averages.'}',
      ],
    ].join(' ');
  }

  /// "Average 7 h 2 min, from 26 of 28 days".
  String get averageText {
    if (all.count == 0) return '';
    if (metric.isYesNo) {
      final yes = values.where((v) => v == 1).length;
      // Out of the days with an answer, it would always be all of them.
      if (yes == all.count) return 'Yes on $yes of ${days.length} days';
      return all.count == 1
          ? 'No on the one day you answered'
          : 'Yes on $yes of the ${all.count} days you answered';
    }
    final average = 'Average ${metric.format(this.average!)}';
    return _did == null
        ? '$average, from ${all.count} of ${days.length} days'
        : '$average $_onDaysDone (${all.count} of ${days.length})';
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
  ) => of([
    for (final d in days)
      if (d.day.compareTo(day) < 0 && day.daysSince(d.day) <= lookBack)
        ?d.health[metric],
  ]);

  /// From the values of four weeks, or null with fewer than [minimumDays].
  static NormalRange? of(Iterable<double> all) {
    final values = [...all]..sort();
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

/// Why the average of [m] goes without some of these [days] although they have a
/// value, or null when it doesn't.
String? whyLeftOut(Series m, Iterable<DailySummary> days) {
  if (m is! HealthTrend) return null;
  final odd = days.where((d) => d.leftOut.containsKey(m.metric)).toList();
  if (odd.isEmpty) return null;
  final nights = odd.where((d) => d.hasNight).length;
  String text(int n, String which, String why) =>
      '${countOf(n, 'day')} $which the night ${n == 1 ? 'is' : 'are'} left '
      'out, because $why.';
  return [
    if (odd.length > nights)
      text(
        odd.length - nights,
        'without',
        'waking hours alone can’t be compared with a whole day',
      ),
    if (nights > 0)
      text(nights, 'with', 'the other days only have waking hours'),
  ].join(' ');
}
