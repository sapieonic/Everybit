import '../data/database.dart';
import 'summary.dart';
import 'tracker_type.dart';

// What happens to the values you already saved when their tracker gets another
// type or unit. The screen that asks and the code that saves both use this, so
// what you are shown is what you get.

/// A saved value, from an entry or a usual.
typedef SavedValue = ({double? number, String? words, String? note});

/// What [v] becomes when [from] gets the type [to], or null when it can't be
/// said that way. Amounts are multiplied by [factor]. Words that start with an
/// amount in a unit of the same kind as [unit], the new one, are converted.
///
/// Nothing is dropped: what the new type has no room for goes to the note.
SavedValue? carryOver(
  Tracker from,
  TrackerType to,
  SavedValue v, {
  double factor = 1,
  String? unit,
}) {
  final before = _exactly(from, v);
  SavedValue as(double number) => (number: number, words: null, note: v.note);
  SavedValue withNote(double number) => (
    number: number,
    words: null,
    note: v.note == null ? before : '$before · ${v.note}',
  );
  final said = v.words?.trim().toLowerCase();
  final SavedValue? after = switch ((from.type, to)) {
    (TrackerType.amount, TrackerType.amount) => as(convert(v.number!, factor)),
    (final a, final b) when a == b => v,
    (_, TrackerType.words) => (number: null, words: before, note: v.note),
    (TrackerType.words, TrackerType.yesNo) => switch (said) {
      'yes' => as(1),
      'no' => as(0),
      _ => withNote(1),
    },
    (_, TrackerType.yesNo) => withNote(1),
    // "No" is not an amount: that needs a number above zero.
    (TrackerType.yesNo, TrackerType.amount) when v.number == 0 => null,
    (TrackerType.words, TrackerType.amount) when said == 'no' => null,
    (TrackerType.yesNo || TrackerType.rating, TrackerType.amount) => v,
    (TrackerType.words, TrackerType.amount || TrackerType.rating) =>
      switch (_leading(v.words!, unit)) {
        // Nor is nothing at all.
        (0, _) => null,
        // "2" is all there was to say.
        (final n?, true) => as(n),
        (final n, _) when to == TrackerType.amount => withNote(n ?? 1),
        _ => null,
      },
    (TrackerType.amount, TrackerType.rating) =>
      (from.unit ?? '').isEmpty ? v : withNote(v.number!),
    _ => null,
  };
  if (after == null) return null;
  try {
    checkValue(to, after.number, after.words);
  } on InvalidValue {
    return null;
  }
  return after;
}

/// A value in words, without rounding it or turning 1500 ml into 1.5 L, so that
/// it can still be read back.
String _exactly(Tracker t, SavedValue v) => t.type == TrackerType.amount
    ? '${plainNumber(v.number!)} ${unitFor(v.number!, t.unit ?? '')}'.trim()
    : formatValue(t, v.number, v.words);

/// The number that words such as "2 cups of tea" start with, in [unit] when
/// theirs can be converted, and whether there was nothing else to say.
(double?, bool) _leading(String words, String? unit) {
  final m = RegExp(
    // "1,500" and "1,00,000" are thousands, and "0,5" and "2,50" decimals.
    r'^([1-9]\d{0,2}(?:,\d{2,3})*,\d{3}(?:\.\d+)?|\d+(?:[.,]\d+)?)'
    r'\s*(\p{L}*)(.*)$',
    unicode: true,
    dotAll: true,
  ).firstMatch(words.trim());
  if (m == null) return (null, false);
  final (digits, word, rest) = (m[1]!, m[2]!, m[3]!);
  final glued =
      words.trim().length > digits.length &&
      !RegExp(r'^\s').hasMatch(words.trim().substring(digits.length));
  // "250ml" is an amount, "7up" and "1/2" are not.
  if (glued && !_isKnownUnit(word)) return (null, false);
  final grouped =
      RegExp(r',\d{3}(\D|$)').hasMatch(digits) && !digits.startsWith('0');
  final n = double.parse(
    grouped ? digits.replaceAll(',', '') : digits.replaceAll(',', '.'),
  );
  final isUnit = word.isNotEmpty && (unit ?? '').isNotEmpty;
  final factor = isUnit ? knownFactor(word, unit) : null;
  return (
    factor == null ? n : convert(n, factor),
    // Only a guess is what a comma means.
    !grouped &&
        rest.trim().isEmpty &&
        (word.isEmpty || isUnit && sameUnit(word, unit)),
  );
}

bool _isKnownUnit(String word) =>
    _spellings.values.any((s) => s.contains(word.toLowerCase()));

/// An amount in another unit, without the tail that computers add, such as
/// 0.30000000000000004.
double convert(double amount, double factor) => factor == 1
    ? amount
    : double.parse((amount * factor).toStringAsPrecision(10));

/// Whether two units are the same thing written another way, such as "cup" and
/// "Cups".
bool sameUnit(String? a, String? b) => _plainUnit(a) == _plainUnit(b);

String _plainUnit(String? unit) {
  final u = (unit ?? '').trim().toLowerCase();
  for (final MapEntry(:key, :value) in _spellings.entries) {
    if (value.contains(u)) return key;
  }
  if (u.length < 4) return u;
  for (final end in const ['sses', 'shes', 'ches']) {
    if (u.endsWith(end)) return u.substring(0, u.length - 2);
  }
  return u.endsWith('s') && !u.endsWith('ss')
      ? u.substring(0, u.length - 1)
      : u;
}

const _spellings = {
  'ml': {'ml', 'millilitre', 'millilitres', 'milliliter', 'milliliters'},
  'l': {'l', 'litre', 'litres', 'liter', 'liters', 'ltr', 'lt'},
  'mcg': {'mcg', 'µg', 'μg', 'ug', 'microgram', 'micrograms'},
  'mg': {'mg', 'milligram', 'milligrams'},
  'g': {'g', 'gm', 'gms', 'gram', 'grams'},
  'kg': {'kg', 'kgs', 'kilo', 'kilos', 'kilogram', 'kilograms'},
  'oz': {'oz', 'ounce', 'ounces'},
  'lb': {'lb', 'lbs', 'pound', 'pounds'},
  's': {'s', 'sec', 'secs', 'second', 'seconds'},
  'min': {'min', 'mins', 'minute', 'minutes'},
  'h': {'h', 'hr', 'hrs', 'hour', 'hours'},
  'm': {'m', 'metre', 'metres', 'meter', 'meters'},
  'km': {'km', 'kms', 'kilometre', 'kilometres', 'kilometer', 'kilometers'},
};

/// Units of the same kind, each in terms of the smallest.
const _kinds = [
  {'ml': 1.0, 'l': 1000.0},
  {
    'mcg': 1.0,
    'mg': 1000.0,
    'g': 1000000.0,
    'kg': 1000000000.0,
    'oz': 28349523.125,
    'lb': 453592370.0,
  },
  {'s': 1.0, 'min': 60.0, 'h': 3600.0},
  {'m': 1.0, 'km': 1000.0},
];

/// What to multiply by to get from one unit to another, when that is the same
/// for everyone. A cup is not: only you know yours.
double? knownFactor(String? from, String? to) {
  final (a, b) = (_plainUnit(from), _plainUnit(to));
  for (final kind in _kinds) {
    if (kind[a] case final x?) {
      if (kind[b] case final y?) return x / y;
    }
  }
  return null;
}

/// Whether a unit is a small measure, of which others hold many.
bool isSmallUnit(String? unit) =>
    const {'ml', 'mcg', 'mg', 'g', 's', 'min', 'm'}.contains(_plainUnit(unit));
