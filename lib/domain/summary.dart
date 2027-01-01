import 'dart:math';

import 'package:intl/intl.dart';

import '../data/database.dart';
import 'reading_names.dart';
import 'tracker_type.dart';
import 'units.dart';

/// Whether a day of [t] is its latest entry, as with your weight, rather than
/// all of them together.
bool showsLatest(Tracker t) =>
    t.type == TrackerType.amount &&
    (t.dayRule ?? suitedRule(name: t.name, unit: t.unit)) == DayRule.latest;

/// What suits an amount tracker until you choose. The unit decides. Without
/// one, the name does when it clearly is a reading, as "Pulse" is.
DayRule suitedRule({required String name, required String? unit}) {
  final u = unit?.trim() ?? '';
  final isLatest =
      isReading(u) ||
      (u.isEmpty || isOnlyNumber(u)) && (readingIn(name)?.isClear ?? false);
  return isLatest ? DayRule.latest : DayRule.sum;
}

/// One tracker's result for one day, worked out from that day's entries.
class DaySummary {
  DaySummary(this.tracker, List<Entry> dayEntries)
    : entries = dayEntries.where((e) => e.trackerId == tracker.id).toList()
        ..sort(
          (a, b) => switch (a.at.compareTo(b.at)) {
            // A time you pick has no seconds.
            0 => a.createdAt.compareTo(b.createdAt),
            final before => before,
          },
        );

  final Tracker tracker;

  /// Oldest first.
  final List<Entry> entries;

  int get count => entries.length;
  bool get isEmpty => entries.isEmpty;

  /// What an amount tracker comes to: the sum, or for readings the latest one,
  /// as two weighings don't add up.
  double get total => !showsLatest(tracker)
      ? _sum
      : isEmpty
      ? 0
      : entries.last.number ?? 0;

  double get _sum => entries.fold(0, (sum, e) => sum + (e.number ?? 0));

  /// Average of a rating tracker, or null when nothing was logged.
  double? get average => isEmpty ? null : _sum / count;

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
        // Nothing was drunk yet, but nobody weighs nothing.
        if (isEmpty && (goal == null || showsLatest(tracker))) {
          return ('–', null);
        }
        if (inLitres(unit, goal ?? sum)) {
          sum /= 1000;
          goal = goal == null ? null : goal / 1000;
          unit = 'L';
        }
        if (goal == null) return (formatNumber(sum), unitAfter(sum, unit));
        final word = tracker.goalKind == GoalKind.atMost ? 'of at most' : 'of';
        return (
          formatNumber(sum),
          '$word ${formatNumber(goal)} ${unitAfter(goal, unit)}'.trimRight(),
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

/// Below 0.01 it keeps two digits however many zeros come first, as 4 ml in
/// litres isn't 0. What is smaller still is only a computer's rounding.
String formatNumber(double v, [int decimals = 2]) {
  final size = v.abs();
  if (size >= 1e-9 && size < .01) {
    decimals = max(decimals, 1 - (log(size) / ln10).floor());
  }
  return decimals == 2
      ? _number.format(v)
      : NumberFormat('#,##0.${'#' * decimals}', 'en').format(v);
}

/// The unit as it goes after a number. A number of its own must not run into
/// it: "1 × 250 ml".
String unitAfter(double v, String unit) =>
    splitUnit(unit) == null ? unitFor(v, unit) : '× $unit';

/// "250 ml", "1.5 L", "2 cups". Millilitres turn into litres from 1,000 up.
String formatAmount(double v, String? unit, [int decimals = 2]) {
  final u = unit?.trim() ?? '';
  if (inLitres(u, v)) {
    return '${formatNumber(v / 1000, decimals)} L';
  }
  final number = formatNumber(v, decimals);
  return u.isEmpty ? number : '$number ${unitAfter(v, u)}';
}

/// A value as people read it, for lists and messages.
String formatValue(Tracker t, double? number, String? words) =>
    switch (t.type) {
      TrackerType.amount => formatAmount(number ?? 0, t.unit),
      TrackerType.yesNo => number == 1 ? 'Yes' : 'No',
      TrackerType.rating => '${formatNumber(number ?? 0)} of 5',
      TrackerType.words => words ?? '',
    };

/// A number exactly as it is, without thousands separators, so that it can be
/// typed over and read back.
String plainNumber(double v) {
  if (v == v.roundToDouble()) return v.toStringAsFixed(0);
  // Below a millionth, a computer writes "5e-7". No amount is below zero.
  return switch ('$v'.split('e-')) {
    [final digits, final zeros] =>
      '0.${'0' * (int.parse(zeros) - 1)}${digits.replaceAll('.', '')}',
    _ => '$v',
  };
}

/// Reads what someone typed, such as "250", "1.5", ".5" or "2.", accepting a
/// comma as the decimal point. "1,500" is refused rather than guessed at.
///
/// When the text is still [was], the number that the app filled in, that number
/// is kept exactly. One that was converted can have more decimals than you may
/// type.
double? parseNumber(String text, {double? was, int decimals = 2}) {
  final t = text.trim();
  if (was != null && t == plainNumber(was)) return was;
  final fits = RegExp(
    decimals == 0
        ? r'^\d+$'
        : '^(\\d+([.,]\\d{0,$decimals})?|[.,]\\d{1,$decimals})\$',
  );
  if (!fits.hasMatch(t)) return null;
  return double.tryParse(t.replaceAll(',', '.'));
}

/// The name in lists that go back in time. There can be a new tracker with the
/// name of a deleted one.
String nameInHistory(Tracker t) => t.hidden ? '${t.name} (deleted)' : t.name;
