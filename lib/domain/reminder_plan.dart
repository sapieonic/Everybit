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
// every dose time gets repeating ones. Only when a coming dose must stay quiet,
// because you took it early or a change starts tomorrow, does that one weekday
// turn into one-offs for the weeks ahead. The next rebuild makes it repeating
// again.
//
// A repeating reminder is always for one weekday, also when a medicine is for
// every day. Its words are fixed when it is set, and Android can show it hours
// late, such as after the phone was off. "Due Friday at 09:00" is then still
// true on Saturday morning. A single daily one could only say "09:00", and be
// taken for Saturday's dose.
//
// "Every other day" moves through the weekdays, so it can only have one-offs. A
// course gets repeating ones while its last day is beyond the weeks ahead, and
// one-offs for its last weeks, so that they end when it does.
//
// So the worst that can happen without a rebuild is one reminder too many, or
// one weekday, or a medicine for every other day, that goes quiet after
// [weeksAhead] weeks in which you never opened the app or used a reminder's
// button. Topped-up one-offs alone would all go quiet, which is the wrong way
// to fail. For the same reason a long course would rather remind you once more
// after its last day than fall silent before it.

/// Android refuses more than 500 alarms for one app. Staying well below leaves
/// room for other features.
const maxReminders = 400;

/// How many reminder times a day all medicines may have together. With seven
/// weekdays each, that stays within [maxReminders].
const maxTimesADay = 50;

/// How far one-offs reach, when there is room for that many.
const weeksAhead = 8;

/// The furthest a clock on the wall can go back when you travel.
const _furthestBack = Duration(hours: 26);

/// From Monday on.
const weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// When a reminder comes, whatever it is about. Either [day] is set and it
/// comes once, or [weekday] is and it comes every week.
mixin Timed {
  ClockTime get due;

  /// 1, Monday, to 7. The weekday of the 04:00-to-04:00 day, so a 01:00
  /// reminder of Friday comes on Saturday by the calendar.
  int? get weekday;
  LocalDay? get day;

  bool get repeats => day == null;

  bool _isFor(LocalDay d) => day == null ? weekday == d.date.weekday : day == d;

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

  /// The day that a reminder on the screen at [now] is about: the last time it
  /// came. After a flight west, or when the clock is set back, that can be a
  /// time still to come.
  LocalDay dayShownAt(DateTime now) {
    if (day != null) return day!;
    final latest = now.add(_furthestBack);
    for (var i = 0; i <= 7; i++) {
      final d = LocalDay.ofWall(latest).addDays(-i);
      if (_isFor(d) && !dueWall(d, due).isAfter(latest)) return d;
    }
    throw StateError('A repeating reminder has always come before.');
  }

  /// Whether it should have come by [now] but didn't. [setFor] is what the
  /// clock should show when it comes. It moves on only once the reminder has
  /// come, so a time in the past means that it hasn't: the phone was off, or
  /// the clock jumped over it. Null when that can't be told.
  bool isOverdue(DateTime now, {DateTime? setFor}) {
    final wall = day == null ? setFor : dueWall(day!, due);
    return wall != null && !wall.isAfter(now);
  }

  /// The time from [due] until its day is over.
  Duration get restOfDay {
    final minutes = ((dayStartHour - due.hour) % 24) * 60 - due.minute;
    return Duration(minutes: minutes <= 0 ? minutes + 24 * 60 : minutes);
  }
}

/// One reminder of a dose to ask Android for.
class Reminder with Timed {
  const Reminder({
    required this.medicineId,
    required this.due,
    required this.name,
    required this.dose,
    this.weekday,
    this.day,
    this.hours24 = true,
  }) : assert((weekday == null) != (day == null));

