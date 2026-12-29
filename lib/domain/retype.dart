import '../data/database.dart';
import 'summary.dart';
import 'tracker_type.dart';
import 'units.dart';

// What happens to the values you already saved when their tracker gets another
// type or unit. The screen that asks and the code that saves both use this, so
// what you are shown is what you get.

/// A saved value, from an entry or a usual.
typedef SavedValue = ({double? number, String? words, String? note});

/// What [v] becomes when the tracker [from] is changed to [next], or null when it
/// can't be said that way. Amounts are multiplied by [factor]. Words that start
/// with an amount in a unit of the same kind as the new one are converted.
///
/// Nothing is dropped: what the new type has no room for goes to the note.
SavedValue? carryOver(
  Tracker from,
  Tracker next,
  SavedValue v, {
  double factor = 1,
}) {
  final to = next.type;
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
      switch (_leading(v.words!, next.unit)) {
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
    ? '${plainNumber(v.number!)} ${unitAfter(v.number!, t.unit ?? '')}'.trim()
    : formatValue(t, v.number, v.words);

/// The number that words such as "2 cups of tea" start with, in [unit] when
/// theirs can be converted, and whether there was nothing else to say.
(double?, bool) _leading(String words, String? unit) {
  final m = RegExp(
    // "1,500" and "1,00,000" are thousands, and "0,5" and "2,50" decimals.
    r'^([1-9]\d{0,2}(?:,\d{2,3})*,\d{3}(?:\.\d+)?|\d+(?:[.,]\d+)?)'
    r'(\s*)(\p{L}*)(.*)$',
    unicode: true,
    dotAll: true,
  ).firstMatch(words.trim());
  if (m == null) return (null, false);
  final (digits, space, word, rest) = (m[1]!, m[2]!, m[3]!, m[4]!);
  // "250ml" is an amount, "7up" and "1/2" are not.
  if (space.isEmpty && '$word$rest'.isNotEmpty && !isKnownUnit(word)) {
    return (null, false);
  }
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

/// An amount in another unit, without the tail that computers add, such as
/// 0.30000000000000004.
double convert(double amount, double factor) => factor == 1
    ? amount
    : double.parse((amount * factor).toStringAsPrecision(10));
