import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/quick_items.dart';
import 'common.dart';
import 'energy_providers.dart';
import 'providers.dart';

/// The time in the day on Today that a tap stands for: null for now, or the same
/// time of day on an older day.
Moment? shownMomentOf(WidgetRef ref) {
  final day = ref.read(shownDayProvider);
  if (day == ref.read(todayProvider)) return null;
  final now = ref.read(nowProvider)();
  return Moment.fromPhoneWall(day.wallAt(now.hour, now.minute));
}

/// Logs with one tap, for Add and for the tiles on Today.
mixin QuickLog<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// Things tapped a moment ago, so that a shaky double tap logs once.
  final _justTapped = <String, Timer>{};

  @override
  void dispose() {
    for (final t in _justTapped.values) {
      t.cancel();
    }
    super.dispose();
  }

  Moment? get shownMoment => shownMomentOf(ref);

  /// Logs [q] at [chosen], or now without one.
  Future<void> log(QuickItem q, Moment? chosen) async {
    final key = '${q.tracker.id} ${q.title} ${q.detail}';
    if (_justTapped.containsKey(key)) return;
    _justTapped[key] = Timer(
      const Duration(milliseconds: 500),
      () => _justTapped.remove(key),
    );
    final messenger = ScaffoldMessenger.of(context);
    final now = ref.read(nowProvider)();
    final at = chosen ?? Moment.fromLocal(now);
    if (WhenField.isInFuture(at, now)) {
      return showMessage(messenger, WhenField.notYet);
    }
    final time = chosen == null ? '' : ' at ${formatTime(context, at.wall)}';
    final value = shortValue(q.tracker, q.number, q.words);
    final saved = await trySaving(
      messenger,
      () => ref
          .read(repositoryProvider)
          .addEntry(
            q.tracker,
            at: at,
            number: q.number,
            words: q.words,
            tags: q.tags,
            note: foodNote(q, ref.read(foodTrackerProvider).value),
          ),
    );
    if (saved != null) {
      showMessage(
        messenger,
        '${q.tracker.name}, $value added'
        '${toDay(at.day, LocalDay.ofWall(now))}$time',
        undo: saved.$2,
      );
    }
  }
}
