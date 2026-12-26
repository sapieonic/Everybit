import 'dart:convert';

import '../data/database.dart';
import 'day.dart';
import 'doses.dart';
import 'medicine.dart';

// How reminders are planned
//
// Android wakes the app's reminder at a set moment, and offers two ways to ask
// for that. A repeating reminder renews itself for ever, but can't leave out a
// single dose. A one-off can, but the row of them runs out unless the app tops
// it up.
//
// Reminders have to keep coming when you don't open the app for weeks, so
// every dose gets a repeating one: a single daily reminder, or one for each
// chosen weekday. Only when a coming dose must stay quiet, because you took it
// early or a change starts tomorrow, does that one weekday turn into one-offs
// for the weeks ahead. The next rebuild makes it repeating again.
//
// So the worst that can happen without a rebuild is one reminder too many, or
// one weekday that goes quiet after [weeksAhead] weeks in which you never
// opened the app or used a reminder's button. Topped-up one-offs alone would
// all go quiet, which is the wrong way to fail.

/// Android refuses more than 500 alarms for one app. Staying well below leaves
/// room for other features.
const maxReminders = 400;

/// How many reminder times a day all medicines may have together. With seven
/// weekdays each, that stays within [maxReminders].
const maxTimesADay = 50;

/// How far one-offs reach, when there is room for that many.
const weeksAhead = 8;

/// One reminder to ask Android for. Exactly one of these is true: [day] is
/// set and it comes once, [weekday] is set and it comes every week, or neither
/// is and it comes every day.
class Reminder {
  const Reminder({
    required this.medicineId,
    required this.due,
    required this.name,
    required this.dose,
    this.weekday,
    this.day,
  });

  /// Reads back [slot]. Null for anything else.
  static Reminder? parse(String? slot, {String name = '', String dose = ''}) {
    try {
      final m = jsonDecode(slot!) as Map;
      return Reminder(
        medicineId: m['medicine'] as String,
        due: ClockTime.parse(m['due'] as String),
        weekday: m['weekday'] as int?,
        day: m['day'] == null ? null : LocalDay.parse(m['day'] as String),
        name: name,
        dose: dose,
      );
    } catch (_) {
      return null;
    }
  }

  final String medicineId;
  final ClockTime due;
  final String name;
  final String dose;

  /// 1, Monday, to 7. The weekday of the 04:00-to-04:00 day, so a 01:00 dose
  /// of Friday comes on Saturday by the calendar.
  final int? weekday;
  final LocalDay? day;

  bool get repeats => day == null;

  /// What this reminder is for, without its words. No two have the same.
  String get slot => jsonEncode({
    'medicine': medicineId,
    'due': '$due',
    'weekday': ?weekday,
    'day': ?day?.toString(),
  });

  bool _isFor(LocalDay d) =>
      day == null ? weekday == null || weekday == d.date.weekday : day == d;

  /// When it next comes, as the clock on the wall shows it, or null when it
  /// has been.
  DateTime? next(DateTime now) {
    final today = LocalDay.ofWall(now);
    if (day != null) {
      final wall = dueWall(day!, due);
      return wall.isAfter(now) ? wall : null;
    }
    for (var i = 0; i <= 7; i++) {
      final d = today.addDays(i);
      if (_isFor(d) && dueWall(d, due).isAfter(now)) return dueWall(d, due);
    }
    throw StateError('A repeating reminder always comes again.');
  }

  /// The day of the dose that a reminder on the screen at [now] is about: the
  /// last time it came.
  LocalDay dayShownAt(DateTime now) {
    if (day != null) return day!;
    final today = LocalDay.ofWall(now);
    for (var i = 0; i <= 7; i++) {
      final d = today.addDays(-i);
      if (_isFor(d) && !dueWall(d, due).isAfter(now)) return d;
    }
    throw StateError('A repeating reminder has always come before.');
  }

  /// How long it stays on the screen: until the day of its dose is over, so
  /// that yesterday's reminder is never taken for today's. At least an hour,
  /// for a dose just before 04:00.
  Duration get staysFor {
    final minutes = ((dayStartHour - due.hour) % 24) * 60 - due.minute;
    final left = Duration(minutes: minutes <= 0 ? minutes + 24 * 60 : minutes);
    return left < const Duration(hours: 1) ? const Duration(hours: 1) : left;
  }

  @override
  bool operator ==(Object other) =>
      other is Reminder &&
      other.slot == slot &&
      other.name == name &&
      other.dose == dose;
  @override
  int get hashCode => Object.hash(slot, name, dose);
  @override
  String toString() => '$name, $dose, $slot';
}

/// Every reminder Android should have, seen from [now] on the wall clock.
/// [doses] needs the answers from the current day on.
List<Reminder> planReminders({
  required List<Medicine> medicines,
  required List<Schedule> schedules,
  required List<Dose> doses,
  required DateTime now,
}) {
  // Fewer weeks ahead when a very long list would not fit.
  for (var weeks = weeksAhead; ; weeks ~/= 2) {
    final plan = [
      for (final m in medicines)
        if (m.remind && !m.stopped)
          ..._planOne(
            m,
            [
              for (final s in schedules)
                if (s.medicineId == m.id) s,
            ],
            {
              for (final d in doses)
                if (d.medicineId == m.id) (d.day, d.due),
            },
            now,
            weeks,
          ),
    ];
    if (plan.length <= maxReminders) return plan;
    if (weeks == 1) {
      // Only a list made outside the app's own limit gets here. Keep the
      // soonest.
      plan.sort((a, b) => a.next(now)!.compareTo(b.next(now)!));
      return plan.take(maxReminders).toList();
    }
  }
}

