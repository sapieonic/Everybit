import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../backup/backup_service.dart';
import '../data/database.dart';
import '../data/repository.dart';
import '../domain/day.dart';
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
    _timer = Timer(
      DateTime(
        next.year,
        next.month,
        next.day,
        dayStartHour,
        0,
        1,
      ).difference(now),
      _refresh,
    );
    return today;
  }
}

/// The day shown on Today. Goes back to the current day whenever that changes.
final shownDayProvider = NotifierProvider<ShownDayNotifier, LocalDay>(
  ShownDayNotifier.new,
);

class ShownDayNotifier extends Notifier<LocalDay> {
  /// After this long away, you expect Today to mean today.
  static const _away = Duration(minutes: 5);
  DateTime? _left;

  @override
  LocalDay build() {
    final now = ref.read(nowProvider);
    final life = AppLifecycleListener(
      onHide: () => _left = now(),
      onShow: () {
        final left = _left;
        if (left != null && now().difference(left) >= _away) {
          state = ref.read(todayProvider);
        }
      },
    );
    ref.onDispose(life.dispose);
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
final lastBackupProvider = StreamProvider<DateTime?>(
  (ref) => ref.watch(repositoryProvider).watchLastBackup(),
);
final firstEntryProvider = StreamProvider<DateTime?>(
  (ref) => ref.watch(repositoryProvider).watchFirstEntrySaved(),
);

/// True once a week has gone by without a backup, if there is anything to lose.
final backupDueProvider = Provider<bool>((ref) {
  final first = ref.watch(firstEntryProvider).value;
  if (first == null || !ref.watch(lastBackupProvider).hasValue) return false;
  ref.watch(todayProvider);
  final since = ref.watch(lastBackupProvider).value ?? first;
  return ref.read(nowProvider)().difference(since) >= const Duration(days: 7);
});
