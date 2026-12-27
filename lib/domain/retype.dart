import '../data/database.dart';
import 'summary.dart';
import 'tracker_type.dart';

// What happens to the values you already saved when their tracker gets another
// type or unit. The screen that asks and the code that saves both use this, so
// what you are shown is what you get.

/// A saved value, from an entry or a usual.
typedef SavedValue = ({double? number, String? words, String? note});

/// What [v] becomes when [from] gets the type [to], or null when it can't be
/// said that way. Amounts are multiplied by [factor].
///
/// Nothing is dropped: what the new type has no room for goes to the note.
SavedValue? carryOver(
  Tracker from,
  TrackerType to,
  SavedValue v, {
  double factor = 1,
}) {
  final before = formatValue(from, v.number, v.words);
  SavedValue withNote(double number) => (
    number: number,
    words: null,
    note: v.note == null ? before : '$before · ${v.note}',
  );
  final SavedValue? after = switch ((from.type, to)) {
    (TrackerType.amount, TrackerType.amount) => (
      number: convert(v.number!, factor),
      words: null,
      note: v.note,
    ),
    (final a, final b) when a == b => v,
    (_, TrackerType.words) => (number: null, words: before, note: v.note),
    (TrackerType.words, TrackerType.yesNo) => withNote(1),
    (_, TrackerType.yesNo) => withNote(1),
    // "No" is not an amount: that needs a number above zero.
    (TrackerType.yesNo, TrackerType.amount) when v.number == 0 => null,
    (TrackerType.yesNo || TrackerType.rating, TrackerType.amount) => v,
    (TrackerType.words, TrackerType.amount || TrackerType.rating) =>
      switch (_leading(v.words!)) {
        // "2" is all there was to say.
        (final n, true) => (number: n, words: null, note: v.note),
        (final n, false) when to == TrackerType.amount => withNote(n ?? 1),
        _ => null,
      },
    (TrackerType.amount, TrackerType.rating) => v,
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

/// The number that words such as "2 cups of tea" start with, and whether there
/// was nothing else. Zero is no amount, so it counts as no number.
(double?, bool) _leading(String words) {
  final m = RegExp(r'^\s*(\d+(?:[.,]\d+)?)(?=\s|$)').firstMatch(words);
  final n = m == null ? null : double.parse(m[1]!.replaceAll(',', '.'));
  if (n == null || n == 0) return (null, false);
  return (n, words.trim() == m![1]);
}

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
  'mg': {'mg', 'milligram', 'milligrams'},
  'g': {'g', 'gm', 'gms', 'gram', 'grams'},
  'kg': {'kg', 'kgs', 'kilo', 'kilos', 'kilogram', 'kilograms'},
  's': {'s', 'sec', 'secs', 'second', 'seconds'},
  'min': {'min', 'mins', 'minute', 'minutes'},
  'h': {'h', 'hr', 'hrs', 'hour', 'hours'},
  'm': {'m', 'metre', 'metres', 'meter', 'meters'},
  'km': {'km', 'kms', 'kilometre', 'kilometres', 'kilometer', 'kilometers'},
};

/// Units of the same kind, each in terms of the smallest.
const _kinds = [
  {'ml': 1.0, 'l': 1000.0},
  {'mg': 1.0, 'g': 1000.0, 'kg': 1000000.0},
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
    const {'ml', 'mg', 'g', 's', 'min', 'm'}.contains(_plainUnit(unit));
