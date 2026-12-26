import 'dart:async';

import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/reminders.dart';

typedef Alarm = ({
  String payload,
  String name,
  String dose,
  Reminder reminder,
  DateTime next,
});

/// Does with reminders what Android and the notification plugin do, on a clock
/// that tests can move. It keeps its own simple idea of repeating, so that a
/// mistake in the app's rules shows.
class FakePhone implements Reminders {
  FakePhone(this.now);

  /// The clock on the wall.
  DateTime Function() now;

  bool allowed = true;
  bool exact = true;
  bool broken = false;
  bool startedByTap = false;

  /// What the person taps when Android asks.
  bool saysYes = true;
  String zone = 'Asia/Kolkata';
  int asked = 0, settings = 0, exactSettings = 0;

  /// How often a reminder was set or dropped.
  int changes = 0;
  final alarms = <int, Alarm>{};
  final screen = <(int, String), Reminder>{};
  final came = <(DateTime, Reminder)>[];
  final tapped = StreamController<void>.broadcast();

  /// Runs between two steps of a sync, for tests of two at once.
  Future<void> Function()? meanwhile;

  /// Lets time pass until [to], and shows every reminder on the way.
  void passTo(DateTime to) {
    while (true) {
      final due = alarms.entries.where((a) => !a.value.next.isAfter(to));
      if (due.isEmpty) break;
      final MapEntry(key: id, value: a) = due.reduce(
        (a, b) => b.value.next.isBefore(a.value.next) ? b : a,
      );
      came.add((a.next, a.reminder));
      screen[(id, a.reminder.slot)] = a.reminder;
      if (!a.reminder.repeats) {
        alarms.remove(id);
      } else {
        alarms[id] = (
          payload: a.payload,
          name: a.name,
          dose: a.dose,
          reminder: a.reminder,
          next: a.next.add(Duration(days: a.reminder.weekday == null ? 1 : 7)),
        );
      }
    }
  }

  void _check() {
    if (broken) throw StateError('broken');
  }

  @override
  Future<ReminderAccess> access() async {
    _check();
    return (allowed: allowed, exact: exact);
  }

  @override
  Future<void> askToShow() async {
    asked++;
    allowed = allowed || saysYes;
  }

  @override
  Future<void> openSettings() async => settings++;
  @override
  Future<void> askForExact() async => exactSettings++;
  @override
  Future<String> timeZone() async => zone;

  @override
  Future<List<ScheduledReminder>> scheduled() async {
    await meanwhile?.call();
    return [
      for (final MapEntry(key: id, value: a) in alarms.entries)
        readReminder(a.payload, id: id, name: a.name, dose: a.dose),
    ];
  }

  @override
  Future<List<ShownReminder>> shown() async => [
    for (final MapEntry(key: (id, _), value: r) in screen.entries)
      (id: id, reminder: r),
  ];

  @override
  Future<void> schedule(
    int id,
    Reminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  }) async {
    _check();
    if (exact && !this.exact) throw StateError('exact_alarms_not_permitted');
    if (screen.keys.any((k) => k.$1 == id && k.$2 != reminder.slot)) {
      throw StateError('Buttons on the screen would now mean another dose.');
    }
    changes++;
    // The plugin ignores the date of a repeating reminder. It takes the clock
    // time and the weekday, and finds the next match itself.
    var next = first;
    if (reminder.repeats) {
      final n = now();
      next = DateTime.utc(n.year, n.month, n.day, first.hour, first.minute);
      while (next.isBefore(n) ||
          (reminder.weekday != null && next.weekday != first.weekday)) {
        next = next.add(const Duration(days: 1));
      }
    } else if (first.isBefore(now())) {
      throw ArgumentError('Must be a date in the future');
    }
    alarms[id] = (
      payload: writeReminder(reminder, zone: zone, exact: exact),
      name: reminder.name,
      dose: reminder.dose,
      reminder: reminder,
      next: next,
    );
    if (alarms.length > 500) throw StateError('Too many alarms');
  }

  @override
  Future<void> cancel(int id) async {
    changes++;
    alarms.remove(id);
  }

  @override
  Future<void> dismiss(ShownReminder shown) async {
    changes++;
    screen.remove((shown.id, shown.reminder.slot));
    alarms.remove(shown.id);
  }

  @override
  Future<bool> openedApp() async => startedByTap;
  @override
  Stream<void> get taps => tapped.stream;
}

/// Which dose each reminder that came was for, as "26 09:00 Iron".
List<String> cameFor(FakePhone phone) => [
  for (final (wall, r) in phone.came)
    '${LocalDay.ofWall(wall).toString().substring(8)} ${r.due} ${r.name}',
];

/// The same for doses.
List<String> namesOf(Iterable<DueDose> doses) => [
  for (final d in doses)
    '${d.day.toString().substring(8)} ${d.due} ${d.medicine.name}',
];
