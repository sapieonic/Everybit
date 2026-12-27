import 'dart:math';

import 'day.dart';

/// The stretch of time that the arc on Today covers: from the hour you fell
/// asleep, or else the start of the day, until midnight. When something
/// happened after midnight, it runs to the end of the day at 04:00.
///
/// All times are what the clock on the wall showed.
class DayArc {
  DayArc._(this.start, this.end);

  /// [things] are the times of everything that has to be on the arc.
  factory DayArc(
    LocalDay day, {
    DateTime? asleepFrom,
    Iterable<DateTime> things = const [],
  }) {
    final first = [
      asleepFrom ?? day.wallAt(dayStartHour, 0),
      ...things,
    ].reduce((a, b) => a.isBefore(b) ? a : b);
    final midnight = day.wallAt(0, 0);
    final late = things.any((t) => t.isAfter(midnight));
    return DayArc._(
      DateTime.utc(first.year, first.month, first.day, first.hour),
      late ? midnight.add(const Duration(hours: dayStartHour)) : midnight,
    );
  }

  final DateTime start;
  final DateTime end;

  /// Where [wall] is on the arc, from 0 to 1.
  double at(DateTime wall) =>
      (wall.difference(start).inSeconds / end.difference(start).inSeconds)
          .clamp(0, 1);
}

/// Things so close together on the arc that they share one mark.
typedef ArcGroup<T> = ({double centre, List<T> things});

/// How far apart marks on the arc are at least, so that none covers another.
const markGap = 32.0;

/// Puts marks along a line, at least [markGap] from each other and none past
/// [limit]. Each thing comes with its place, the first one first.
List<ArcGroup<T>> arcGroups<T>(
  List<(double, T)> things, {
  required double limit,
}) {
  final groups = <List<(double, T)>>[];
  for (final t in things) {
    if (groups.isEmpty || t.$1 - groups.last.first.$1 >= markGap) {
      groups.add([t]);
    } else {
      groups.last.add(t);
    }
  }
  final centres = [for (final g in groups) (g.first.$1 + g.last.$1) / 2];
  for (var i = 1; i < centres.length; i++) {
    centres[i] = max(centres[i], centres[i - 1] + markGap);
  }
  for (var i = centres.length - 1; i >= 0; i--) {
    centres[i] = min(
      centres[i],
      i == centres.length - 1 ? limit : centres[i + 1] - markGap,
    );
  }
  // Early in the day there may be too little room. The start then wins.
  for (var i = 0; i < centres.length; i++) {
    centres[i] = max(centres[i], i * markGap);
  }
  return [
    for (final (i, g) in groups.indexed)
      (centre: centres[i], things: [for (final t in g) t.$2]),
  ];
}
