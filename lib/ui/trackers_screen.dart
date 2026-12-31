import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import '../domain/units.dart';
import 'common.dart';
import 'evening_providers.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_actions.dart';
import 'tracker_icon.dart';

/// "Amount in ml, at least 2 L a day".
String describe(Tracker t) {
  final base = t.type == TrackerType.amount && t.unit != null
      ? 'Amount in ${unitFor(2, t.unit!)}'
      : t.type.label;
  final goal = t.goalKind == null
      ? ''
      : ', ${t.goalKind!.label.toLowerCase()} '
            '${formatAmount(t.goalValue!, t.unit)}'
            // Not of a weight, which isn't more after two days.
            '${showsLatest(t) ? '' : ' a day'}';
  return '$base$goal';
}

class TrackersScreen extends ConsumerStatefulWidget {
  const TrackersScreen({super.key});

  @override
  ConsumerState<TrackersScreen> createState() => _TrackersScreenState();
}

class _TrackersScreenState extends ConsumerState<TrackersScreen> {
  /// The order you have just made, until the saved one arrives. Without it, the
  /// row you let go of would jump back for a moment.
  List<Tracker>? _moved;

  /// What the row of the evening reminder says about it.
  String _evening() {
    final choice = ref.watch(eveningChoiceProvider);
    if (choice == null) return '';
    if (!choice.on) return 'Off. It can remind you to log.';
    if (ref.watch(eveningAccessProvider).value?.allowed == false) {
      return 'Your phone blocks reminders';
    }
    if (ref.watch(eveningKeeperProvider)) return 'It could not be set';
    final picked = choice.pickedIn(ref.watch(trackersProvider).value ?? []);
    return 'At ${formatClock(context, choice.at)}, unless you have logged'
        '${picked.isEmpty ? '' : ' what you picked'}';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(trackersProvider, (_, _) => setState(() => _moved = null));
    final trackers = ref.watch(trackersProvider).value;
    final counts = ref.watch(entryCountsProvider).value;
    final text = Theme.of(context).textTheme;
    if (trackers == null || counts == null) return const SizedBox();
    final active =
        _moved ??
        [
          for (final t in trackers)
            if (!t.hidden) t,
        ];
    final deleted = [
      for (final t in trackers)
        // Without entries, it is only kept in case one comes back.
        if (t.hidden && counts.containsKey(t.id)) t,
    ];
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(sides, 16, sides, 0),
          sliver: SliverList.list(
            children: [
              const ScreenTitle('Trackers'),
              const _LinkRow(
                glyph: Glyph.pill,
                title: 'Medicines',
                detail: 'Doses, times and reminders',
                path: '/medicines',
              ),
              const SizedBox(height: TileGrid.gap),
              _LinkRow(
                glyph: Glyph.alarm,
                title: 'Evening reminder',
                detail: _evening(),
                path: '/evening',
              ),
              const SizedBox(height: 12),
              if (active.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(4),
                  child: Text('Make a tracker for anything you want to log.'),
                ),
              if (active.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    'Hold a tracker and drag it to change the order.',
                    style: text.bodySmall,
                  ),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: sides),
          sliver: SliverReorderableList(
            itemCount: active.length,
            onReorderStart: (_) => HapticFeedback.mediumImpact(),
            onReorderItem: (from, to) => _move(active, from, to),
            proxyDecorator: (child, _, _) => Material(
              elevation: 6,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
            itemBuilder: (context, i) => ReorderableDelayedDragStartListener(
              key: ValueKey(active[i].id),
              index: i,
              child: _cardRow(context, active, i),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(sides, 14, sides, belowList),
          sliver: SliverList.list(
            children: [
              OutlinedButton.icon(
                onPressed: () => context.push('/tracker'),
                icon: const Icon(Icons.add_rounded),
                label: const Text('New tracker'),
              ),
              if (deleted.isNotEmpty) ...[
                const SectionTitle(
                  'Deleted',
                  detail: 'Their entries stay in your history.',
                ),
                RowsCard(rows: [for (final t in deleted) _row(context, t)]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// One row of what looks like a single card, as in [RowsCard]. A row that can
  /// be dragged needs a background of its own.
  Widget _cardRow(BuildContext context, List<Tracker> active, int i) {
    const round = Radius.circular(24);
    return Material(
      color: Palette.of(context).card,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.vertical(
        top: i == 0 ? round : Radius.zero,
        bottom: i == active.length - 1 ? round : Radius.zero,
      ),
      child: Column(
        children: [
          if (i > 0) const Divider(height: 1, indent: 14),
          _row(context, active[i], active: active),
        ],
      ),
    );
  }

  Future<void> _move(List<Tracker> active, int from, int to) async {
    if (from == to) return;
    final messenger = ScaffoldMessenger.of(context);
    final now = [...active];
    final t = now.removeAt(from);
    now.insert(to, t);
    setState(() => _moved = now);
    final undo = await trySaving(
      messenger,
      () => ref.read(repositoryProvider).reorderTrackers([
        for (final t in now) t.id,
      ]),
    );
    if (undo != null) {
      showMessage(
        messenger,
        '${t.name} moved ${to < from ? 'up' : 'down'}',
        undo: undo,
      );
    } else if (mounted) {
      setState(() => _moved = null);
    }
  }

  /// With [active], the row can move among those.
  Widget _row(BuildContext context, Tracker t, {List<Tracker>? active}) {
    void edit() => context.push('/tracker/${t.id}');
    MenuItemButton item(IconData icon, String label, VoidCallback onPressed) =>
        MenuItemButton(
          leadingIcon: Icon(icon),
          onPressed: onPressed,
          child: Text(label),
        );
    final at = active?.indexOf(t) ?? -1;
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      minTileHeight: 68,
      leading: TrackerIcon(t),
      title: WholeWords(t.name, style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(describe(t), style: Theme.of(context).textTheme.bodySmall),
      onTap: edit,
      trailing: MenuAnchor(
        // Above the tab bar, and above a message with Undo.
        useRootOverlay: true,
        menuChildren: [
          item(Icons.edit_outlined, 'Edit', edit),
          if (active != null) ...[
            if (at > 0)
              item(
                Icons.arrow_upward_rounded,
                'Move up',
                () => _move(active, at, at - 1),
              ),
            if (at < active.length - 1)
              item(
                Icons.arrow_downward_rounded,
                'Move down',
                () => _move(active, at, at + 1),
              ),
          ],
          if (t.hidden) ...[
            item(
              Icons.undo_rounded,
              'Bring back',
              () => bringBackTracker(context, ref, t),
            ),
            item(
              Icons.delete_forever_outlined,
              'Delete for good',
              () => deleteTrackerForGood(context, ref, t),
            ),
          ] else
            item(
              Icons.delete_outline_rounded,
              'Delete',
              () => deleteTracker(context, ref, t),
            ),
        ],
        builder: (_, menu, _) => IconButton(
          tooltip: 'Edit or ${t.hidden ? 'bring back' : 'delete'} ${t.name}',
          icon: const Icon(Icons.more_vert),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    );
  }
}

/// The way to a screen of its own, above the trackers.
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.glyph,
    required this.title,
    required this.detail,
    required this.path,
  });
  final Glyph glyph;
  final String title;
  final String detail;
  final String path;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: Palette.of(context).tint,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: TrackerIcon.glyph(glyph),
        title: WholeWords(title, style: text.titleMedium),
        subtitle: Text(
          detail,
          style: text.bodySmall?.copyWith(
            color: Palette.of(context).softOnTint,
          ),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => context.push(path),
      ),
    );
  }
}
