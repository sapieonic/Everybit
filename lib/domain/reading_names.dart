// Names that say a tracker holds readings: how something is at that moment,
// such as your weight. The unit says so too, but it can be left empty.

/// What a name says about readings. [units] are the usual ones, first the one
/// most people use. [isClear] is false when there is more to the name, as with
/// "Weight training", so that only you can tell.
typedef ReadingName = ({List<String> units, bool isClear});

/// The longer of two names that begin alike comes first.
const _names = <(List<String>, List<String>)>[
  (['blood pressure', 'bp'], ['mmHg']),
  (['blood sugar', 'blood glucose', 'glucose'], ['mg/dL', 'mmol/L']),
  (['sugar level', 'fasting sugar', 'random sugar'], ['mg/dL', 'mmol/L']),
  (['cholesterol'], ['mg/dL', 'mmol/L']),
  (['heart rate', 'pulse'], ['bpm']),
  (['oxygen level', 'oxygen saturation', 'spo2'], ['%']),
  (['body fat', 'hba1c'], ['%']),
  (['temperature', 'temp'], ['°C', '°F']),
  (['weight', 'bodyweight'], ['kg', 'lb']),
  (['waist', 'height'], ['cm', 'in']),
  (['bmi'], []),
];

/// Words that only say which reading it is, how or when it was taken.
const _aside = {
  'my', 'the', 'body', 'daily', 'weekly', 'monthly', 'current', 'average', //
  'morning', 'afternoon', 'evening', 'night', 'bedtime', 'am', 'pm',
  'before', 'after', 'at', 'in', 'on', 'bed', 'sleep', 'waking', 'up',
  'breakfast', 'lunch', 'dinner', 'meal', 'meals', 'food', 'eating',
  'fasting', 'resting', 'random', 'level', 'levels', 'reading', 'readings',
  'left', 'right', 'arm', ..._halves,
  // The unit, as in "Weight (kg)".
  'kg', 'kgs', 'lb', 'lbs', 'cm', 'c', 'f', 'celsius', 'fahrenheit', 'bpm',
  'mmhg', 'mg', 'dl', 'mmol', 'l',
};

/// The two numbers of a blood pressure.
const _halves = {'upper', 'lower', 'top', 'bottom', 'systolic', 'diastolic'};

String _wordsOf(String name) {
  final words = name
      .toLowerCase()
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.isNotEmpty);
  return ' ${words.join(' ')} ';
}

/// Asked again for every day of a chart, so the answers are kept.
final _found = <String, ReadingName?>{};

/// The reading that [name] is about, or null. Whole words only: "weights" are
/// for lifting, and "pulses" for eating.
ReadingName? readingIn(String name) => _found.putIfAbsent(name, () {
  final words = _wordsOf(name);
  for (final (names, units) in _names) {
    for (final n in names) {
      if (!words.contains(' $n ')) continue;
      final rest = words.replaceFirst(' $n ', ' ').trim().split(' ');
      return (
        units: units,
        isClear: rest.every((w) => w.isEmpty || _aside.contains(w)),
      );
    }
  }
  return null;
});

/// Whether [name] stands for a blood pressure as a whole, which is two numbers
/// and so doesn't fit in one tracker.
bool isBloodPressure(String name) {
  final reading = readingIn(name);
  return reading != null &&
      reading.isClear &&
      reading.units.contains('mmHg') &&
      !_wordsOf(name).split(' ').any(_halves.contains);
}
