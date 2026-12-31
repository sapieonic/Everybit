// What the app knows about units. You can type any unit you like, and most mean
// nothing to it. The ones it knows are looked up by their plain form, so that
// "kg" and "Kilograms" are treated alike everywhere.

/// Whether two units are the same thing written another way, such as "cup" and
/// "Cups".
bool sameUnit(String? a, String? b) => plainUnit(a) == plainUnit(b);

/// One way to write a unit, whichever way it was typed: "kg" for "Kilograms".
String plainUnit(String? unit) {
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
  'cm': {
    'cm', 'cms', 'centimetre', 'centimetres', 'centimeter', 'centimeters', //
  },
  'in': {'in', 'inch', 'inches'},
  'km': {'km', 'kms', 'kilometre', 'kilometres', 'kilometer', 'kilometers'},
  'st': {'st', 'stone', 'stones'},
  '%': {'%', 'percent', 'per cent'},
  '°c': {'°c', 'celsius'},
  '°f': {'°f', 'fahrenheit'},
};

/// Whether [word] is a measure and not just any word.
bool isKnownUnit(String word) =>
    _spellings.values.any((s) => s.contains(word.toLowerCase()));

/// Whether a unit says nothing, such as the "1" of an amount that ended up in
/// the field for the unit.
bool isOnlyNumber(String unit) =>
    RegExp(r'^[\p{N}\s.,/+-]+$', unicode: true).hasMatch(unit);

/// The number and the unit in "250 ml", for when both were typed where only the
/// unit belongs. The amount is null when it can't be read for certain, as in
/// "1/2 cup" or "1,500 ml". Null for a unit without a number.
({double? amount, String unit})? splitUnit(String? unit) {
  final m = RegExp(
    r'^([.,+-]*\p{N}[\p{N}\s.,/+-]*?)(\s*)([\p{L}°%].*)$',
    unicode: true,
  ).firstMatch((unit ?? '').trim());
  if (m == null) return null;
  final (number, space, word) = (m[1]!, m[2]!, m[3]!);
  // "250ml" is an amount, "7up" is a name.
  if (space.isEmpty &&
      !isKnownUnit(word) &&
      !isCounted(word) &&
      !isReading(word)) {
    return null;
  }
  final plain =
      RegExp(r'^\d{1,9}([.,]\d{1,2})?$').hasMatch(number) &&
      !word.contains(RegExp(r'\d'));
  final amount = plain ? double.parse(number.replaceAll(',', '.')) : 0.0;
  return (amount: amount == 0 ? null : amount, unit: word);
}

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
  // Up to 0.3.2 you could save "250 ml" as a unit. One of those is 250 ml.
  if (splitUnit(from) case (amount: final n?, :final unit)) {
    final rest = sameUnit(unit, to) ? 1.0 : knownFactor(unit, to);
    return rest == null ? null : n * rest;
  }
  final (a, b) = (plainUnit(from), plainUnit(to));
  for (final kind in _kinds) {
    if (kind[a] case final x?) {
      if (kind[b] case final y?) return x / y;
    }
  }
  return null;
}

/// Whether a unit is a small measure, of which others hold many.
bool isSmallUnit(String? unit) =>
    const {'ml', 'mcg', 'mg', 'g', 's', 'min', 'm'}.contains(plainUnit(unit));

/// Whether [unit] is millilitres.
bool isMl(String? unit) => plainUnit(unit) == 'ml';

/// Whether amounts in [unit] are shown in litres, when [largest] is the largest
/// of those that stand next to each other.
bool inLitres(String? unit, double largest) => isMl(unit) && largest >= 1000;

/// Things you count, one and many. Other units, such as ml, never change.
const _countable = {
  'bottle': 'bottles',
  'bowl': 'bowls',
  'can': 'cans',
  'cigarette': 'cigarettes',
  'cup': 'cups',
  'drink': 'drinks',
  'egg': 'eggs',
  'glass': 'glasses',
  'mug': 'mugs',
  'page': 'pages',
  'piece': 'pieces',
  'plate': 'plates',
  'portion': 'portions',
  'serving': 'servings',
  'slice': 'slices',
  'spoon': 'spoons',
  'step': 'steps',
  'tablet': 'tablets',
  'time': 'times',
};

/// Whether [unit] is for things you count, so that a total makes sense. One of
/// kilograms, say, would not.
bool isCounted(String? unit) {
  final low = unit?.trim().toLowerCase();
  return _countable.containsKey(low) || _countable.containsValue(low);
}

/// In their plain form.
const _readings = {
  'kg', 'lb', 'st', 'cm', 'in', '°c', '°f', 'c', 'f', 'bpm', //
  'mmhg', '%', 'mg/dl', 'mmol/l', 'bmi',
};

/// Whether [unit] measures how something is at that moment, such as your
/// weight, rather than how much of it there was.
bool isReading(String? unit) => _readings.contains(plainUnit(unit));

/// The unit as it is said with [v]: "1 cup", "2 cups", whichever was typed.
String unitFor(double v, String unit) {
  final low = unit.toLowerCase();
  // As it is shown: 1.004 is "1 cup", and 0.004 is "0.004 cup".
  final many = v == 0 || double.parse(v.toStringAsFixed(2)) > 1;
  for (final MapEntry(key: one, value: more) in _countable.entries) {
    if (low == (many ? one : more)) {
      final right = many ? more : one;
      return unit[0] + right.substring(1);
    }
  }
  return unit;
}
