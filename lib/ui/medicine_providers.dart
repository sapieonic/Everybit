import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/medicine_store.dart';
import '../data/reminder_sync.dart';
import '../domain/day.dart';
import '../domain/doses.dart';
import '../domain/marking.dart';
import '../domain/reminder_plan.dart';
import '../platform/reminders.dart';
import 'providers.dart';

final medicineStoreProvider = Provider(
  (ref) => MedicineStore(
    ref.watch(repositoryProvider).db,
    now: ref.watch(nowProvider),
  ),
);
final remindersProvider = Provider<Reminders>((ref) => PhoneReminders());

final medicinesProvider = StreamProvider<List<Medicine>>(
  (ref) => ref.watch(medicineStoreProvider).watchMedicines(),
);
final schedulesProvider = StreamProvider<List<Schedule>>(
  (ref) => ref.watch(medicineStoreProvider).watchSchedules(),
);

/// Those you take now: not stopped, and not past their last day.
final runningMedicinesProvider = Provider.autoDispose<List<Medicine>>((ref) {
  final today = ref.watch(todayProvider);
  final schedules = ref.watch(schedulesProvider).value ?? const [];
  return [
    for (final m in ref.watch(medicinesProvider).value ?? const <Medicine>[])
      if (!m.stopped &&
          !isFinished(m, schedules.where((s) => s.medicineId == m.id), today))
        m,
  ];
});

final _answersProvider = StreamProvider.autoDispose.family<List<Dose>, DaySpan>(
  (ref, days) =>
      ref.watch(medicineStoreProvider).watchDoses(days.from, days.to),
);

/// Counts the times you came back to the app, from another app or from the
/// phone's settings. Time and permissions may have changed by then.
final _resumesProvider = NotifierProvider<_Resumes, int>(_Resumes.new);

class _Resumes extends Notifier<int> {
  @override
  int build() {
    final life = AppLifecycleListener(onResume: () => state++);
    ref.onDispose(life.dispose);
    return 0;
  }
}

/// What the clock on the wall shows, renewed every minute, so that a dose
/// becomes due while you look at it.
final minuteProvider = Provider.autoDispose<DateTime>((ref) {
  ref.watch(todayProvider);
  ref.watch(_resumesProvider);
  final now = ref.read(nowProvider)();
  final next = Timer(Duration(seconds: 60 - now.second), ref.invalidateSelf);
  ref.onDispose(next.cancel);
  return Moment.fromLocal(now).wall;
});

/// The doses of each day in a stretch, or null while they are being read.
List<DueDose>? _dosesOf(Ref ref, LocalDay from, LocalDay to) {
  final medicines = ref.watch(medicinesProvider).value;
  final schedules = ref.watch(schedulesProvider).value;
  final answers = ref.watch(_answersProvider((from: from, to: to))).value;
  if (medicines == null || schedules == null || answers == null) return null;
  if (medicines.isEmpty) return const [];
  // Once the last day is over, the time changes nothing any more.
  final now = to.compareTo(ref.watch(todayProvider)) < 0
      ? to.addDays(1).wallAt(dayStartHour, 0)
      : ref.watch(minuteProvider);
  // Sorted by day first, or a month would go through every answer each day.
  final byDay = <LocalDay, List<Dose>>{};
  for (final a in answers) {
    (byDay[a.day] ??= []).add(a);
  }
  return [
    for (var d = from; d.compareTo(to) <= 0; d = d.addDays(1))
      ...dosesOn(
        d,
        medicines: medicines,
        schedules: schedules,
        doses: byDay[d] ?? const [],
        now: now,
      ),
  ];
}

final dayDosesProvider = Provider.autoDispose.family<List<DueDose>?, LocalDay>(
  (ref, day) => _dosesOf(ref, day, day),
);

/// The doses of all days in a stretch.
final daysDosesProvider = Provider.autoDispose.family<List<DueDose>?, DaySpan>(
  (ref, days) => _dosesOf(ref, days.from, days.to),
);

final _weekProvider = Provider.autoDispose<List<DueDose>?>((ref) {
  final today = ref.watch(todayProvider);
  return _dosesOf(ref, today.addDays(-6), today);
});

/// How the current day and the six before it went.
final weekDosesProvider = Provider.autoDispose<DoseCount?>((ref) {
  final doses = ref.watch(_weekProvider);
  return doses == null ? null : DoseCount(doses);
});

/// The doses of those days that you haven't marked, by day. The newest day
/// comes first, as you remember it best.
final openDosesProvider = Provider.autoDispose<Map<LocalDay, List<DueDose>>?>((
  ref,
) {
  final doses = ref.watch(_weekProvider);
  if (doses == null) return null;
  final open = openDoses(doses);
  return {
    for (final day in {for (final d in open.reversed) d.day})
      day: [
        for (final d in open)
          if (d.day == day) d,
      ],
  };
});

