import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import 'common.dart';
import 'providers.dart';

// What you can do with a whole tracker, from its row in Trackers and from its
// form. Each returns whether it was done.

Future<bool> deleteTracker(
  BuildContext context,
  WidgetRef ref,
  Tracker t,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final done = await trySaving(
    messenger,
    () => ref.read(repositoryProvider).deleteTracker(t),
  );
  if (done == null) return false;
  showMessage(
    messenger,
    done.kept
        ? '${t.name} deleted. Its entries stay in your history.'
        : '${t.name} deleted',
    undo: done.undo,
  );
  return true;
}

Future<bool> bringBackTracker(
  BuildContext context,
  WidgetRef ref,
  Tracker t,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final undo = await trySaving(
    messenger,
    () => ref.read(repositoryProvider).bringBackTracker(t),
  );
  if (undo == null) return false;
  showMessage(messenger, '${t.name} is back', undo: undo);
  return true;
}

/// Deletes a tracker and all its entries, after asking.
Future<bool> deleteTrackerForGood(
  BuildContext context,
  WidgetRef ref,
  Tracker t,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final repo = ref.read(repositoryProvider);
  final read = await trySaving(
    messenger,
    () async =>
        (entries: await repo.entriesOf(t.id), backup: await repo.lastBackup()),
  );
  if (read == null || !context.mounted) return false;
  final (:entries, :backup) = read;
  final answer = await showDialog<_Answer>(
    context: context,
    builder: (_) => _ForGoodDialog(
      t,
      entries: entries,
      backup: backup,
      today: ref.read(todayProvider),
    ),
  );
  if (answer == _Answer.backUp && context.mounted) context.go('/data');
  if (answer != _Answer.delete) return false;
  final undo = await trySaving(messenger, () => repo.deleteForGood(t));
  if (undo == null) return false;
  showMessage(
    messenger,
    entries.isEmpty
        ? '${t.name} deleted for good'
        : '${t.name} and its ${_entries(entries.length)} deleted for good',
    undo: undo,
  );
  return true;
}

/// "1 entry", "3 entries".
String _entries(int n) => counted(n, 'entry', 'entries');

enum _Answer { backUp, delete }

class _ForGoodDialog extends StatelessWidget {
  const _ForGoodDialog(
    this.tracker, {
    required this.entries,
    required this.backup,
    required this.today,
  });
  final Tracker tracker;
  final List<Entry> entries;

  /// When the last backup was made, or null without one.
  final DateTime? backup;
  final LocalDay today;

  /// Those that no backup has as they are now.
  int get _notInBackup => entries
      .where((e) => backup == null || e.updatedAt.isAfter(backup!))
      .length;

  @override
  Widget build(BuildContext context) {
    final n = entries.length;
    final missing = _notInBackup;
    final backup = this.backup;
    return AlertDialog(
      scrollable: true,
      title: Text('Delete ${tracker.name} for good?'),
      // The buttons come after the text, not below it in a place of their own.
      // With large text on a small phone, that would hide what you lose.
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            n == 0
                ? 'It has no entries, so nothing you logged is lost.'
                : 'This also deletes its ${n == 1 ? 'one entry' : _entries(n)}, from your days and from '
                      'Week, Month and Trends. Only a backup could bring '
                      '${n == 1 ? 'it' : 'them'} back, and '
                      '${switch (backup) {
                        null => 'you haven’t made one yet.',
                        final at when missing > 0 => 'your last one, from ${_date(at)}, doesn’t have ${missing == n ? (n == 1 ? 'it' : 'them') : '$missing of them'}.',
                        final at => 'your last one is from ${_date(at)}.',
                      }}',
          ),
          const SizedBox(height: 16),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            overflowAlignment: OverflowBarAlignment.end,
            spacing: 8,
            overflowSpacing: 4,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              if (missing > 0)
                TextButton(
                  onPressed: () => Navigator.pop(context, _Answer.backUp),
                  child: const Text('Back up first'),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(context, _Answer.delete),
                child: const Text('Delete for good'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _date(DateTime at) => formatDate(at.toLocal(), now: today.date);
}
