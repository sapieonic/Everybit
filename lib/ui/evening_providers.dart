import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/evening_store.dart';
import '../data/evening_sync.dart';
import '../domain/day.dart';
import '../domain/evening_reminder.dart';
import '../platform/evening_reminders.dart';
import '../platform/notifications.dart' show ReminderAccess;
import 'insight_providers.dart';
import 'medicine_providers.dart' show minuteProvider;
import 'providers.dart';
import 'sync_keeper.dart';

final eveningStoreProvider = Provider(
  (ref) => EveningStore(ref.watch(repositoryProvider).db),
);
final eveningRemindersProvider = Provider<EveningReminders>(
  (ref) => const PhoneEveningReminders(),
);

/// What you chose, or null while it is being read.
final eveningChoiceProvider = Provider.autoDispose<EveningChoice?>((ref) {
  final saved = ref.watch(preferenceProvider(EveningChoice.key));
  return saved.hasValue ? EveningChoice.decode(saved.value) : null;
});

/// What the phone allows this reminder. Medicines can differ, as you can turn
/// off each kind by itself.
final eveningAccessProvider = FutureProvider.autoDispose<ReminderAccess>((ref) {
  ref.watch(resumesProvider);
  return ref.watch(eveningRemindersProvider).access();
});

/// Keeps the phone's evening reminders in step with what you chose and logged,
/// also after a restore, an undo or a tap on the widget.
final eveningKeeperProvider = NotifierProvider<EveningKeeper, bool>(
  EveningKeeper.new,
);

class EveningKeeper extends SyncKeeper {
  @override
  Stream<void> changes() => ref.watch(eveningStoreProvider).changes;

  @override
  Future<void> syncOnce({required bool all}) => syncEvenings(
    ref.read(eveningStoreProvider),
    ref.read(eveningRemindersProvider),
    now: ref.read(nowProvider),
    all: all,
  );
}

/// When a reminder with [choice] next comes, as the clock on the wall will show
/// it, and whether today needs none because you have logged. Null while that is
/// being read.
final nextEveningProvider = Provider.autoDispose
    .family<({DateTime at, bool logged})?, EveningChoice>((ref, choice) {
      final now = ref.watch(minuteProvider);
      final today = LocalDay.ofWall(now);
      final trackers = ref.watch(trackersProvider).value;
      final entries = ref.watch(dayEntriesProvider(today)).value;
      if (trackers == null || entries == null) return null;
      final done = choice.isDone({
        for (final e in entries) e.trackerId,
      }, trackers);
      final times = [
        for (final r in planEvenings(
          choice.copyWith(on: true),
          done: {if (done) today},
          now: now,
        ))
          r.next(now)!,
      ]..sort();
      return (at: times.first, logged: done);
    });

/// The reminders you tap, with a number so that no two taps are the same.
final _tapsProvider = StreamProvider<(int, EveningReminder)>((ref) async* {
  var n = 0;
  await for (final r in ref.watch(eveningRemindersProvider).taps) {
    yield (++n, r);
  }
});

/// Called once, when the app starts. [open] shows the place to log on the day
/// that Today now shows. With a tracker, that is its own form, as it is the only
/// one you picked that has no entry yet.
void followEvenings(WidgetRef ref, void Function(Tracker?) open) {
  ref.listenManual(eveningKeeperProvider, (_, _) {});
  ref.listenManual(_tapsProvider, (_, tap) async {
    final reminder = tap.value?.$2;
    if (reminder == null) return;
    final now = Moment.fromLocal(ref.read(nowProvider)()).wall;
    final about = reminder.dayShownAt(now);
    // It leaves the screen when its day ends, so this is an old tap that Android
    // gave the app again. The hour is for one tapped at the very end.
    if (now.isAfter(reminder.endOf(about).add(const Duration(hours: 1)))) {
      return;
    }
    // Just after 04:00 the tap can come before the app hears of the new day, and
    // the day that ended would still count as today.
    ref.invalidate(todayProvider);
    ref.read(todayPageProvider.notifier).openTapped(about);
    final day = ref.read(todayPageProvider).day;
    var left = const <Tracker>[];
    try {
      left = await ref.read(eveningStoreProvider).openOn(day);
    } catch (_) {
      // Add has them all.
    }
    open(left.length == 1 ? left.single : null);
  });
}
