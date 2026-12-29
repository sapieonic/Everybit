/// What a tracker records. The [code] is stored in the database and in
/// backups, so never change an existing one.
enum TrackerType {
  amount('amount', 'Amount', 'Such as 2 cups, 250 ml or 30 min'),
  yesNo('yes_no', 'Yes or no', 'Such as whether you ate out'),
  rating('rating', 'Rating 1 to 5', 'Such as your mood or energy'),
  words('words', 'Words', 'Such as what you had for lunch');

  const TrackerType(this.code, this.label, this.example);
  final String code;
  final String label;

  /// What it is good for, for the screen where you choose.
  final String example;

  static TrackerType fromCode(String code) => values.firstWhere(
    (t) => t.code == code,
    orElse: () => throw FormatException('Unknown tracker type', code),
  );
}

enum GoalKind {
  atLeast('at_least', 'At least'),
  atMost('at_most', 'At most');

  const GoalKind(this.code, this.label);
  final String code;
  final String label;

  static GoalKind fromCode(String code) => values.firstWhere(
    (g) => g.code == code,
    orElse: () => throw FormatException('Unknown goal', code),
  );
}

/// How the entries of one day make one number. Two glasses of water add up, two
/// weighings don't.
enum DayRule {
  sum('sum', 'Add up'),
  latest('latest', 'Latest counts');

  const DayRule(this.code, this.label);
  final String code;
  final String label;

  static DayRule fromCode(String code) => values.firstWhere(
    (d) => d.code == code,
    orElse: () => throw FormatException('Unknown day rule', code),
  );
}

/// The places in a form that something can be wrong with.
enum InputField {
  name,
  type,
  unit,
  usual,
  goal,

  /// The amount, rating, answer or words of an entry or a usual.
  value,
  usualName,
  dose,
  times,
  days,
  lastDay,
}

/// Explains why a value cannot be saved, in words fit for the screen.
class InvalidValue implements Exception {
  InvalidValue(this.message, {this.field});
  final String message;

  /// Where to show it. Null when it isn't about one field.
  final InputField? field;
  @override
  String toString() => message;
}

/// The one place that decides whether a value suits a tracker type. Used when
/// saving an entry and again when reading a backup.
void checkValue(TrackerType type, double? number, String? words) {
  Never bad(String m) => throw InvalidValue(m, field: InputField.value);
  if (type == TrackerType.words) {
    if (number != null) bad('This tracker records words, not a number.');
    if (words == null || words.trim().isEmpty) bad('Write a few words first.');
    return;
  }
  if (words != null) bad('This tracker does not record words.');
  if (number == null || !number.isFinite) {
    bad(switch (type) {
      TrackerType.yesNo => 'Choose yes or no.',
      TrackerType.rating => 'Choose a rating from 1 to 5.',
      _ => 'Enter an amount, such as 250 or 1.5.',
    });
  }
  switch (type) {
    case TrackerType.amount:
      if (number <= 0) bad('Enter an amount above zero.');
      if (number > 1e9) bad('That amount is too large.');
    case TrackerType.yesNo:
      if (number != 0 && number != 1) bad('Choose yes or no.');
    case TrackerType.rating:
      if (number < 1 || number > 5 || number != number.roundToDouble()) {
        bad('Choose a rating from 1 to 5.');
      }
    case TrackerType.words:
      break;
  }
}
