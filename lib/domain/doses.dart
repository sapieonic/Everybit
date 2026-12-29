import '../data/database.dart';
import 'day.dart';
import 'medicine.dart';

// Which day a dose belongs to
//
// Everything here uses the 04:00-to-04:00 day. A dose at 01:00 belongs to the
// evening before, and so does its weekday: with Friday ticked, a 01:00 dose
// comes in the night from Friday to Saturday. That is how people think of a
// bedtime dose, and it keeps "every Friday, 21:00 and 01:00" together.
//
// Times are compared as the clock on the wall shows them, never as instants.
// So a dose due at 09:00 is due at 09:00 wherever you are, also after a flight
// or when the clocks change.

enum DoseState {
  /// Its time has not come yet. It can still be answered early.
  upcoming,

  /// Its time has come, and its day is not over.
  due,

  /// Its day is over without an answer. It may have been taken: we don't know.
  missed,
  taken,
  skipped,
}

/// One dose of one day: what the schedule asks for, and your answer to it.
class DueDose {
  DueDose({
    required this.medicine,
    required this.dose,
    required this.day,
    required this.due,
    required this.answer,
    required this.state,
  });

  final Medicine medicine;

  /// How much it was on that day, such as "1 tablet".
  final String dose;
  final LocalDay day;
  final ClockTime due;

  /// Null while it has not been answered.
  final Dose? answer;
  final DoseState state;

  /// What the clock shows when it is due.
  DateTime get wall => dueWall(day, due);
}

DateTime dueWall(LocalDay day, ClockTime due) =>
    day.wallAt(due.hour, due.minute);

/// Puts times in the order of the day, so that 01:00 comes after 21:00.
int compareInDay(ClockTime a, ClockTime b) {
  int minutes(ClockTime t) => ((t.hour - dayStartHour) % 24) * 60 + t.minute;
  return minutes(a).compareTo(minutes(b));
}

/// Whether [s] applies to [day] at all.
bool appliesOn(Schedule s, LocalDay day) =>
    s.firstDay.compareTo(day) <= 0 &&
    (s.lastDay == null || s.lastDay!.compareTo(day) >= 0) &&
    s.weekdays.contains(day.date.weekday) &&
    (s.everyDays == null || day.daysSince(s.countFrom!) % s.everyDays! == 0);

/// The times one medicine is due on [day], from all of its schedules.
Set<ClockTime> timesOn(LocalDay day, Iterable<Schedule> schedules) => {
  for (final s in schedules)
    if (appliesOn(s, day)) ...s.times,
};

/// The schedule that says how a medicine is taken now, or how it was taken
/// until it was stopped.
Schedule? currentSchedule(Iterable<Schedule> schedules) => schedules.isEmpty
    ? null
    : schedules.reduce((a, b) => a.firstDay.compareTo(b.firstDay) >= 0 ? a : b);

/// How much of one medicine a dose of [day] is, from all of its schedules.
///
/// Undoing a change keeps the answers you gave since, so an answer can be on a
/// day without a schedule. It then goes by the last one that had begun.
String? doseOn(LocalDay day, Iterable<Schedule> schedules) =>
    (schedules.where((s) => appliesOn(s, day)).firstOrNull ??
            currentSchedule(
              schedules.where((s) => s.firstDay.compareTo(day) <= 0),
            ))
        ?.dose;

/// Every dose of [day], in the order they are due.
///
/// An answer always shows, even when the schedule no longer has that time, so
/// changing a schedule never hides what you did. [now] is what the clock on
/// the wall shows.
List<DueDose> dosesOn(
  LocalDay day, {
  required List<Medicine> medicines,
  required List<Schedule> schedules,
  required List<Dose> doses,
  required DateTime now,
}) {
  final found = <DueDose>[];
  for (final m in medicines) {
    final answers = {
      for (final d in doses)
        if (d.medicineId == m.id && d.day == day) d.due: d,
    };
    final rules = schedules.where((s) => s.medicineId == m.id);
    final times = {...timesOn(day, rules), ...answers.keys};
    final dose = doseOn(day, rules) ?? m.dose;
    for (final t in times.toList()..sort(compareInDay)) {
      found.add(
        DueDose(
          medicine: m,
          dose: dose,
          day: day,
          due: t,
          answer: answers[t],
          state: _state(day, t, answers[t], now),
        ),
      );
    }
  }
  // Medicines due at the same time keep the order they came in.
  final order = {for (final (i, d) in found.indexed) d: i};
  return found..sort((a, b) {
    final byTime = compareInDay(a.due, b.due);
    return byTime != 0 ? byTime : order[a]!.compareTo(order[b]!);
  });
}

DoseState _state(LocalDay day, ClockTime due, Dose? answer, DateTime now) =>
    switch (answer?.status) {
      DoseStatus.taken => DoseState.taken,
      DoseStatus.skipped => DoseState.skipped,
      null when dueWall(day, due).isAfter(now) => DoseState.upcoming,
      null when day == LocalDay.ofWall(now) => DoseState.due,
      null => DoseState.missed,
    };

/// How a stretch of days went. Doses whose time has not come are left out,
/// unless you already answered them.
class DoseCount {
  DoseCount(Iterable<DueDose> doses)
    : taken = _count(doses, {DoseState.taken}),
      skipped = _count(doses, {DoseState.skipped}),
      unanswered = _count(doses, {DoseState.due, DoseState.missed});

  final int taken;
  final int skipped;

  /// Due, but never marked. Not the same as skipped.
  final int unanswered;

  int get total => taken + skipped + unanswered;

  /// Rounded down, so that 100 always means every dose. Null with no doses,
  /// because nothing due is not the same as nothing taken.
  int? get percent => total == 0 ? null : taken * 100 ~/ total;

  static int _count(Iterable<DueDose> doses, Set<DoseState> states) =>
      doses.where((d) => states.contains(d.state)).length;
}
