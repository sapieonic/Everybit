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
  const SyncState(this.stage, [this.problem]);
  final SyncStage stage;

  /// What went wrong the last time, or null.
  final HealthProblem? problem;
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

  int _active = 0;

  Future<HealthProblem?> _follow(
    Future<HealthProblem?> Function(void Function() onOlder) work,
  ) async {
    if (!ref.mounted) return null;
    _active++;
    // The last problem stays on screen until this try has an answer.
    if (state.stage == SyncStage.idle) {
      state = SyncState(SyncStage.reading, state.problem);
    }
    final problem = await work(() {
      if (ref.mounted) state = const SyncState(SyncStage.readingOlder);
    });
    _active--;
    if (ref.mounted && _active == 0) {
      state = SyncState(SyncStage.idle, problem);
    }
    return problem;
  }
}
