import 'dart:math';

import 'health.dart';
import 'summary.dart';

/// "7 h 14 min", "45 min".
String formatMinutes(double minutes) {
  final m = minutes.round();
  if (m.abs() < 60) return '$m min';
  final rest = m.remainder(60).abs();
  return rest == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h $rest min';
}

/// [healthLabel] inside a sentence: "your time awake".
String healthNoun(DayMetric m) => switch (m) {
  DayMetric.awakeMinutes => 'time awake',
  _ => lowerFirst(healthLabel(m)),
};

/// The name of a daily number where it stands by itself.
String healthLabel(DayMetric m) => switch (m) {
  DayMetric.asleepMinutes => 'Time asleep',
  DayMetric.inBedMinutes => 'Time in bed',
  _ => m.label,
};

/// How many decimals [values] need, so that each can be told apart from the
/// others and from 0. Never fewer than [from], never more than needed, and
/// never more than [most]. Below 0 it rounds to tens or hundreds.
int decimalsFor(Iterable<double> values, {required int from, int most = 6}) {
  // Two sums of the same numbers can differ a hair inside a computer.
  bool same(double a, double b) =>
      (a - b).abs() <= 1e-9 * max(a.abs(), b.abs());
  for (var d = from; d < most; d++) {
    if (values.every(
      (a) =>
          (a == 0 || roundTo(a, d) != 0) &&
          values.every((b) => same(a, b) || roundTo(a, d) != roundTo(b, d)),
    )) {
      return d;
    }
  }
  return most;
}

double roundTo(double v, int decimals) {
  final step = pow(10, -decimals);
  final r = decimals < 0
      ? (v / step).roundToDouble() * step
      : double.parse(v.toStringAsFixed(decimals));
  return r == 0 ? 0 : r; // Never "-0".
}

/// A daily number as people read it, no more exact than it really is. Next to
/// [beside], both are rounded alike.
String formatMetric(DayMetric m, double v, [double? beside]) =>
    _write(m, shownValue(m, v, beside));

/// The value that [formatMetric] shows, as a number.
double shownValue(DayMetric m, double v, [double? beside]) {
  final both = [v, ?beside];
  return roundTo(v, switch (m) {
    // Shown as "5.2 km" from 1,000 metres up.
    DayMetric.distance => decimalsFor(
      both,
      from: both.any((v) => v >= 999.5) ? -2 : 0,
      most: 0,
    ),
    // A few a day, so an average of 0.4 isn't "0 floors".
    DayMetric.floors => decimalsFor(both, from: 0, most: 2),
    DayMetric.breathing ||
    DayMetric.vo2max ||
    DayMetric.weight ||
    DayMetric.bodyFat ||
    DayMetric.skinTemperature => 1,
    _ => 0,
  });
}

/// Writes a number that is rounded already.
String _write(DayMetric m, double v) => switch (m) {
  DayMetric.exerciseMinutes ||
  DayMetric.asleepMinutes ||
  DayMetric.inBedMinutes ||
  DayMetric.deepMinutes ||
  DayMetric.remMinutes ||
  DayMetric.lightMinutes ||
  DayMetric.awakeMinutes => formatMinutes(v),
  DayMetric.distance =>
    v >= 1000 ? '${formatNumber(v / 1000, 3)} km' : '${v.round()} m',
  DayMetric.steps || DayMetric.floors => formatNumber(v),
  DayMetric.bodyFat => '${formatNumber(v)}%',
  // How far from usual, so the sign matters.
  DayMetric.skinTemperature =>
    '${v > 0 ? '+' : ''}${formatNumber(v)} ${m.unit}',
  _ => '${formatNumber(v)} ${m.unit}',
};

/// How far [to] is above [from], going by the values on screen. Worked out from
/// the exact values, "7.2" next to "7.1" could be a gap of 0.
double shownGap(DayMetric m, double from, double to) =>
    roundTo(shownValue(m, to, from) - shownValue(m, from, to), 3);

/// The size of a [shownGap], without a sign: "38 min", "3 bpm".
String formatGap(DayMetric m, double gap) {
  final text = _write(m, gap.abs());
  return text.startsWith('+') ? text.substring(1) : text;
}

/// "3 bpm lower", "38 min longer", or null when both look the same.
String? describeGap(DayMetric m, double from, double to) {
  final gap = shownGap(m, from, to);
  if (gap == 0) return null;
  final word = m.unit == 'min'
      ? (gap > 0 ? 'longer' : 'shorter')
      : (gap > 0 ? 'higher' : 'lower');
  return '${formatGap(m, gap)} $word';
}

/// True for numbers that keep growing until midnight. The current day has only
/// part of them, so it can't be compared with whole days.
bool growsUntilMidnight(DayMetric m) => switch (m) {
  DayMetric.steps ||
  DayMetric.distance ||
  DayMetric.floors ||
  DayMetric.calories ||
  DayMetric.exerciseMinutes ||
  DayMetric.averageHeartRate => true,
  _ => false,
};

/// How many decimals an average of logged amounts gets: one, unless it is
/// large or small, or [values] need more to be told apart.
int decimalsForAmounts(Iterable<double> values, {bool inLitres = false}) {
  final top = values.fold(0.0, (top, v) => max(top, v.abs()));
  return decimalsFor(
    values,
    from: inLitres
        ? -1 // Steps of 10 ml: "1.25 L".
        : top >= 100
        ? 0
        : top >= 1
        ? 1
        : 2,
  );
}

/// For a name in the middle of a sentence: "coffee", but still "B12", "REM
/// sleep" and "iPad".
String lowerFirst(String name) =>
    RegExp(r'^\p{Lu}\p{Ll}+(\s|$)', unicode: true).hasMatch(name)
    ? name[0].toLowerCase() + name.substring(1)
    : name;

String capital(String s) => s[0].toUpperCase() + s.substring(1);

/// "1 day", "2 days".
String countOf(int n, String thing) => n == 1 ? '1 $thing' : '$n ${thing}s';
