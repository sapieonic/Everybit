import 'dart:convert';

import '../data/database.dart';
import 'day.dart';
import 'doses.dart';
import 'medicine.dart';
import 'reminder_plan.dart';

// The evening reminder
//
// One reminder a day to log, which stays away when you already have. It is
// planned like those of medicines (see reminder_plan.dart): a repeating one for
// each weekday, so that it keeps coming if you never open the app. Android can't
// leave out a single one of those. So once you have logged, today's weekday gets
// one-offs for the weeks ahead instead, until the app next runs, or you log
// with the widget, on another day.
//
// Its words never name a tracker, and never say "today": they are fixed when it
// is set, and Android can show it hours late.

/// What you chose for the evening reminder.
class EveningChoice {
  const EveningChoice({
    this.on = false,
    this.at = const ClockTime(21, 0),
    this.trackers = const {},
  });

  /// Text that can't be read, or in part, falls back to the first settings.
  factory EveningChoice.decode(String? saved) {
    const first = EveningChoice();
    try {
      final m = jsonDecode(saved!) as Map;
      return EveningChoice(
        on: m['on'] == true,
        at: ClockTime.parse(m['at'] as String),
        trackers: {...(m['trackers'] as List).cast<String>()},
      );
    } catch (_) {
      return first;
    }
  }

  /// Its place in the Preferences table, and in backups.
  static const key = 'evening_reminder';

  final bool on;
  final ClockTime at;

  /// The IDs of the trackers you picked. Those of deleted ones stay in here, so
  /// that they count again when you bring a tracker back. See [pickedIn].
  final Set<String> trackers;

  String encode() =>
      jsonEncode({'on': on, 'at': '$at', 'trackers': trackers.toList()});

  EveningChoice copyWith({bool? on, ClockTime? at, Set<String>? trackers}) =>
      EveningChoice(
        on: on ?? this.on,
        at: at ?? this.at,
        trackers: trackers ?? this.trackers,
      );

  /// The picked trackers that you still use, in their order. With none, the
  /// reminder is about anything you log.
  List<Tracker> pickedIn(Iterable<Tracker> all) => [
    for (final t in all)
      if (!t.hidden && trackers.contains(t.id)) t,
  ];

  /// Whether a day has all it needs for the reminder to stay away. [logged] are
  /// the IDs of the trackers with an entry on it.
  bool isDone(Set<String> logged, Iterable<Tracker> all) {
    final picked = pickedIn(all);
    return picked.isEmpty
        ? logged.isNotEmpty
        : picked.every((t) => logged.contains(t.id));
  }
}

/// The numbers of evening reminders are above this. Those of medicines count up
/// from 1 and never get here, so neither kind touches the other.
const eveningNumbers = 1000000;

/// One evening reminder to ask Android for.
class EveningReminder with Timed {
  const EveningReminder({required this.due, this.weekday, this.day})
    : assert((weekday == null) != (day == null));

  /// Reads back [slot]. Null for anything else.
  static EveningReminder? parse(String? slot) {
    try {
      final m = jsonDecode(slot!) as Map;
      if ((m['weekday'] == null) == (m['day'] == null)) return null;
      return EveningReminder(
        due: ClockTime.parse(m['evening'] as String),
        weekday: m['weekday'] as int?,
        day: m['day'] == null ? null : LocalDay.parse(m['day'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  final ClockTime due;
  @override
  final int? weekday;
  @override
  final LocalDay? day;

  /// Always the same for the same weekday or day. So when the app and the
  /// widget set one at the same moment, there is still only one.
  int get id =>
      eveningNumbers + (weekday ?? 10 + day!.daysSince(LocalDay(2020, 1, 1)));

  /// Which one this is, as text.
  String get slot => jsonEncode({
    'evening': '$due',
    'weekday': ?weekday,
    'day': ?day?.toString(),
  });

  /// By the app's own day, so at 01:00 it still names the evening before: that
  /// is the day it is about.
  String get title =>
      'Anything to log for ${weekdayNames[(weekday ?? day!.date.weekday) - 1]}?';
  String get text => 'Tap to add it.';

  /// When it leaves the screen, for the one about [day]: as soon as that day is
  /// over.
  DateTime endOf(LocalDay day) => dueWall(day, due).add(restOfDay);

  @override
  bool operator ==(Object other) =>
      other is EveningReminder && other.slot == slot;
  @override
  int get hashCode => slot.hashCode;
  @override
  String toString() => slot;
}

/// Every evening reminder Android should have, seen from [now] on the wall
/// clock. [done] are the days that need none.
List<EveningReminder> planEvenings(
  EveningChoice choice, {
  required Set<LocalDay> done,
  required DateTime now,
}) {
  if (!choice.on) return const [];
  final today = LocalDay.ofWall(now);
  final start = dueWall(today, choice.at).isAfter(now)
      ? today
      : today.addDays(1);
  return [
    for (var i = 0; i < 7; i++)
      if (start.addDays(i) case final first)
        if (!done.contains(first))
          EveningReminder(due: choice.at, weekday: first.date.weekday)
        else
          for (var w = 1; w <= weeksAhead; w++)
            EveningReminder(due: choice.at, day: first.addDays(7 * w)),
  ];
}

/// An evening reminder that Android already has, and how it was asked for.
typedef ScheduledEvening = ({
  int id,

  /// Null when it can't be read, such as one from another version of the app.
  EveningReminder? reminder,

  /// The time zone it was worked out for.
  String zone,
  bool exact,

  /// See [Timed.isOverdue].
  DateTime? setFor,
});