Iterable<Reminder> _planOne(
  Medicine m,
  List<Schedule> schedules,
  Set<(LocalDay, ClockTime)> answered,
  DateTime now,
  int weeks,
) sync* {
  final today = LocalDay.ofWall(now);
  final times = {
    for (final s in schedules)
      if (s.lastDay == null || s.lastDay!.compareTo(today) >= 0) ...s.times,
  }.toList()..sort(compareInDay);
  Reminder at(ClockTime t, {int? weekday, LocalDay? day}) => Reminder(
    medicineId: m.id,
    due: t,
    name: m.name,
    dose: m.dose,
    weekday: weekday,
    day: day,
  );
  for (final t in times) {
    final weekly = <int>[];
    final once = <LocalDay>[];
    final start = dueWall(today, t).isAfter(now) ? today : today.addDays(1);
    for (var i = 0; i < 7; i++) {
      final first = start.addDays(i);
      final coming = [for (var w = 0; w < weeks; w++) first.addDays(7 * w)];
      final wanted = [
        for (final d in coming)
          if (timesOn(d, schedules).contains(t) && !answered.contains((d, t)))
            d,
      ];
      // One that began by the first day and never ends covers all that follow.
      final goesOn = schedules.any(
        (s) => s.lastDay == null && appliesOn(s, first) && s.times.contains(t),
      );
      if (goesOn && wanted.length == coming.length) {
        weekly.add(first.date.weekday);
      } else {
        once.addAll(wanted);
      }
    }
    if (weekly.length == 7) {
      yield at(t);
    } else {
      for (final w in weekly..sort()) {
        yield at(t, weekday: w);
      }
      for (final d in once..sort()) {
        yield at(t, day: d);
      }
    }
  }
}

/// A reminder that Android already has, and how it was asked for.
class ScheduledReminder {
  const ScheduledReminder({
    required this.id,
    required this.reminder,
    required this.zone,
    required this.exact,
  });

  final int id;

  /// Null when it can't be read, such as one from another version of the app.
  final Reminder? reminder;

  /// The time zone it was worked out for.
  final String zone;
  final bool exact;
}

/// A reminder that is on the screen now.
typedef ShownReminder = ({int id, Reminder reminder});

/// What has to change to get from the reminders Android has to those it
/// should have.
class ReminderChanges {
  ReminderChanges._(this.cancel, this.schedule);

  factory ReminderChanges.between({
    required List<Reminder> wanted,
    required List<ScheduledReminder> scheduled,
    required Iterable<int> shown,
    required String zone,
    required bool exact,
    bool all = false,
  }) {
    final cancel = <int>[];
    final schedule = <int, Reminder>{};
    final had = <String, ScheduledReminder>{};
    for (final s in scheduled) {
      final slot = s.reminder?.slot;
      if (slot == null || had.containsKey(slot)) {
        cancel.add(s.id);
      } else {
        had[slot] = s;
      }
    }
    // A number may be used again only when nothing on the screen still has it.
    // Android ties a shown button to its number, so sharing one could mark the
    // wrong medicine as taken.
    final used = {...shown, for (final s in scheduled) s.id};
    var free = 1;
    int nextFree() {
      while (!used.add(free)) {
        free++;
      }
      return free;
    }

    for (final r in wanted) {
      final old = had.remove(r.slot);
      if (old == null) {
        schedule[nextFree()] = r;
      } else if (all ||
          old.reminder != r ||
          old.zone != zone ||
          old.exact != exact) {
        schedule[old.id] = r;
      }
    }
    cancel.addAll(had.values.map((s) => s.id));
    return ReminderChanges._(cancel, schedule);
  }

  final List<int> cancel;
  final Map<int, Reminder> schedule;

  bool get isEmpty => cancel.isEmpty && schedule.isEmpty;
}

/// Whether a reminder on the screen has done its work: the dose is answered,
/// its day is over, or the medicine no longer asks for it.
bool isSettled(
  Reminder shown, {
  required List<Medicine> medicines,
  required List<Schedule> schedules,
  required List<Dose> doses,
  required DateTime now,
}) {
  final day = shown.dayShownAt(now);
  final wall = dueWall(day, shown.due);
  if (wall.isAfter(now) || !now.isBefore(wall.add(shown.staysFor))) return true;
  if (!medicines.any((m) => m.id == shown.medicineId && m.remind)) return true;
  if (doses.any(
    (d) =>
        d.medicineId == shown.medicineId && d.day == day && d.due == shown.due,
  )) {
    return true;
  }
  return !timesOn(
    day,
    schedules.where((s) => s.medicineId == shown.medicineId),
  ).contains(shown.due);
}
