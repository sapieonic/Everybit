import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/health_store.dart';
import '../data/health_sync.dart';
import '../domain/health.dart';
import '../domain/health_connection.dart';
import '../platform/health_source.dart';
import 'providers.dart';

final healthStoreProvider = Provider(
  (ref) => HealthStore(ref.watch(repositoryProvider).db),
);
final healthSourceProvider = Provider<HealthSource>(
  (ref) => PhoneHealthSource(),
);

/// Null until you connect.
final healthConnectionProvider = StreamProvider<HealthConnection?>(
  (ref) => ref.watch(healthStoreProvider).watchConnection(),
);
final healthLastSyncProvider = StreamProvider<DateTime?>(
  (ref) => ref.watch(healthStoreProvider).watchLastSync(),
);
final latestReadingsProvider = StreamProvider<Map<HealthKind, DateTime>>(
  (ref) => ref.watch(healthStoreProvider).watchLatest(),
);

/// The app you connected, when not one reading of it has ever arrived. Null
/// before the first look is over, and once there was any.
final silentAppProvider = NotifierProvider<_SilentApp, String?>(_SilentApp.new);

class _SilentApp extends Notifier<String?> {
  @override
  String? build() {
    final connection = ref.watch(healthConnectionProvider).value;
    if (connection == null || connection.seen.containsKey(connection.app)) {
      return null;
    }
    final readings = ref.watch(latestReadingsProvider).value;
    if (readings == null || readings.isNotEmpty) return null;
    final (isLooking, hasProblem) = ref.watch(
      healthSyncProvider.select(
        (s) => (s.stage != SyncStage.idle, s.problem != null),
      ),
    );
    final hasLooked = ref.watch(healthLastSyncProvider).value != null;
    // Older days may still have something. Until then it stays as it was, so
    // that the card doesn't come and go with every sync.
    final isSilent = isLooking
        ? stateOrNull == connection.app
        : hasLooked || hasProblem;
    return isSilent ? connection.app : null;
  }
}

/// What Health Connect allows right now, for the connect screen. Looked up
/// again when you come back from the store or from the settings.
final healthAccessProvider = FutureProvider.autoDispose<HealthAccess>((ref) {
  final life = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(life.dispose);
  return ref.watch(healthSourceProvider).access();
});

enum SyncStage {
  idle,

  /// Reading what is new.
  reading,

  /// The recent days are done, and older ones follow.
  readingOlder,
}

class SyncState {
  const SyncState(this.stage, {this.problem, this.failed = const {}});
  final SyncStage stage;

  /// What went wrong the last time, or null.
  final HealthProblem? problem;

  /// The kinds that could not be read, when the others could.
  final Set<HealthKind> failed;
}

/// Keeps the saved copy fresh: when the app opens, and each time you come back
/// to it. Nothing waits for it. Screens show the saved numbers and refresh by
/// themselves.
final healthSyncProvider = NotifierProvider<HealthSyncNotifier, SyncState>(
  HealthSyncNotifier.new,
);

class HealthSyncNotifier extends Notifier<SyncState> {
  late HealthSync _sync;

  @override
  SyncState build() {
    _sync = HealthSync(
      ref.watch(healthSourceProvider),
      ref.watch(healthStoreProvider),
      now: ref.watch(nowProvider),
    );
    // Health Connect only answers while the app is on screen.
    final life = AppLifecycleListener(onResume: sync);
    ref.onDispose(life.dispose);
    Future.microtask(sync);
    return const SyncState(SyncStage.idle);
  }

  /// Reads what is new. Skipped within a few minutes of the last time, unless
  /// you asked for it with [force].
  Future<HealthProblem?> sync({bool force = false}) async {
    if (!ref.mounted) return null;
    if (await ref.read(healthStoreProvider).connection() == null) return null;
    return _follow((onOlder) => _sync.run(force: force, onOlder: onOlder));
  }

  /// Asks Android for data from before the last 30 days, and reads it if you
  /// allow that. False if you didn't.
  Future<bool> addOlder() async {
    final source = ref.read(healthSourceProvider);
    await source.requestHistory();
    final allowed = (await source.access()).history == HistoryAccess.on;
    if (allowed) sync(force: true).ignore();
    return allowed;
  }

  /// Uses the data of another app from now on. Done as soon as the recent days
  /// are in; older ones follow.
  Future<HealthProblem?> switchTo(String app) {
    final done = Completer<HealthProblem?>();
    void finish(HealthProblem? problem) {
      if (!done.isCompleted) done.complete(problem);
    }

    _follow(
      (onOlder) => _sync.switchTo(
        app,
        onOlder: () {
          onOlder();
          finish(null);
        },
      ),
    ).then(finish, onError: (_) => finish(HealthProblem.failed));
    return done.future;
  }

  /// Stops a change to another app that is still reading. False when it is too
  /// late, and the change is about to be done.
  bool cancelSwitch() => _sync.cancelSwitch();

  /// Starts the connection with what you just allowed.
  Future<void> connect(HealthAccess access) async {
    await ref
        .read(healthStoreProvider)
        .saveAccess(
          supported: access.supported,
          granted: access.granted,
          history: access.history,
        );
    // Not waited for: the first read can take a while.
    sync(force: true).ignore();
  }

  /// How many calls wait for new data, and how many only for older days.
  int _new = 0, _older = 0;

  void _show() {
    if (!ref.mounted) return;
    state = SyncState(
      _new > 0
          ? SyncStage.reading
          : _older > 0
          ? SyncStage.readingOlder
          : SyncStage.idle,
      // The last problem stays on screen until this try has an answer.
      problem: _new > 0 ? state.problem : _sync.problem,
      failed: _new > 0 ? state.failed : _sync.failed,
    );
  }

  Future<HealthProblem?> _follow(
    Future<HealthProblem?> Function(void Function() onOlder) work,
  ) async {
    if (!ref.mounted) return null;
    var older = false;
    _new++;
    _show();
    try {
      return await work(() {
        older = true;
        _new--;
        _older++;
        _show();
      });
    } finally {
      older ? _older-- : _new--;
      _show();
    }
  }
}
