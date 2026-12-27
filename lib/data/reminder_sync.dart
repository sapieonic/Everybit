import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/reminder_plan.dart';
import '../platform/reminders.dart';
import 'medicine_store.dart';

/// Makes the phone's reminders match the medicines.
///
/// Safe to run at any time and as often as you like: with nothing to change it
/// changes nothing. The app and a reminder's button may even run it at the
/// same moment, each in its own isolate. So it looks again after making
/// changes, with fresh data, until there is nothing left to do.
///
/// A reminder that should have come but didn't, because the phone was off or
/// the clock jumped over it, is shown here if its dose is of today. That
/// happens before its alarm is touched, and with the same number and tag. So
/// whether Android delivers the late one before, during or after this, there
/// is one on the screen and it sounds once.
///
/// With [all], every reminder is set again, also those that look right. Only
/// Android knows whether an alarm is really there. It drops them without a
/// word when you force the app to stop, or take away the exact time setting.
///
/// [careful] is for where the phone can't tell which repeating reminders are
/// overdue. Those are then left alone, as setting one again could lose it.
Future<void> syncReminders(
  MedicineStore store,
  Reminders phone, {
  DateTime Function() now = DateTime.now,
  bool all = false,
  bool careful = false,
}) async {
  final access = await phone.access();
  final zone = await phone.timeZone();
  for (var round = 0; round < 4; round++) {
    // In this order. One that comes between the first two counts as shown, and
    // the clock is never behind what is on the screen.
    final scheduled = await phone.scheduled();
    final onScreen = await phone.shown();
    final wall = Moment.fromLocal(now()).wall;
    final today = LocalDay.ofWall(wall);
    final medicines = await store.medicines();
    final schedules = await store.schedules();
    // A week back, as far as a reminder on the screen can be about.
    final doses = await store.doses(today.addDays(-8), today.addDays(2));

    final settled = <ShownReminder>[], open = <ShownReminder>[];
    for (final s in onScreen) {
      final done = isSettled(
        s.reminder,
        medicines: medicines,
        schedules: schedules,
        doses: doses,
        now: wall,
      );
      (done ? settled : open).add(s);
    }
    final missed = missedReminders(
      scheduled: scheduled,
      shown: onScreen,
      medicines: medicines,
      schedules: schedules,
      doses: doses,
      now: wall,
    );

    /// With the words it should have for the dose of [day].
    Reminder worded(Reminder r, LocalDay day) {
      final m = medicines.firstWhere((m) => m.id == r.medicineId);
      final rules = schedules.where((s) => s.medicineId == m.id);
      return r.named(m.name, doseOn(day, rules) ?? m.dose);
    }

    Future<void> show(int id, Reminder r, LocalDay day) => phone.show(
      id,
      worded(r, day),
      stays: r.endOf(day).difference(Moment.fromLocal(now()).wall),
      zone: zone,
      exact: access.exact,
    );

    for (final MapEntry(key: id, value: r) in missed.entries) {
      await show(id, r, today);
    }
    // One that came before you changed the name or the dose.
    final outdated = [
      for (final s in open)
        if (worded(s.reminder, s.reminder.dayShownAt(wall)) != s.reminder) s,
    ];
    for (final s in outdated) {
      await show(s.id, s.reminder, s.reminder.dayShownAt(wall));
    }
    // This also drops the ones that repeat, so they are set again below.
    for (final s in settled) {
      await phone.dismiss(s);
    }

    final dropped = {for (final s in settled) s.id};
    final changes = ReminderChanges.between(
      wanted: planReminders(
        medicines: medicines,
        schedules: schedules,
        doses: doses,
        now: wall,
      ),
      scheduled: [
        for (final s in scheduled)
          if (!dropped.contains(s.id)) s,
      ],
      shown: [for (final s in open) s.id],
      zone: zone,
      exact: access.exact,
      now: wall,
      all: all && round == 0,
      careful: careful,
    );
    if (changes.isEmpty && settled.isEmpty && outdated.isEmpty) {
      // One that Android delivered late would also leave late. Now that none
      // is overdue, showing it again, without a sound, puts that right.
      for (final s in all ? open : const <ShownReminder>[]) {
        await show(s.id, s.reminder, s.reminder.dayShownAt(wall));
      }
      return;
    }
    for (final id in changes.cancel) {
      await phone.cancel(id);
    }
    for (final MapEntry(key: id, value: r) in changes.schedule.entries) {
      final first = r.next(Moment.fromLocal(now()).wall);
      if (first != null) {
        await phone.schedule(
          id,
          r,
          first: first,
          zone: zone,
          exact: access.exact,
        );
      }
      // If its moment came while this was busy, it may now be set for the time
      // after.
      final planned = r.next(wall);
      if (planned != null && !planned.isAfter(Moment.fromLocal(now()).wall)) {
        await show(id, r, LocalDay.ofWall(planned));
      }
    }
  }
}
