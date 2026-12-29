import 'dart:math';

/// The value of one day. [day] is only a count of days, to tell how far apart
/// two of them are.
typedef DayValue = ({int day, double value});

/// A day in a comparison. [weight] is what it adds to the gap: above zero on
/// one side, below zero on the other. Days in the same [group] are expected to
/// be alike.
typedef WeighedDay = ({int day, double value, double weight, int group});

/// A gap between two sets of days, and how far chance alone could move it.
///
/// Two sets of days never have exactly the same average. The question is
/// whether the gap is bigger than your usual ups and downs would make it. The
/// more the days vary, and the fewer there are, the bigger the expected error.
///
/// Days next to each other are also alike: after one short night, the next is
/// often short too. Ten such days tell less than ten separate ones. So this
/// measures how much each day resembles the one before, and raises the
/// expected error to match. Few days always look less alike than they are, and
/// that is corrected for as well.
class Gap {
  Gap._(this.size, this.error);

  /// [days] must be in order.
  ///
  /// With [mayDrift], a steady slide from the first day to the last is not
  /// taken for ups and downs. Otherwise a slow but clear fall would hide
  /// itself, by making the days within each group vary more.
  ///
  /// With [apart], each day counts as if it had nothing to do with the one
  /// before. That makes the expected error as small as it could be.
  factory Gap.of(
    List<WeighedDay> days, {
    bool mayDrift = false,
    bool apart = false,
  }) {
    final size = days.fold(0.0, (sum, d) => sum + d.weight * d.value);
    final groups = <int, Group>{
      for (final g in {for (final d in days) d.group})
        g: Group([
          for (final d in days)
            if (d.group == g) d.value,
        ]),
    };
    // With one day in each group, nothing tells how much days vary.
    if (days.length <= groups.length) return Gap._(size, double.infinity);
    final error = _error(
      days,
      [for (final d in days) d.value - groups[d.group]!.average!],
      (a, b) => a.group == b.group ? 1 / groups[a.group]!.count : 0,
      apart,
    );
    return Gap._(
      size,
      mayDrift ? min(error, _errorAroundLine(days, apart)) : error,
    );
  }

  static double _errorAroundLine(List<WeighedDay> days, bool apart) {
    final n = days.length;
    final middle = days.fold(0.0, (sum, d) => sum + d.day) / n;
    final average = days.fold(0.0, (sum, d) => sum + d.value) / n;
    var width = 0.0, slope = 0.0;
    for (final d in days) {
      width += pow(d.day - middle, 2);
      slope += (d.day - middle) * d.value;
    }
    slope /= width;
    return _error(
      days,
      [for (final d in days) d.value - average - slope * (d.day - middle)],
      (a, b) => 1 / n + (a.day - middle) * (b.day - middle) / width,
      apart,
    );
  }

  /// The expected error of the gap. [off] is how far each day is from where it
  /// was expected, and [pull] how much one day moved that for another.
  static double _error(
    List<WeighedDay> days,
    List<double> off,
    double Function(WeighedDay, WeighedDay) pull,
    bool apart,
  ) {
    final n = days.length;
    final spread = off.fold(0.0, (sum, x) => sum + x * x) / n;
    if (spread < 1e-12) return 0;
    var together = 0.0, pairs = 0;
    for (var i = 1; i < n; i++) {
      if (days[i].day - days[i - 1].day != 1) continue;
      together += off[i] * off[i - 1];
      pairs++;
    }
    final seen = pairs == 0 ? 0.0 : together / pairs / spread;
    final alike = apart
        ? 0.0
        : (seen + _correction * (1 + 3 * seen) / n).clamp(0.0, .9);

    // How alike two days are fades with the time between them.
    final fading = [1.0];
    for (var i = days.last.day - days.first.day; i > 0; i--) {
      fading.add(fading.last * alike);
    }
    var spent = 0.0, moved = 0.0;
    for (final a in days) {
      for (final b in days) {
        final k = fading[(a.day - b.day).abs()];
        spent += pull(a, b) * k;
        moved += a.weight * b.weight * k;
      }
    }
    // Days sit closer to an average made from them than to the true one.
    // [spent] is how much of the spread that hides.
    final variance = spread / max(1 - spent / n, .05);
    return sqrt(max(0, variance * moved));
  }

  static const _correction = 3;

  final double size;
  final double error;

  // The margin is for rounding inside the computer, when no day varies.
  bool isBeyond(double errors) => size.abs() > errors * error + 1e-6;
}

/// The start of some time next to its end.
///
/// It counts as a change only when the gap is more than [errorsNeeded] times
/// the expected error. Two times would be common, but you can look at many
/// numbers one after the other, and each is one more chance to be fooled. From
/// fewer than four weeks of days, the expected error itself is only a rough
/// guess, so there it takes more.
class Comparison {
  Comparison(Iterable<DayValue> before, Iterable<DayValue> after)
    : _before = List.unmodifiable(before),
      _after = List.unmodifiable(after);

  double get errorsNeeded => before.count + after.count < 28 ? 4 : 3;

  /// From here on, a gap is too large to be called usual, even when it can't be
  /// called a change. Workouts on three days in a row each week look like days
  /// that resemble each other, and could otherwise hide that there were more.
  static const errorsToDoubt = 2.0;

  final List<DayValue> _before;
  final List<DayValue> _after;

  late final before = Group(_before.map((d) => d.value));
  late final after = Group(_after.map((d) => d.value));

  bool isClear({required int atLeast}) =>
      _isEnough(atLeast) && _gap().isBeyond(errorsNeeded);

  /// How far a clear change stands out from the usual ups and downs, to tell
  /// which of several stands out most.
  double get strength => _gap().size.abs() / _gap().error;

  /// Whether the gap is too large to be called usual. That takes far less than
  /// a clear change, so it is no reason to speak of one: of a few numbers side
  /// by side, one often gets this far by chance.
  bool isUnusual({required int atLeast}) =>
      _isEnough(atLeast) && _gap(apart: true).isBeyond(errorsToDoubt);

  /// How far an unusual gap stands out, to tell which of several does most.
  double get unusualness =>
      _gap(apart: true).size.abs() / _gap(apart: true).error;

  /// Whether nobody can tell yet: neither a clear change, nor clearly within
  /// your usual ups and downs.
  bool isDoubtful({required int atLeast}) =>
      isUnusual(atLeast: atLeast) && !isClear(atLeast: atLeast);

  bool _isEnough(int atLeast) =>
      before.count >= max(2, atLeast) && after.count >= max(2, atLeast);

  Gap _gap({bool apart = false}) => Gap.of(
    [
      for (final d in _before)
        (day: d.day, value: d.value, weight: -1 / before.count, group: 0),
      for (final d in _after)
        (day: d.day, value: d.value, weight: 1 / after.count, group: 1),
    ],
    mayDrift: true,
    apart: apart,
  );
}

/// The values of some days, and their average.
class Group {
  Group(Iterable<double> values) : values = List.unmodifiable(values);
  final List<double> values;

  int get count => values.length;

  /// Null with no values, because an average of nothing is not zero.
  late final double? average = values.isEmpty
      ? null
      : values.reduce((a, b) => a + b) / count;
}
