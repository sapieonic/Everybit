import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../backup/backup_service.dart';
import '../data/database.dart';
import '../data/draft_store.dart';
import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/period.dart';
import '../platform/backup_files.dart';

/// Set in main.dart once the database is open.
final repositoryProvider = Provider<Repository>(
  (ref) => throw UnimplementedError('Set when the app starts'),
);
final backupFilesProvider = Provider<BackupFiles>((ref) => PhoneBackupFiles());
final backupServiceProvider = Provider(
  (ref) => BackupService(ref.watch(repositoryProvider)),
);

/// The clock. Tests replace it.
final nowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The current day. Moves on by itself at 04:00, and is checked again when you
/// come back to the app.
final todayProvider = NotifierProvider<TodayNotifier, LocalDay>(
  TodayNotifier.new,
);

class TodayNotifier extends Notifier<LocalDay> {
  Timer? _timer;

  @override
  LocalDay build() {
    final life = AppLifecycleListener(onResume: _refresh);
    ref.onDispose(() {
      life.dispose();
      _timer?.cancel();
    });
    return _current();
  }

  void _refresh() => state = _current();

  LocalDay _current() {
    final now = ref.read(nowProvider)();
    final today = LocalDay.ofWall(now);
    final next = today.addDays(1).date;
    _timer?.cancel();
    final left = DateTime(
      next.year,
      next.month,
      next.day,
      dayStartHour,
      0,
      1,
    ).difference(now);
    // Nothing tells the app when the clock moves to another time zone, so it
    // looks every minute.
    const minute = Duration(minutes: 1);
    _timer = Timer(left < minute ? left : minute, _refresh);
    return today;
  }
}

/// Counts the times you came back after a while away. By then you expect Today
/// to mean today and Add to mean now, whatever was chosen before.
final returnsProvider = NotifierProvider<ReturnsNotifier, int>(
  ReturnsNotifier.new,
);

class ReturnsNotifier extends Notifier<int> {
  static const _away = Duration(minutes: 5);
  DateTime? _left;

  @override
  int build() {
    final now = ref.read(nowProvider);
    final life = AppLifecycleListener(
      onHide: () => _left = now(),
      onShow: () {
        final left = _left;
        if (left != null && now().difference(left) >= _away) state++;
      },
    );
    ref.onDispose(life.dispose);
    return 0;
  }
}

/// Counts the times you came back to the app, from another app or from the
/// phone's settings. Time and permissions may have changed by then.
final resumesProvider = NotifierProvider<ResumesNotifier, int>(
  ResumesNotifier.new,
);

class ResumesNotifier extends Notifier<int> {
  @override
  int build() {
    final life = AppLifecycleListener(onResume: () => state++);
    ref.onDispose(life.dispose);
    return 0;
  }
}

/// The day of a reminder that you have just tapped. Your tap also brings the app
/// back, and may be the first it hears of a new day. Either can come just after
/// the tap, and must not undo it.
class TappedDay {
  TappedDay(this.day, this._at);
  final LocalDay day;
  final DateTime _at;

  bool isFresh(DateTime now) =>
      now.difference(_at).abs() < const Duration(seconds: 5);

  /// Never after the current day: after a flight west, the day of a reminder may
  /// still be to come.
  factory TappedDay.notAfterToday(LocalDay day, DateTime now) {
    final today = LocalDay.ofWall(Moment.fromLocal(now).wall);
    return TappedDay(day.compareTo(today) > 0 ? today : day, now);
  }
}

/// How much time the Today tab shows at once.
enum TodayView {
  day('Day', null),
  week('Week', PeriodKind.week),
  month('Month', PeriodKind.month);

  const TodayView(this.label, this.period);
  final String label;
  final PeriodKind? period;
}

/// What the Today tab shows: [day] itself, or the week or month around it.
typedef TodayPage = ({TodayView view, LocalDay day});

/// Goes back to the current day whenever that changes, and when you return
/// after a while.
final todayPageProvider = NotifierProvider<TodayPageNotifier, TodayPage>(
  TodayPageNotifier.new,
);

class TodayPageNotifier extends Notifier<TodayPage> {
  @override
  TodayPage build() {
    ref.watch(returnsProvider);
    _before = null;
    final today = ref.watch(todayProvider);
    final tapped = _tapped;
    final fresh = tapped?.isFresh(ref.read(nowProvider)()) ?? false;
    return (view: TodayView.day, day: fresh ? tapped!.day : today);
  }

  TappedDay? _tapped;

  /// Opens the day that a tapped reminder is about.
  void openTapped(LocalDay day) {
    // Not by todayProvider, which may not have heard of a new day yet.
    final tapped = TappedDay.notAfterToday(day, ref.read(nowProvider)());
    _before = null;
    state = (view: TodayView.day, day: tapped.day);
    _tapped = tapped;
  }

  /// The week or month that the shown day was opened from.
  TodayPage? _before;