/// The day shown on Medicines. Goes back to the current day like the one on
/// Today does, except to the day of a reminder that you have just tapped.
final medicineDayProvider = NotifierProvider<MedicineDayNotifier, LocalDay>(
  MedicineDayNotifier.new,
);

class MedicineDayNotifier extends ShownDayNotifier {
  /// Your tap also brings the app back, and may be the first it hears of a new
  /// day. Either can come just after the tap, and must not undo it.
  static const _coming = Duration(seconds: 5);
  ({LocalDay day, DateTime at})? _tapped;

  @override
  LocalDay build() {
    final today = super.build();
    final tapped = _tapped;
    if (tapped == null) return today;
    final since = ref.read(nowProvider)().difference(tapped.at);
    return since.abs() < _coming ? tapped.day : today;
  }

  /// Shows the day that a tapped reminder is about, or the current one when it
  /// can't be read.
  void showFor(Reminder? reminder) {
    final now = ref.read(nowProvider)();
    final wall = Moment.fromLocal(now).wall;
    final today = LocalDay.ofWall(wall);
    final day = reminder?.dayShownAt(wall) ?? today;
    // After a flight west, its day may still be to come.
    state = day.compareTo(today) > 0 ? today : day;
    _tapped = (day: state, at: now);
  }

  @override
  void show(LocalDay day) {
    _tapped = null;
    super.show(day);
  }
}

/// What the phone allows.
final reminderAccessProvider = FutureProvider.autoDispose<ReminderAccess>((
  ref,
) {
  ref.watch(_resumesProvider);
  return ref.watch(remindersProvider).access();
});

/// Asks to show notifications, unless that is allowed already. A refusal shows
/// on Today and on Medicines, with the way to change it.
Future<void> askToShowReminders(Reminders phone) async {
  try {
    if (!(await phone.access()).allowed) await phone.askToShow();
  } catch (_) {
    // The medicines are saved. Medicines shows what the phone allows.
  }
}

/// True when you want to be reminded and the phone shows no notifications.
final remindersBlockedProvider = Provider.autoDispose<bool>((ref) {
  return ref.watch(runningMedicinesProvider).any((m) => m.remind) &&
      ref.watch(reminderAccessProvider).value?.allowed == false;
});

/// Keeps the phone's reminders in step with the medicines for as long as the
/// app runs: at the start, after every change, also one from a restore or a
/// reminder's button, when a new day begins, and when you come back. The value
/// says whether the last time failed.
final reminderKeeperProvider = NotifierProvider<ReminderKeeper, bool>(
  ReminderKeeper.new,
);

class ReminderKeeper extends Notifier<bool> {
  bool _running = false;
  bool _again = false;
  bool _all = true;

  @override
  bool build() {
    final db = ref.watch(medicineStoreProvider).db;
    final changes = db
        .tableUpdates(
          TableUpdateQuery.onAllTables([db.medicines, db.schedules, db.doses]),
        )
        .listen((_) => sync());
    ref.onDispose(changes.cancel);
    ref.listen(todayProvider, (_, _) => sync());
    ref.listen(_resumesProvider, (_, _) => sync());
    Future.microtask(sync);
    return false;
  }

  Future<void> sync() async {
    _again = true;
    if (_running) return;
    _running = true;
    try {
      while (_again && ref.mounted) {
        _again = false;
        try {
          await syncReminders(
            ref.read(medicineStoreProvider),
            ref.read(remindersProvider),
            now: ref.read(nowProvider),
            all: _all,
          );
          _all = false;
          if (ref.mounted) state = false;
        } catch (_) {
          _all = true;
          if (ref.mounted) state = true;
        }
      }
    } finally {
      _running = false;
    }
  }
}

/// The reminders you tap, with a number so that no two taps are the same.
final _reminderTapsProvider = StreamProvider<(int, Reminder?)>((ref) async* {
  var n = 0;
  await for (final reminder in ref.watch(remindersProvider).taps) {
    yield (++n, reminder);
  }
});

/// Called once, when the app starts. [open] shows the Medicines screen.
void followReminders(WidgetRef ref, VoidCallback open) {
  ref.listenManual(reminderKeeperProvider, (_, _) {});
  ref.listenManual(_reminderTapsProvider, (_, tap) {
    if (tap.value case (_, final reminder)) {
      ref.read(medicineDayProvider.notifier).showFor(reminder);
      open();
    }
  });
}