  /// Reads back [slot]. Null for anything else.
  static Reminder? parse(String? slot, {String name = '', String dose = ''}) {
    try {
      final m = jsonDecode(slot!) as Map;
      if ((m['weekday'] == null) == (m['day'] == null)) return null;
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
  @override
  final ClockTime due;
  final String name;
  final String dose;
  @override
  final int? weekday;
  @override
  final LocalDay? day;

  /// Whether its words say "21:00" or "9:00 PM". Only a matter of words, so not
  /// part of [slot]: one that is on the screen changes without a sound.
  final bool hours24;

  /// What this reminder is for, without its words. No two have the same.
  String get slot => jsonEncode({
    'medicine': medicineId,
    'due': '$due',
    'weekday': ?weekday,
    'day': ?day?.toString(),
  });

  /// What it says under the name. The day is always there, so that one that
  /// comes late can't be mistaken for another dose. By the calendar, as anyone
  /// reading it will take it. The due time is first, where there is always
  /// room for it.
  String get text {
    final d = day?.date.weekday ?? weekday!;
    final shown = due.hour < dayStartHour ? d % 7 + 1 : d;
    final time = writeTime(
      DateTime.utc(2000, 1, 1, due.hour, due.minute),
      hours24: hours24,
    );
    return 'Due ${weekdayNames[shown - 1]} at $time. $dose';
  }

  /// How long it stays on the screen: until the day of its dose is over, so
  /// that yesterday's reminder is never taken for today's. At least an hour,
  /// for a dose just before 04:00.
  Duration get staysFor {
    const least = Duration(hours: 1);
    return restOfDay < least ? least : restOfDay;
  }

  /// The same, with the words it should have now.
  Reminder worded({String? name, String? dose, bool? hours24}) => Reminder(
    medicineId: medicineId,
    due: due,
    name: name ?? this.name,
    dose: dose ?? this.dose,
    weekday: weekday,
    day: day,
    hours24: hours24 ?? this.hours24,
  );

  /// When it leaves the screen, for the dose of [day].
  DateTime endOf(LocalDay day) => dueWall(day, due).add(staysFor);

  @override
  bool operator ==(Object other) =>
      other is Reminder &&
      other.slot == slot &&
      other.name == name &&
      other.dose == dose &&
      other.hours24 == hours24;
  @override
  int get hashCode => Object.hash(slot, name, dose, hours24);
  @override
  String toString() => '$name, $dose, $slot${hours24 ? '' : ', AM/PM'}';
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
  // [first] is the first day it comes on.
  Reminder at(ClockTime t, LocalDay first, {required bool repeats}) => Reminder(
    medicineId: m.id,
    due: t,
    name: m.name,
    dose: doseOn(first, schedules) ?? m.dose,
    weekday: repeats ? first.date.weekday : null,
    day: repeats ? null : first,
  );
  for (final t in times) {
    final weekly = <LocalDay>[];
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
      // One that began by the first day and still asks for it after these weeks
      // covers all of them. One that ends with them would come again after its
      // last day. "Every other day" never does.
      final after = coming.last.addDays(7);
      final goesOn = schedules.any(
        (s) =>
            (s.lastDay == null || s.lastDay!.compareTo(after) >= 0) &&
            s.everyDays == null &&
            appliesOn(s, first) &&
            s.times.contains(t),
      );
      if (goesOn && wanted.length == coming.length) {
        weekly.add(first);
      } else {
        once.addAll(wanted);
      }
    }
    weekly.sort((a, b) => a.date.weekday.compareTo(b.date.weekday));
    for (final d in weekly) {
      yield at(t, d, repeats: true);
    }
    for (final d in once..sort()) {
      yield at(t, d, repeats: false);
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
    this.setFor,
  });

  final int id;

  /// Null when it can't be read, such as one from another version of the app.
  final Reminder? reminder;

  /// The time zone it was worked out for.
  final String zone;
  final bool exact;

  /// See [Timed.isOverdue].
  final DateTime? setFor;

  bool isOverdue(DateTime now) =>
      reminder?.isOverdue(now, setFor: setFor) ?? false;
}

/// A reminder that is on the screen now.
typedef ShownReminder = ({int id, Reminder reminder});

/// The reminders in [scheduled] that should have come by now but didn't, and
/// whose dose is of the current day and still open. By number.
///
/// Whatever else is overdue belongs to a day that is over, and is let go.
Map<int, Reminder> missedReminders({
  required List<ScheduledReminder> scheduled,
  required List<ShownReminder> shown,
  required List<Medicine> medicines,
  required List<Schedule> schedules,
  required List<Dose> doses,
  required DateTime now,
}) {
  final today = LocalDay.ofWall(now);
  final seen = {
    for (final s in shown)
      (s.reminder.medicineId, s.reminder.dayShownAt(now), s.reminder.due),
  };
  final missed = <int, Reminder>{};
  for (final s in scheduled) {
    final r = s.reminder;
    if (r == null || !s.isOverdue(now) || r.dayShownAt(now) != today) continue;
    if (isSettled(
      r,
      medicines: medicines,
      schedules: schedules,
      doses: doses,
      now: now,
    )) {
      continue;
    }
    if (seen.add((r.medicineId, today, r.due))) missed[s.id] = r;
  }
  return missed;
}

/// What has to change to get from the reminders Android has to those it
/// should have. With [careful], repeating ones that are still wanted are left
/// as they are.
class ReminderChanges {
  ReminderChanges._(this.cancel, this.schedule);

  factory ReminderChanges.between({
    required List<Reminder> wanted,
    required List<ScheduledReminder> scheduled,
    required Iterable<int> shown,
    required String zone,
    required bool exact,
    required DateTime now,
    bool all = false,
    bool careful = false,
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
      } else if (careful && r.repeats) {
        continue;
      } else if (all ||
          old.isOverdue(now) ||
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
  if (dueWall(day, shown.due).isAfter(now)) return true;
  if (!now.isBefore(shown.endOf(day))) return true;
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
