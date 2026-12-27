import 'dart:convert';

/// What Everybit reads from Health Connect. The [code] is stored in the
/// database, so never change an existing one.
enum HealthKind {
  steps('steps', 'Steps'),
  distance('distance', 'Distance'),
  floors('floors', 'Floors'),
  calories('calories', 'Calories'),
  exercise('exercise', 'Exercise'),
  sleep('sleep', 'Sleep'),
  heartRate('heart_rate', 'Heart rate'),
  restingHeartRate('resting_heart_rate', 'Resting heart rate'),
  variability('variability', 'Heart rate variability'),
  breathing('breathing', 'Breathing rate'),
  skinTemperature('skin_temperature', 'Skin temperature'),
  vo2max('vo2max', 'VO2 max'),
  weight('weight', 'Weight'),
  bodyFat('body_fat', 'Body fat');

  const HealthKind(this.code, this.label);
  final String code;
  final String label;

  static HealthKind fromCode(String code) => values.firstWhere(
    (k) => k.code == code,
    orElse: () => throw FormatException('Unknown health kind', code),
  );
}

/// One simple number for one day, worked out from many readings. The [code]
/// is stored in the database, so never change an existing one.
enum DayMetric {
  steps('steps', 'Steps', ''),
  distance('distance', 'Distance', 'm'),
  floors('floors', 'Floors', ''),
  calories('calories', 'Calories', 'kcal'),
  exerciseMinutes('exercise_minutes', 'Exercise', 'min'),
  asleepMinutes('asleep_minutes', 'Asleep', 'min'),
  inBedMinutes('in_bed_minutes', 'In bed', 'min'),
  deepMinutes('deep_minutes', 'Deep sleep', 'min'),
  remMinutes('rem_minutes', 'REM sleep', 'min'),
  lightMinutes('light_minutes', 'Light sleep', 'min'),
  awakeMinutes('awake_minutes', 'Awake in the night', 'min'),
  averageHeartRate('average_heart_rate', 'Average heart rate', 'bpm'),
  restingHeartRate('resting_heart_rate', 'Resting heart rate', 'bpm'),
  variability('variability', 'Heart rate variability', 'ms'),
  breathing('breathing', 'Breathing rate', '/min'),
  skinTemperature('skin_temperature', 'Skin temperature change', '°C'),
  vo2max('vo2max', 'VO2 max', 'ml/kg/min'),
  weight('weight', 'Weight', 'kg'),
  bodyFat('body_fat', 'Body fat', '%');

  const DayMetric(this.code, this.label, this.unit);
  final String code;
  final String label;
  final String unit;

  static DayMetric fromCode(String code) => values.firstWhere(
    (m) => m.code == code,
    orElse: () => throw FormatException('Unknown day metric', code),
  );
}

enum SleepStage {
  awake('awake', 'Awake'),
  rem('rem', 'REM'),
  light('light', 'Light'),
  deep('deep', 'Deep'),

  /// Asleep, but the source did not say how deeply.
  asleep('asleep', 'Asleep');

  const SleepStage(this.code, this.label);
  final String code;
  final String label;
  bool get isAsleep => this != awake;

  static SleepStage fromCode(String code) => values.firstWhere(
    (s) => s.code == code,
    orElse: () => throw FormatException('Unknown sleep stage', code),
  );
}

// A Health Connect record can hold many values: a heart rate record has many
// samples, and a night has many stages. They are kept together as one row, so
// that an edited or deleted record replaces or removes all of its values.

/// The samples of one heart rate record.
class HeartDetail {
  const HeartDetail(this.samples);

  factory HeartDetail.decode(String json) => HeartDetail([
    for (final s in (jsonDecode(json) as Map)['samples'] as List)
      (second: (s as List)[0] as int, bpm: (s[1] as num).toDouble()),
  ]);

  /// Seconds after the record starts, oldest first.
  final List<({int second, double bpm})> samples;

  String encode() => jsonEncode({
    'samples': [
      for (final s in samples) [s.second, s.bpm],
    ],
  });
}

/// The stages of one sleep record.
class SleepDetail {
  const SleepDetail(this.stages);

  factory SleepDetail.decode(String json) => SleepDetail([
    for (final s in (jsonDecode(json) as Map)['stages'] as List)
      (
        stage: SleepStage.fromCode((s as List)[0] as String),
        from: s[1] as int,
        to: s[2] as int,
      ),
  ]);

  /// Start and end in seconds after the record starts, oldest first.
  final List<({SleepStage stage, int from, int to})> stages;

  String encode() => jsonEncode({
    'stages': [
      for (final s in stages) [s.stage.code, s.from, s.to],
    ],
  });
}

/// One workout. [type] is Health Connect's name for it, such as `WALKING`.
class ExerciseDetail {
  const ExerciseDetail({required this.type, this.metres, this.calories});

  factory ExerciseDetail.decode(String json) {
    final m = jsonDecode(json) as Map;
    return ExerciseDetail(
      type: m['type'] as String,
      metres: (m['metres'] as num?)?.toDouble(),
      calories: (m['calories'] as num?)?.toDouble(),
    );
  }

  final String type;
  final double? metres;
  final double? calories;

  String encode() =>
      jsonEncode({'type': type, 'metres': metres, 'calories': calories});
}
