import '../data/health_sync.dart';
import '../domain/health.dart';
import 'tracker_icon.dart';

/// The kinds in the groups shown when you choose what to connect.
const kindGroups = {
  'Moving': [
    HealthKind.steps,
    HealthKind.distance,
    HealthKind.floors,
    HealthKind.exercise,
    HealthKind.calories,
  ],
  'Sleep and recovery': [
    HealthKind.sleep,
    HealthKind.variability,
    HealthKind.breathing,
    HealthKind.skinTemperature,
  ],
  'Heart': [
    HealthKind.heartRate,
    HealthKind.restingHeartRate,
    HealthKind.vo2max,
  ],
  'Body': [HealthKind.weight, HealthKind.bodyFat],
};

/// The icon and the colour of a kind of data, the same on every screen.
Glyph glyphOfKind(HealthKind kind) => switch (kind) {
  HealthKind.steps || HealthKind.distance => Glyph.walk,
  HealthKind.floors => Glyph.stairs,
  HealthKind.calories => Glyph.energy,
  HealthKind.exercise || HealthKind.vo2max => Glyph.run,
  HealthKind.sleep => Glyph.sleep,
  HealthKind.heartRate ||
  HealthKind.restingHeartRate ||
  HealthKind.variability => Glyph.heart,
  HealthKind.breathing => Glyph.breath,
  HealthKind.skinTemperature => Glyph.temperature,
  HealthKind.weight || HealthKind.bodyFat => Glyph.weight,
};

/// The same for the number of a day.
Glyph glyphOfMetric(DayMetric metric) => glyphOfKind(switch (metric) {
  DayMetric.steps => HealthKind.steps,
  DayMetric.distance => HealthKind.distance,
  DayMetric.floors => HealthKind.floors,
  DayMetric.calories => HealthKind.calories,
  DayMetric.exerciseMinutes => HealthKind.exercise,
  DayMetric.asleepMinutes ||
  DayMetric.inBedMinutes ||
  DayMetric.deepMinutes ||
  DayMetric.remMinutes ||
  DayMetric.lightMinutes ||
  DayMetric.awakeMinutes => HealthKind.sleep,
  DayMetric.averageHeartRate => HealthKind.heartRate,
  DayMetric.restingHeartRate => HealthKind.restingHeartRate,
  DayMetric.variability => HealthKind.variability,
  DayMetric.breathing => HealthKind.breathing,
  DayMetric.skinTemperature => HealthKind.skinTemperature,
  DayMetric.vo2max => HealthKind.vo2max,
  DayMetric.weight => HealthKind.weight,
  DayMetric.bodyFat => HealthKind.bodyFat,
});

/// What exactly is read, in a few words.
String whatIsRead(HealthKind kind) => switch (kind) {
  HealthKind.steps => 'How many you take, and when',
  HealthKind.distance => 'How far you walk, run or ride',
  HealthKind.floors => 'How many you climb',
  HealthKind.exercise => 'Your workouts, how long and how far',
  HealthKind.calories => 'All the energy you use in a day',
  HealthKind.sleep => 'When you sleep, and the stages of each night',
  HealthKind.variability =>
    'How much the time between heartbeats varies at night',
  HealthKind.breathing => 'Breaths per minute while you sleep',
  HealthKind.skinTemperature => 'How far from your usual it is at night',
  HealthKind.heartRate => 'Your pulse through the day and night',
  HealthKind.restingHeartRate => 'Your pulse when you are at rest',
  HealthKind.vo2max => 'A measure of how fit you are',
  HealthKind.weight => 'From a scale, or typed in',
  HealthKind.bodyFat => 'From a scale, or typed in',
};

/// Names the [kinds] that could not be read while the others could.
String failedWords(Set<HealthKind> kinds) {
  final names = [
    for (final group in kindGroups.values)
      for (final k in group)
        if (kinds.contains(k)) k.label,
  ];
  return 'Could not read everything for: ${names.join(', ')}. The rest is up '
      'to date, and nothing saved is lost. Everybit tries again at the next '
      'sync.';
}

/// What happened, and what to do next.
String problemWords(HealthProblem problem) => switch (problem) {
  HealthProblem.missing =>
    'This phone doesn’t have Health Connect right now, so no new Fitbit data '
        'can come in. Your saved numbers are still here.',
  HealthProblem.needsInstall =>
    'The Health Connect app needs an update before new Fitbit data can come '
        'in. Your saved numbers are still here.',
  HealthProblem.noAccess =>
    'Everybit isn’t allowed to read any Fitbit data at the moment. Your saved '
        'numbers are still here.',
  HealthProblem.tooMany =>
    'Health Connect asked for a break after many requests. Nothing is lost. '
        'Try again in about 15 minutes.',
  HealthProblem.interrupted =>
    'The last sync didn’t finish. Nothing is lost. It carries on the next '
        'time you open Everybit, or when you tap Sync now.',
  HealthProblem.failed =>
    'Some Fitbit data could not be read. Nothing is lost. Tap Sync now to try '
        'again.',
};

/// The same for a change to the data of another app. Unlike a sync, it never
/// carries on by itself.
String switchProblemWords(HealthProblem problem) => switch (problem) {
  HealthProblem.interrupted =>
    'The change didn’t finish, so nothing was changed. Keep Everybit open, and '
        'tap Use this app again.',
  HealthProblem.tooMany =>
    'Nothing was changed. Health Connect asked for a break after many '
        'requests. Try again in about 15 minutes.',
  HealthProblem.failed =>
    'Nothing was changed. The data of that app could not be read. Please try '
        'again.',
  _ => 'Nothing was changed. ${problemWords(problem)}',
};
