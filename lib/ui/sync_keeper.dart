import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// Keeps one kind of reminder in step with what is saved, for as long as the app
/// runs: at the start, after every change, when a new day begins, and when you
/// come back. The value says whether the last time failed.
abstract class SyncKeeper extends Notifier<bool> {
  bool _running = false;
  bool _again = false;
  bool _all = true;

  /// Fires when something was saved that the reminders depend on.
  Stream<void> changes();

  /// With [all], also sets those again that look right.
  Future<void> syncOnce({required bool all});

  @override
  bool build() {
    final listening = changes().listen((_) => sync());
    ref.onDispose(listening.cancel);
    ref.listen(todayProvider, (_, _) => sync());
    ref.listen(resumesProvider, (_, _) => sync());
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
          await syncOnce(all: _all);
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
