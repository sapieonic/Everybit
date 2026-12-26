import 'health.dart';
import 'summary.dart';

/// "7 h 14 min", "45 min".
String formatMinutes(double minutes) {
  final m = minutes.round();
  if (m.abs() < 60) return '$m min';
  final rest = m.remainder(60).abs();
  return rest == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h $rest min';
}

/// The name of a daily number where it stands by itself.
String healthLabel(DayMetric m) => switch (m) {
  DayMetric.asleepMinutes => 'Time asleep',
  DayMetric.inBedMinutes => 'Time in bed',
  _ => m.label,
};

/// A daily number as people read it, no more exact than it really is.
String formatMetric(DayMetric m, double v) => switch (m) {
  DayMetric.exerciseMinutes ||
  DayMetric.asleepMinutes ||
  DayMetric.inBedMinutes ||
  DayMetric.deepMinutes ||
  DayMetric.remMinutes ||
  DayMetric.lightMinutes ||
  DayMetric.awakeMinutes => formatMinutes(v),
  DayMetric.distance =>
    v.round() >= 1000
        ? '${formatNumber(_round(v / 1000, 1))} km'
        : '${v.round()} m',
  DayMetric.steps || DayMetric.floors => formatNumber(_round(v, 0)),
  DayMetric.calories ||
  DayMetric.averageHeartRate ||
  DayMetric.restingHeartRate ||
  DayMetric.variability => '${formatNumber(_round(v, 0))} ${m.unit}',
  DayMetric.breathing ||
  DayMetric.vo2max ||
  DayMetric.weight => '${formatNumber(_round(v, 1))} ${m.unit}',
  DayMetric.bodyFat => '${formatNumber(_round(v, 1))}%',
  // How far from usual, so the sign matters.
  DayMetric.skinTemperature =>
    '${_round(v, 1) > 0 ? '+' : ''}${formatNumber(_round(v, 1))} ${m.unit}',
};

/// The size of a gap between two values, without a sign: "38 min", "3 bpm".
String formatGap(DayMetric m, double gap) {
  final text = formatMetric(m, gap.abs());
  return text.startsWith('+') ? text.substring(1) : text;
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

double _round(double v, int decimals) {
  final r = double.parse(v.toStringAsFixed(decimals));
  return r == 0 ? 0 : r; // Never "-0".
}

/// An average of logged amounts, with one decimal at most.
double roundForReading(double v) => _round(v, v.abs() < 100 ? 1 : 0);

/// For a name in the middle of a sentence: "coffee", but still "B12", "REM
/// sleep" and "iPad".
String lowerFirst(String name) =>
    RegExp(r'^\p{Lu}\p{Ll}+(\s|$)', unicode: true).hasMatch(name)
    ? name[0].toLowerCase() + name.substring(1)
    : name;
