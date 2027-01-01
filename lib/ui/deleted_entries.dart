import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import 'common.dart';
import 'providers.dart';
import 'tracker_icon.dart';

final _deletedProvider = StreamProvider.autoDispose
    .family<List<DeletedEntry>, LocalDay>(
      (ref, day) => ref.watch(repositoryProvider).watchDeleted(day),
    );

/// A quiet line under the entries of [day] while one of them can still come
/// back.
class DeletedEntriesLine extends ConsumerWidget {
  const DeletedEntriesLine(this.day, {super.key});
  final LocalDay day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deleted = ref.watch(_deletedProvider(day)).value ?? const [];
    if (deleted.isEmpty) return const SizedBox();
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        icon: const Icon(Icons.restore_rounded),
        label: Text(
          deleted.length == 1
              ? '1 deleted entry'
              : '${deleted.length} deleted entries',
        ),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          // Or a message with Undo would lie on top of it.
          useRootNavigator: true,
          isScrollControlled: true,
          useSafeArea: true,
          showDragHandle: true,
          builder: (_) => _DeletedSheet(day, ScaffoldMessenger.of(context)),
        ),
      ),
    );
  }
}

class _DeletedSheet extends ConsumerWidget {
  const _DeletedSheet(this.day, this.messenger);
  final LocalDay day;
  final ScaffoldMessengerState messenger;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final trackers = {
      for (final t in ref.watch(trackersProvider).value ?? const <Tracker>[])
        t.id: t,
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(sides, 0, sides, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Deleted entries', style: text.titleLarge),
          const SizedBox(height: 4),
          Text(
            'You can bring an entry back for 24 hours. After that it is gone '
            'for good.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 12),
          RowsCard(
            rows: [
              for (final d
                  in ref.watch(_deletedProvider(day)).value ?? const [])
                if (trackers[d.trackerId] case final t?)
                  _DeletedRow(
                    d,
                    t,
                    onBringBack: () => _bringBack(context, ref, d, t),
                  ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _bringBack(
    BuildContext context,
    WidgetRef ref,
    DeletedEntry d,
    Tracker t,
  ) async {
    final repo = ref.read(repositoryProvider);
    // The message shows below the sheet.
    Navigator.pop(context);
    final undo = await trySaving(messenger, () => repo.bringBackEntry(d));
    if (undo == null) return;
    showMessage(
      messenger,
      '${t.name}, ${shortValue(t, d.number, d.words)} is back',
      undo: undo,
    );
  }
}

class _DeletedRow extends StatelessWidget {
  const _DeletedRow(this.deleted, this.tracker, {required this.onBringBack});
  final DeletedEntry deleted;

  /// As it is now.
  final Tracker tracker;
  final VoidCallback onBringBack;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final d = deleted;
    final fits = Repository.stillFits(d, tracker);
    // In the words of the tracker as it was, whatever it counts in now.
    final before = tracker.copyWith(type: d.type, unit: Value(d.unit));
    final wall = Moment(d.at, Duration(minutes: d.offsetMinutes)).wall;
    final time = formatTime(context, wall);
    final what = '${tracker.name}, ${formatValue(before, d.number, d.words)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TrackerIcon(tracker, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(time, style: text.bodySmall),
                    Text(what, style: text.bodyMedium),
                    if (d.tags.isNotEmpty || d.note != null)
                      Text(
                        [
                          if (d.tags.isNotEmpty) d.tags.join(', '),
                          ?d.note,
                        ].join(' · '),
                        style: text.bodySmall,
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (fits)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onBringBack,
                // Or every row would sound the same.
                child: Text(
                  'Bring back',
                  semanticsLabel: 'Bring back $what, at $time',
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 6, 0, 8),
              child: Text(
                '${tracker.name} has been changed since, so this would say '
                'something else now. You can log it again yourself.',
                style: text.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}