  /// Whether Back has a view to go to, rather than leaving the app.
  bool get canGoBack => state.view != TodayView.day || _before != null;

  /// From a day to the week or month you opened it from, and from there to
  /// the day view.
  void goBack() {
    final before = _before;
    before == null ? show(TodayView.day) : state = before;
    _before = null;
  }

  LocalDay _notAfterToday(LocalDay day) {
    final today = ref.read(todayProvider);
    return day.compareTo(today) > 0 ? today : day;
  }

  /// Opens [day] in the day view.
  void openDay(LocalDay day) {
    _before = _tapped = null;
    state = (view: TodayView.day, day: _notAfterToday(day));
  }

  /// Opens a day of the week or month on the screen. Back returns there.
  void openDayFromHere(LocalDay day) {
    final here = state;
    openDay(day);
    _before = here;
  }

  /// Shows the same days in another view.
  void show(TodayView view) {
    _before = _tapped = null;
    state = (view: view, day: state.day);
  }

  /// Day, week, month, and day again.
  void showNext() =>
      show(TodayView.values[(state.view.index + 1) % TodayView.values.length]);

  /// Stays in the same view.
  void moveTo(LocalDay day) {
    _tapped = null;
    state = (view: state.view, day: _notAfterToday(day));
  }
}

/// The day that Add logs to: the one in the day view. A week or a month is no
/// single day, so there it is the current one.
final shownDayProvider = Provider<LocalDay>((ref) {
  final page = ref.watch(todayPageProvider);
  return page.view == TodayView.day ? page.day : ref.watch(todayProvider);
});

/// A day that a screen shows. Goes back to the current day like the one on
/// Today does.
class ShownDayNotifier extends Notifier<LocalDay> {
  @override
  LocalDay build() {
    ref.watch(returnsProvider);
    return ref.watch(todayProvider);
  }

  void show(LocalDay day) {
    final today = ref.read(todayProvider);
    state = day.compareTo(today) > 0 ? today : day;
  }
}

final trackersProvider = StreamProvider<List<Tracker>>(
  (ref) => ref.watch(repositoryProvider).watchTrackers(),
);
final usualsProvider = StreamProvider<List<Usual>>(
  (ref) => ref.watch(repositoryProvider).watchUsuals(),
);
final dayEntriesProvider = StreamProvider.autoDispose
    .family<List<Entry>, LocalDay>(
      (ref, day) => ref.watch(repositoryProvider).watchDay(day),
    );

/// The newest entry of a tracker, by its ID.
final lastEntryProvider = StreamProvider.autoDispose.family<Entry?, String>(
  (ref, id) => ref.watch(repositoryProvider).watchLastEntry(id),
);
final entryCountsProvider = StreamProvider<Map<String, int>>(
  (ref) => ref.watch(repositoryProvider).watchEntryCounts(),
);
final lastBackupProvider = StreamProvider<DateTime?>(
  (ref) => ref.watch(repositoryProvider).watchLastBackup(),
);
final firstSavedProvider = StreamProvider<DateTime?>(
  (ref) => ref.watch(repositoryProvider).watchFirstSaved(),
);

/// True once a week has gone by without a backup, if there is anything to lose.
final backupDueProvider = Provider<bool>((ref) {
  final first = ref.watch(firstSavedProvider).value;
  if (first == null || !ref.watch(lastBackupProvider).hasValue) return false;
  ref.watch(todayProvider);
  final since = ref.watch(lastBackupProvider).value ?? first;
  return ref.read(nowProvider)().difference(since) >= const Duration(days: 7);
});

final draftStoreProvider = Provider(
  (ref) =>
      DraftStore(ref.watch(repositoryProvider).db, now: ref.watch(nowProvider)),
);

/// Removes what is only kept for a day, once that day is over: deleted entries
/// and unfinished forms. If the app is closed then, at the next start.
final forgetOldProvider = Provider<void>((ref) {
  final repo = ref.watch(repositoryProvider);
  final drafts = ref.watch(draftStoreProvider);
  final now = ref.watch(nowProvider);
  void forget() {
    // If it fails, the next time does it.
    repo.forgetDeleted().ignore();
    drafts.forgetOld().ignore();
  }

  Timer? timer;
  final next = repo.watchNextToForget().listen((at) {
    timer?.cancel();
    timer = at == null
        ? null
        // A little later, as a timer may be a moment early.
        : Timer(at.difference(now()) + const Duration(seconds: 1), forget);
  });
  // A timer stands still while the phone sleeps.
  final life = AppLifecycleListener(onResume: forget);
  ref.onDispose(() {
    timer?.cancel();
    next.cancel();
    life.dispose();
  });
  forget();
});

/// Reads [provider] before it is needed, and keeps it. Doesn't draw the screen
/// again when it arrives, as nothing of it shows yet.
void loadAhead(WidgetRef ref, ProviderListenable<Object?> provider) {
  ref.watch(provider.select((_) => null));
}
