import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/evening_reminder.dart';
import '../platform/evening_reminders.dart';
import 'evening_store.dart';

/// Makes the phone's evening reminders match what you chose and logged.
///
/// It works like `syncReminders` for medicines and can run at the same time:
/// each sees only its own kind. Safe to run at any time and as often as you
/// like, also from the app and the widget at once, as it looks again after
/// making changes until there is nothing left to do. [all] and [careful] mean
/// the same as there.
///
/// One whose time went by without it, because you had logged, stays away when
/// you then delete that entry. A reminder in that very moment would only be in
/// your way.
Future<void> syncEvenings(
  EveningStore store,
  EveningReminders phone, {
  DateTime Function() now = DateTime.now,
  bool all = false,
  bool careful = false,
}) async {
  DateTime clock() => Moment.fromLocal(now()).wall;
  final access = await phone.access();
  final zone = await phone.timeZone();
  var showAgain = all;
  for (var round = 0; round < 4; round++) {
    // In this order, as one that comes in between then counts as shown.
    final scheduled = await phone.scheduled();
    final onScreen = await phone.shown();
    final wall = clock();
    final today = LocalDay.ofWall(wall);
    final (:choice, :done) = await store.read(today);

    /// Whether one on the screen has no reason to be there any more.
    bool isSettled(EveningReminder r) {
      final day = r.dayShownAt(wall);
      return !choice.on ||
          // You changed the time, so it comes at the new one.
          r.due != choice.at ||
          done.contains(day) ||
          dueWall(day, r.due).isAfter(wall) ||
          !wall.isBefore(r.endOf(day));
    }

    Future<void> show(EveningReminder r, LocalDay day) async {
      final end = r.endOf(day);
      // In real time, as that night can be an hour longer or shorter.
      final stays = DateTime(
        end.year,
        end.month,
        end.day,
        end.hour,
        end.minute,
      ).difference(now());
      // Its day has just ended. Android would take this for "until you swipe it
      // away".
      if (stays <= Duration.zero) return;
      await phone.show(r, stays: stays, zone: zone, exact: access.exact);
    }

    final settled = [
      for (final r in onScreen)
        if (isSettled(r)) r,
    ];
    final open = [
      for (final r in onScreen)
        if (!isSettled(r)) r,
    ];
    // One that should have come but didn't, as the phone was off or the clock
    // jumped over it. Shown before its alarm is touched, so that it sounds once
    // even if Android delivers it too.
    if (open.isEmpty) {
      for (final s in scheduled) {
        final r = s.reminder;
        if (r != null &&
            r.isOverdue(wall, setFor: s.setFor) &&
            r.dayShownAt(wall) == today &&
            !isSettled(r)) {
          await show(r, today);
          break;
        }
      }
    }
    // This also drops the ones that repeat, so they are set again below.
    for (final r in settled) {
      await phone.dismiss(r);
    }

    final dropped = {for (final r in settled) r.id};
    final had = {
      for (final s in scheduled)
        if (!dropped.contains(s.id)) s.id: s,
    };
    final wanted = {
      for (final r in planEvenings(choice, done: done, now: wall)) r.id: r,
    };
    final cancel = [
      for (final id in had.keys)
        if (!wanted.containsKey(id)) id,
    ];
    final schedule = [
      for (final r in wanted.values)
        if (switch (had[r.id]) {
          null => true,
          final old when careful && r.repeats && old.reminder == r => false,
          final old =>
            all && round == 0 ||
                old.reminder != r ||
                old.zone != zone ||
                old.exact != access.exact ||
                r.isOverdue(wall, setFor: old.setFor),
        })
          r,
    ];
    if (cancel.isEmpty && schedule.isEmpty && settled.isEmpty) {
      // One that Android delivered late would also leave late. Showing it
      // again, without a sound, puts that right.
      if (!showAgain || open.isEmpty) return;
      showAgain = false;
      for (final r in open) {
        await show(r, r.dayShownAt(wall));
      }
      // The widget may have logged just now and cleared it, so look once more.
      continue;
    }
    // Quiet first: Android may stop the app at any point here after a tap on
    // the widget. The next sync sets what is still missing.
    for (final id in cancel) {
      await phone.cancel(id);
    }
    for (final r in schedule) {
      final first = r.next(clock());
      if (first != null) {
        await phone.schedule(r, first: first, zone: zone, exact: access.exact);
      }
      // If its moment came while this was busy, it may now be set for the week
      // after.
      final planned = r.next(wall);
      if (planned != null && !planned.isAfter(clock())) {
        await show(r, LocalDay.ofWall(planned));
      }
    }
  }
}
