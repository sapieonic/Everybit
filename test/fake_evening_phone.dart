import 'dart:async';

import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/platform/evening_reminders.dart';
import 'package:everybit/platform/notifications.dart' show ReminderAccess;

typedef EveningAlarm = ({
  EveningReminder reminder,
  String payload,
  DateTime next,
});

/// Does with evening reminders what Android, the notification plugin and
/// LateEvening.kt do, on a clock that tests can move. Like FakePhone, it has
/// its own simple idea of repeating, so that a mistake in the app's rules shows.
class FakeEveningPhone implements EveningReminders {
  FakeEveningPhone(this.now);

  /// The clock on the wall.
  DateTime Function() now;
  bool allowed = true, exact = true, broken = false;

  /// Whether the app's own Android code is there. Behind the widget and a
  /// reminder's button it isn't.
  bool knowsDates = true;
  String zone = 'Asia/Kolkata';
  EveningReminder? startedBy;
  final tapped = StreamController<EveningReminder>.broadcast();

  /// How often one was set or dropped.
  int changes = 0;
  final alarms = <int, EveningAlarm>{};
  final screen = <EveningReminder, DateTime>{};

  /// Every one that made a sound, and when.
  final came = <(DateTime, EveningReminder)>[];

  void _put(EveningReminder r, DateTime at, DateTime until) {
    if (!screen.containsKey(r)) came.add((at, r));
    screen[r] = until;
  }

  /// Lets time pass until [to], and shows what comes on the way. What is late
  /// when this starts, comes now.
  void passTo(DateTime to) {
    while (true) {
      final due = alarms.entries.where((a) => !a.value.next.isAfter(to));
      if (due.isEmpty) break;
      final MapEntry(key: id, value: a) = due.reduce(
        (a, b) => b.value.next.isBefore(a.value.next) ? b : a,
      );
      final at = a.next.isBefore(now()) ? now() : a.next;
      screen.removeWhere((_, until) => !until.isAfter(at));
      var about = a.next;
      while (a.reminder.repeats &&
          !about.add(const Duration(days: 7)).isAfter(at)) {
        about = about.add(const Duration(days: 7));
      }
      final end = about.add(a.reminder.restOfDay);
      if (end.isAfter(at)) _put(a.reminder, at, end);
      if (!a.reminder.repeats) {
        alarms.remove(id);
      } else {
        var next = a.next;
        while (!next.isAfter(at)) {
          next = next.add(const Duration(days: 7));
        }
        alarms[id] = (reminder: a.reminder, payload: a.payload, next: next);
      }
    }
    screen.removeWhere((_, until) => !until.isAfter(to));
  }

  /// Called once, just before the app next sets or shows one, to do something in
  /// that very moment.
  Future<void> Function()? beforeSet, beforeShow;

  /// Hears for how long each one that the app shows is to stay.
  void Function(Duration)? onShow;

  void _check() {
    if (broken) throw StateError('broken');
  }

  @override
  Future<ReminderAccess> access() async {
    _check();
    return (allowed: allowed, exact: exact);
  }

  @override
  Future<String> timeZone() async => zone;

  @override
  Future<List<ScheduledEvening>> scheduled() async => [
    for (final MapEntry(key: id, value: a) in alarms.entries)
      if (readEvening(a.payload) case final r)
        (
          id: id,
          reminder: r?.reminder,
          zone: r?.zone ?? '',
          exact: r?.exact ?? false,
          setFor: knowsDates ? a.next : null,
        ),
  ];

  @override
  Future<List<EveningReminder>> shown() async => [...screen.keys];

  @override
  Future<void> schedule(
    EveningReminder reminder, {
    required DateTime first,
    required String zone,
    required bool exact,
  }) async {
    _check();
    final interrupt = beforeSet;
    beforeSet = null;
    await interrupt?.call();
    changes++;
    // The plugin ignores the date of a repeating one, and finds the next match
    // for the weekday and the time itself.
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
    alarms[reminder.id] = (
      reminder: reminder,
      payload: writeEvening(reminder, zone: zone, exact: exact),
      next: next,
    );
  }

  @override
  Future<void> show(
    EveningReminder reminder, {
    required Duration stays,
    required String zone,
    required bool exact,
  }) async {
    _check();
    final interrupt = beforeShow;
    beforeShow = null;
    await interrupt?.call();
    onShow?.call(stays);
    _put(reminder, now(), now().add(stays));
  }

  @override
  Future<void> cancel(int id) async {
    changes++;
    alarms.remove(id);
  }

  @override
  Future<void> dismiss(EveningReminder reminder) async {
    changes++;
    screen.remove(reminder);
    alarms.remove(reminder.id);
  }

  @override
  Stream<EveningReminder> get taps async* {
    if (startedBy case final r?) yield r;
    yield* tapped.stream;
  }
}
