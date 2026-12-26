import '../domain/day.dart';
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
/// With [all], every reminder is set again, also those that look right. Only
/// Android knows whether an alarm is really there. It drops them without a
/// word when you force the app to stop, or take away the exact time setting.
Future<void> syncReminders(
  MedicineStore store,
  Reminders phone, {
  DateTime Function() now = DateTime.now,
  bool all = false,
}) async {
  final access = await phone.access();
  final zone = await phone.timeZone();
  for (var round = 0; round < 4; round++) {
    final wall = Moment.fromLocal(now()).wall;
    final today = LocalDay.ofWall(wall);
    final medicines = await store.medicines();
    final schedules = await store.schedules();
    // A week back, as far as a reminder on the screen can be about.
    final doses = await store.doses(today.addDays(-8), today.addDays(1));

    final onScreen = await phone.shown();
    final settled = [
      for (final s in onScreen)
        if (isSettled(
          s.reminder,
          medicines: medicines,
          schedules: schedules,
          doses: doses,
          now: wall,
        ))
          s,
    ];
    // This also drops the ones that repeat. The next step finds them missing
    // and sets them again.
    for (final s in settled) {
      await phone.dismiss(s);
    }

    final changes = ReminderChanges.between(
      wanted: planReminders(
        medicines: medicines,
        schedules: schedules,
        doses: doses,
        now: wall,
      ),
      scheduled: await phone.scheduled(),
      shown: [
        for (final s in onScreen)
          if (!settled.contains(s)) s.id,
      ],
      zone: zone,
      exact: access.exact,
      all: all && round == 0,
    );
    if (changes.isEmpty && settled.isEmpty) return;
    for (final id in changes.cancel) {
      await phone.cancel(id);
    }
    for (final MapEntry(key: id, value: r) in changes.schedule.entries) {
      // Null when its moment came while this was busy.
      final first = r.next(Moment.fromLocal(now()).wall);
      if (first == null) continue;
      await phone.schedule(
        id,
        r,
        first: first,
        zone: zone,
        exact: access.exact,
      );
    }
  }
}
