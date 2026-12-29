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
//
// Doses taken when needed
//
// A schedule without times asks for nothing. What you log on its days is a dose
// like any other, with the time you took it as its due time, and it is marked
// [DueDose.asNeeded]. It shows on its day, but was never due, so it is in no
// count of doses that were. A day can have both kinds, such as the day on which
// you change from the one to the other.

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
    this.asNeeded = false,
  });

  final Medicine medicine;

  /// How much it was on that day, such as "1 tablet".
  final String dose;
  final LocalDay day;
  final ClockTime due;

  /// Null while it has not been answered.
  final Dose? answer;
  final DoseState state;

  /// You took it when you needed it. Nothing asked for it.
  final bool asNeeded;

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

extension WhenNeeded on Schedule {
  /// For a medicine you take only when you need it.
  bool get whenNeeded => times.isEmpty;
}

/// Whether an answer at [due] on [day] is one you took when you needed it.
bool isAsNeeded(LocalDay day, ClockTime due, Iterable<Schedule> schedules) =>
    schedules.any((s) => s.whenNeeded && appliesOn(s, day)) &&
    !timesOn(day, schedules).contains(due);

/// Whether you can log a dose that you took when needed on [day]: that is how
/// you take the medicine now, or it was on that day.
bool takesWhenNeeded(Medicine m, Iterable<Schedule> schedules, LocalDay day) {
  final now = currentSchedule(schedules);
  return !m.stopped &&
      (now != null && now.whenNeeded && now.lastDay == null ||
          schedules.any((s) => s.whenNeeded && appliesOn(s, day)));
}

/// The schedule that says how a medicine is taken now, or how it was taken
/// until it was stopped or its last day was over.
Schedule? currentSchedule(Iterable<Schedule> schedules) => schedules.isEmpty
    ? null
    : schedules.reduce((a, b) => _byStart(a, b) >= 0 ? a : b);

/// Of two that start on the same day, one is only for the rest of that day.
int _byStart(Schedule a, Schedule b) {
  final first = a.firstDay.compareTo(b.firstDay);
  if (first != 0) return first;
  final (x, y) = (a.lastDay, b.lastDay);
  return x == null || y == null
      ? (x == null ? 1 : 0) - (y == null ? 1 : 0)
      : x.compareTo(y);
}

/// Whether the last day of a course is over. Not the same as stopped, which is
/// something you do yourself.
bool isFinished(Medicine m, Iterable<Schedule> schedules, LocalDay today) {
  final last = currentSchedule(schedules)?.lastDay;
  return !m.stopped && last != null && last.compareTo(today) < 0;
}

/// The current schedule and those before it, for as long as they had the same
/// dose. A dose that was mistyped is wrong in all of these.
List<Schedule> withCurrentDose(Iterable<Schedule> schedules) {
  final all = schedules.toList()..sort((a, b) => _byStart(b, a));
  return all.takeWhile((s) => s.dose == all.first.dose).toList();
}

/// Whether a day before [today] goes by one of [schedules]. A dose of that day
/// can still be marked, and then says what they say.
bool hasEarlierDay(Iterable<Schedule> schedules, LocalDay today) {
  for (final s in schedules) {
    final last = s.lastDay;
    for (
      var d = s.firstDay;
      d.compareTo(today) < 0 && (last == null || d.compareTo(last) <= 0);
      d = d.addDays(1)
    ) {
      if (appliesOn(s, d)) return true;
    }
  }
  return false;
}

/// The schedule that a dose of [day] goes by, from all of one medicine.
///
/// Undoing a change keeps the answers you gave since, so an answer can be on a
/// day without a schedule. It then goes by the last one that had begun.
Schedule? _ruleOf(LocalDay day, ClockTime? due, Iterable<Schedule> schedules) {
  final that = schedules.where((s) => appliesOn(s, day));
  return that.where((s) => s.times.contains(due)).firstOrNull ??
      that.where((s) => s.whenNeeded == (due != null)).firstOrNull ??
      that.firstOrNull ??
      currentSchedule(schedules.where((s) => s.firstDay.compareTo(day) <= 0));
}

/// How much of one medicine a dose of [day] is, from all of its schedules. On a
/// day that has doses at set times and others when needed, [due] says which.
/// Without it, it is the dose at set times.
String? doseOn(LocalDay day, Iterable<Schedule> schedules, [ClockTime? due]) =>
    _ruleOf(day, due, schedules)?.dose;

/// How much you take at once on [day] when you need it.
String? neededDoseOn(LocalDay day, Iterable<Schedule> schedules) =>
    schedules
        .where((s) => s.whenNeeded && appliesOn(s, day))
        .firstOrNull
        ?.dose ??
    doseOn(day, schedules) ??
    currentSchedule(schedules)?.dose;

/// How many of [doses], all of one medicine, go by one of [some] of its
/// [schedules].
int countBy(
  Iterable<Schedule> some,
  Iterable<Dose> doses,
  Iterable<Schedule> schedules,
) => doses.where((d) => some.contains(_ruleOf(d.day, d.due, schedules))).length;

/// The next dose of one medicine that is still to come and has no answer among
/// [doses]. Null when there is none, as for one you take when needed.
({LocalDay day, ClockTime due})? nextDose(
  Iterable<Schedule> schedules,
  Iterable<Dose> doses,
  DateTime now,
) {
  final today = LocalDay.ofWall(now);
  final answered = {for (final d in doses) (d.day, d.due)};
  // The longest gap a schedule can have is a year and a day. See checkSchedule.
  var last = today;
  for (final s in schedules) {
    if (s.firstDay.compareTo(last) > 0) last = s.firstDay;
  }
  last = last.addDays(366);
  for (var d = today; d.compareTo(last) <= 0; d = d.addDays(1)) {
    for (final t in timesOn(d, schedules).toList()..sort(compareInDay)) {
      if (dueWall(d, t).isAfter(now) && !answered.contains((d, t))) {
        return (day: d, due: t);
      }
    }
  }
  return null;
}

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
    for (final t in times.toList()..sort(compareInDay)) {
      found.add(
        DueDose(
          medicine: m,
          dose: doseOn(day, rules, t) ?? m.dose,
          day: day,
          due: t,
          answer: answers[t],
          asNeeded: isAsNeeded(day, t, rules),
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
/// unless you already answered them. So are those taken when needed: they were
/// never due, and would only make the rest look better.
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
      doses.where((d) => !d.asNeeded && states.contains(d.state)).length;
}
