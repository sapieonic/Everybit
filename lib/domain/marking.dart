import 'day.dart';
import 'doses.dart';
import 'medicine.dart';

// What a tap on "Taken" or "Skip" can mean
//
// Marking a dose that is due takes one tap. The app asks only when that tap
// may well mean something else: another dose of the same day, or a tablet you
// took hours ago.

/// How early a dose can be marked without a question. A dose further ahead is
/// easily mixed up with the one that is due, and its reminder would not come.
const markableAhead = Duration(hours: 1);

/// How late a dose can be for "Taken" to mean "just now".
const _justNow = Duration(hours: 2);

/// How late a dose of a day gone by can be for "just now" to be worth offering.
const _sameNight = Duration(hours: 12);

/// How long before its time a dose can have been taken. Further back is a slip
/// in the calendar.
const _furthestAhead = Duration(days: 1);

enum MarkTap {
  /// It isn't due for a while. Ask whether it is really this dose.
  early,

  /// It is due about now.
  now,

  /// It was due hours ago. Taken just now, or on time and only marked late?
  nowOrThen,

  /// Its day is long over. Ask when.
  then,
}

/// What a tap on [dose] can mean when the clock on the wall shows [now].
MarkTap markTap(DueDose dose, DateTime now) {
  final late = now.difference(dose.wall);
  if (dose.day == LocalDay.ofWall(now)) {
    if (-late > markableAhead) return MarkTap.early;
    return late > _justNow ? MarkTap.nowOrThen : MarkTap.now;
  }
  return late < _sameNight ? MarkTap.nowOrThen : MarkTap.then;
}

/// Whether a dose of [day], due at [due], can't have been taken as early as
/// [taken] on the clock.
bool isTooEarly(DateTime taken, LocalDay day, ClockTime due) =>
    dueWall(day, due).difference(taken) > _furthestAhead;

const tooEarlyToTake = 'That’s more than a day before it was due.';

/// The doses in [doses] whose time has come and that you haven't marked. Those
/// that [DoseCount.unanswered] counts.
List<DueDose> openDoses(Iterable<DueDose> doses) => [
  for (final d in doses)
    if (d.state == DoseState.due || d.state == DoseState.missed) d,
];
