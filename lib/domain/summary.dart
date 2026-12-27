import 'package:intl/intl.dart';

import '../data/database.dart';
import 'tracker_type.dart';

/// One tracker's result for one day, worked out from that day's entries.
class DaySummary {
  DaySummary(this.tracker, List<Entry> dayEntries)
    : entries = dayEntries.where((e) => e.trackerId == tracker.id).toList()
        ..sort((a, b) => a.at.compareTo(b.at));

  final Tracker tracker;

  /// Oldest first.
  final List<Entry> entries;

  int get count => entries.length;
  bool get isEmpty => entries.isEmpty;

  /// Sum of an amount tracker.
  double get total => entries.fold(0, (sum, e) => sum + (e.number ?? 0));

  /// Average of a rating tracker, or null when nothing was logged.
  double? get average => isEmpty ? null : total / count;

  /// True if any yes was logged. Null when nothing was logged, because "not
  /// logged" and "no" are different things.
  bool? get anyYes => isEmpty ? null : entries.any((e) => e.number == 1);

  // A tiny margin stops 0.1 + 0.2 from counting as more than 0.3.
  static const _margin = 1e-6;

  /// How much is still needed to reach an "at least" goal. Null without one.
  double? get stillToGo {
    if (tracker.goalKind != GoalKind.atLeast) return null;
    final left = tracker.goalValue! - total;
    return left > _margin ? left : 0;
  }

  /// How far past an "at most" goal the day is. Null without one.
  double? get overBy {
    if (tracker.goalKind != GoalKind.atMost) return null;
    final over = total - tracker.goalValue!;
    return over > _margin ? over : 0;
  }

  /// The day's result as Today and the home screen show it: the number, and
  /// what follows it in smaller text.
  (String, String?) get value {
    switch (tracker.type) {
      case TrackerType.amount:
        var sum = total, goal = tracker.goalValue, unit = tracker.unit ?? '';
        if (unit.toLowerCase() == 'ml' && (goal ?? sum) >= 1000) {
          sum /= 1000;
          goal = goal == null ? null : goal / 1000;
          unit = 'L';
        }
        if (goal == null) {
          return isEmpty
              ? ('–', null)
              : (formatNumber(sum), unitFor(sum, unit));
        }
        final word = tracker.goalKind == GoalKind.atMost ? 'of at most' : 'of';
        return (
          formatNumber(sum),
          '$word ${formatNumber(goal)} ${unitFor(goal, unit)}'.trimRight(),
        );
      case TrackerType.yesNo:
        return (anyYes == null ? '–' : (anyYes! ? 'Yes' : 'No'), null);
      case TrackerType.rating:
        return isEmpty
            ? ('–', null)
            : (average!.toStringAsFixed(count == 1 ? 0 : 1), 'of 5');
      case TrackerType.words:
        return isEmpty ? ('–', null) : ('$count', 'logged');
    }
  }
}

final _number = NumberFormat('#,##0.##', 'en');

String formatNumber(double v, [int decimals = 2]) => decimals == 2
    ? _number.format(v)
    : NumberFormat('#,##0.${'#' * decimals}', 'en').format(v);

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

/// The unit as it is said with [v]: "1 cup", "2 cups", whichever was typed.
String unitFor(double v, String unit) {
  final low = unit.toLowerCase();
  final many = v == 0 || v > 1;
  for (final MapEntry(key: one, value: more) in _countable.entries) {
    if (low == (many ? one : more)) {
      final right = many ? more : one;
      return unit[0] + right.substring(1);
    }
  }
  return unit;
}

/// "250 ml", "1.5 L", "2 cups". Millilitres turn into litres from 1,000 up.
String formatAmount(double v, String? unit, [int decimals = 2]) {
  final u = unit?.trim() ?? '';
  if (u.toLowerCase() == 'ml' && v >= 1000) {
    return '${formatNumber(v / 1000, decimals)} L';
  }
  final number = formatNumber(v, decimals);
  return u.isEmpty ? number : '$number ${unitFor(v, u)}';
}

/// A value as people read it, for lists and messages.
String formatValue(Tracker t, double? number, String? words) =>
    switch (t.type) {
      TrackerType.amount => formatAmount(number ?? 0, t.unit),
      TrackerType.yesNo => number == 1 ? 'Yes' : 'No',
      TrackerType.rating => '${formatNumber(number ?? 0)} of 5',
      TrackerType.words => words ?? '',
    };

/// Reads what someone typed, such as "250", "1.5", ".5" or "2.", accepting a
/// comma as the decimal point. "1,500" is refused rather than guessed at.
double? parseNumber(String text) {
  final t = text.trim();
  if (!RegExp(r'^(\d+([.,]\d{0,2})?|[.,]\d{1,2})$').hasMatch(t)) return null;
  return double.tryParse(t.replaceAll(',', '.'));
}

/// The line at the top of Today.
String headline(
  List<DaySummary> summaries,
  int entryCount, {
  bool today = true,
}) {
  final togo = [
    for (final s in summaries)
      if ((s.stillToGo ?? 0) > 0)
        '${formatAmount(s.stillToGo!, s.tracker.unit)} of ${s.tracker.name.toLowerCase()}',
  ];
  if (today && togo.isNotEmpty) return '${togo.take(2).join(' and ')} to go';
  if (entryCount == 0) {
    return today ? 'Nothing logged yet today' : 'Nothing logged this day';
  }
  final things = entryCount == 1
      ? '1 thing logged'
      : '$entryCount things logged';
  return today ? '$things today' : things;
}
