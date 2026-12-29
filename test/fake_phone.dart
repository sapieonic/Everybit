import 'dart:async';

import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/reminders.dart';

/// [next] is what the clock should show when it comes, in the zone it was set
/// in. Android goes by the moment, so after a flight the clock on the wall is
/// [ahead] by some hours when it does.
typedef Alarm = ({
  String payload,
  String name,
  String dose,
  Reminder reminder,
  DateTime next,
  Duration ahead,
});

/// Does with reminders what Android and the notification plugin do, on a clock
/// that tests can move. It keeps its own simple idea of repeating, so that a
/// mistake in the app's rules shows.
///
/// When only [now] moves, the phone was off or its clock was set. What should
/// have come then stays overdue until [passTo] delivers it. That is how
/// Android does it: some seconds later, not at once.
class FakePhone implements Reminders {
  FakePhone(this.now);

  /// The clock on the wall.
  DateTime Function() now;

  bool allowed = true;
  bool exact = true;
  bool broken = false;

  /// Whether the phone's clock shows 24 hours.
  bool clock24 = true;

  /// The reminder whose tap started the app.
  Reminder? startedBy;

  /// What the person taps when Android asks.
  bool saysYes = true;
  String zone = 'Asia/Kolkata';
  int asked = 0, settings = 0, exactSettings = 0;

  /// How often a reminder was set or dropped.
  int changes = 0;
  final alarms = <int, Alarm>{};
  final screen = <(int, String), Reminder>{};

  /// Every reminder that made a sound, and when.
  final came = <(DateTime, Reminder)>[];

  /// When each one on the screen will go by itself.
  final goesAt = <(int, String), DateTime>{};

  /// Whether the app's own Android code is there, which reads the date of
  /// repeating reminders and the clock's style. Behind a reminder's button it
  /// isn't.
  bool knowsDates = true;
  final tapped = StreamController<Reminder?>.broadcast();

  /// Runs before each thing a sync asks of the phone, for tests of what else
  /// can happen in between.
  Future<void> Function()? meanwhile;

  void _put(int id, Reminder r, DateTime at, Duration stays) {
    final key = (id, r.slot);
    if (!screen.containsKey(key)) came.add((at, r));
    screen[key] = r;
    goesAt[key] = at.add(stays);
  }

  void _clearOld(DateTime at) {
    for (final key in [...screen.keys]) {
      if (goesAt[key]?.isAfter(at) ?? true) continue;
      screen.remove(key);
    }
  }

  /// The person moves [by] hours to the east.
  void travel(Duration by) {
    for (final MapEntry(key: id, value: a) in {...alarms}.entries) {
      alarms[id] = _moved(a, a.next, a.ahead + by);
    }
  }

  Alarm _moved(Alarm a, DateTime next, Duration ahead) => (
    payload: a.payload,
    name: a.name,
    dose: a.dose,
    reminder: a.reminder,
    next: next,
    ahead: ahead,
  );

  /// Lets time pass until [to], and shows every reminder on the way.
  void passTo(DateTime to) {
    while (true) {
      DateTime comes(Alarm a) => a.next.add(a.ahead);
      final due = alarms.entries.where((a) => !comes(a.value).isAfter(to));
      if (due.isEmpty) break;
      final MapEntry(key: id, value: a) = due.reduce(
        (a, b) => comes(b.value).isBefore(comes(a.value)) ? b : a,
      );
      final at = comes(a).isBefore(now()) ? now() : comes(a);
      _clearOld(at);
      _put(id, a.reminder, at, a.reminder.staysFor);
      if (!a.reminder.repeats) {
        alarms.remove(id);
      } else {
        var next = a.next;
        while (!next.isAfter(at.subtract(a.ahead))) {
          next = next.add(const Duration(days: 7));
        }
        alarms[id] = _moved(a, next, a.ahead);
      }
    }
    _clearOld(to);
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
  Future<bool?> hours24() async => knowsDates ? clock24 : null;

  @override
  Future<List<ScheduledReminder>> scheduled() async {
    await meanwhile?.call();
    return [
      for (final MapEntry(key: id, value: a) in alarms.entries)
        readReminder(
          a.payload,
          id: id,
          name: a.name,
          setFor: knowsDates ? a.next : null,
        ),
    ];
  }

  @override
  Future<List<ShownReminder>> shown() async {
    await meanwhile?.call();
    return [
      for (final MapEntry(key: (id, _), value: r) in screen.entries)
        (id: id, reminder: r),
    ];
  }

  @override
  Future<void> show(
    int id,
    Reminder reminder, {
    required Duration stays,
    required String zone,
    required bool exact,
  }) async {
    await meanwhile?.call();
    _check();
    _checkNumber(id, reminder);
    _put(id, reminder, now(), stays);
  }

  void _checkNumber(int id, Reminder reminder) {
    if (screen.keys.any((k) => k.$1 == id && k.$2 != reminder.slot)) {
      throw StateError('Buttons on the screen would now mean another dose.');
    }
  }

  @override
  Future<void> schedule(
    int id,
    Reminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  }) async {
    await meanwhile?.call();
    _check();
    if (exact && !this.exact) throw StateError('exact_alarms_not_permitted');
    _checkNumber(id, reminder);
    changes++;
    // The plugin ignores the date of a repeating reminder. It takes the clock
    // time and the weekday, and finds the next match itself.
    var next = first;
    if (reminder.repeats) {
      final n = now();
      next = DateTime.utc(n.year, n.month, n.day, first.hour, first.minute);
      while (next.isBefore(n) || next.weekday != first.weekday) {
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
      ahead: Duration.zero,
    );
    if (alarms.length > 500) throw StateError('Too many alarms');
  }

  @override
  Future<void> cancel(int id) async {
    await meanwhile?.call();
    changes++;
    alarms.remove(id);
  }

  @override
  Future<void> dismiss(ShownReminder shown) async {
    await meanwhile?.call();
    changes++;
    screen.remove((shown.id, shown.reminder.slot));
    alarms.remove(shown.id);
  }

  @override
  Stream<Reminder?> get taps async* {
    if (startedBy case final r?) yield r;
    yield* tapped.stream;
  }
}

/// Which dose each reminder that came was for, as "26 09:00 Iron".
List<String> cameFor(FakePhone phone) => [
  for (final (wall, r) in phone.came)
    '${r.dayShownAt(wall).toString().substring(8)} ${r.due} ${r.name}',
];

/// The same for doses.
List<String> namesOf(Iterable<DueDose> doses) => [
  for (final d in doses)
    '${d.day.toString().substring(8)} ${d.due} ${d.medicine.name}',
];
