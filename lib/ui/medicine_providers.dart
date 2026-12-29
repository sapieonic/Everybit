import 'dart:async';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/medicine_store.dart';
import '../data/reminder_sync.dart';
import '../domain/day.dart';
import '../domain/doses.dart';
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

/// How the current day and the six before it went.
final weekDosesProvider = Provider.autoDispose<DoseCount?>((ref) {
  final today = ref.watch(todayProvider);
  final doses = _dosesOf(ref, today.addDays(-6), today);
  return doses == null ? null : DoseCount(doses);
});

/// The day shown on Medicines. Goes back to the current day like the one on
/// Today does.
final medicineDayProvider = NotifierProvider<ShownDayNotifier, LocalDay>(
  ShownDayNotifier.new,
);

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

/// Counts the taps on a reminder, the one that started the app included.
final _reminderTapsProvider = StreamProvider<int>((ref) async* {
  final phone = ref.watch(remindersProvider);
  var n = 0;
  if (await phone.openedApp()) yield ++n;
  await for (final _ in phone.taps) {
    yield ++n;
  }
});

/// Called once, when the app starts. [open] shows the Medicines screen.
void followReminders(WidgetRef ref, VoidCallback open) {
  ref.listenManual(reminderKeeperProvider, (_, _) {});
  ref.listenManual(_reminderTapsProvider, (_, tap) {
    if (!tap.hasValue) return;
    ref.read(medicineDayProvider.notifier).show(ref.read(todayProvider));
    open();
  });
}
