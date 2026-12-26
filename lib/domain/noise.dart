import 'dart:math';

/// Tells a real difference from everyday ups and downs.
///
/// Two groups of days never have exactly the same average. The question is
/// whether the gap is bigger than chance alone would make it. The more the days
/// vary, and the fewer there are, the less an average can be trusted. Its
/// expected error is the usual spread of the days divided by the square root of
/// how many there are.
///
/// The app only speaks of a difference when the gap is more than three times
/// the expected error of the two averages together (in textbooks: Welch's t
/// above 3). Two times would be common, but you can try many habits and
/// numbers one after the other, and each try is one more chance to be fooled.
/// With three, pure chance gets through less than about once in fifty tries
/// with the smallest groups allowed, and about once in 300 with large ones.
class Comparison {
  Comparison(Iterable<double> before, Iterable<double> after)
    : before = Group(before),
      after = Group(after);

  static const errorsNeeded = 3;

  final Group before;
  final Group after;

  double get change => after.average! - before.average!;

  bool isClear({required int atLeast}) {
    if (before.count < max(2, atLeast) || after.count < max(2, atLeast)) {
      return false;
    }
    final error = sqrt(
      before.variance / before.count + after.variance / after.count,
    );
    // The margin is for rounding inside the computer, when no day varies.
    return change.abs() > errorsNeeded * error + 1e-6;
  }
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

  /// How far the days are spread around their average.
  late final double variance = count < 2
      ? 0
      : values.fold(0.0, (sum, v) => sum + pow(v - average!, 2)) / (count - 1);
}
