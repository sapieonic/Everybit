import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// "Amount in ml, at least 2 L a day".
String describe(Tracker t) {
  final base = t.type == TrackerType.amount && t.unit != null
      ? 'Amount in ${unitFor(2, t.unit!)}'
      : t.type.label;
  final goal = t.goalKind == null
      ? ''
      : ', ${t.goalKind!.label.toLowerCase()} '
            '${formatAmount(t.goalValue!, t.unit)} a day';
  return '$base$goal';
}

class TrackersScreen extends ConsumerWidget {
  const TrackersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trackers = ref.watch(trackersProvider).value;
    final text = Theme.of(context).textTheme;
    if (trackers == null) return const SizedBox();
    final active = [
      for (final t in trackers)
        if (!t.hidden) t,
    ];
    final hidden = [
      for (final t in trackers)
        if (t.hidden) t,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(sides, 16, sides, belowList),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Trackers', style: text.headlineMedium),
        ),
        const SizedBox(height: 12),
        Material(
          color: Palette.of(context).tint,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 6,
            ),
            leading: const TrackerIcon.glyph(Glyph.pill),
            title: WholeWords('Medicines', style: text.titleMedium),
            subtitle: Text(
              'Doses, times and reminders',
              style: text.bodySmall?.copyWith(
                color: Palette.of(context).softOnTint,
              ),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/medicines'),
          ),
        ),
        const SizedBox(height: 12),
        if (active.isEmpty)
          const Padding(
            padding: EdgeInsets.all(4),
            child: Text('Make a tracker for anything you want to log.'),
          )
        else
          RowsCard(rows: [for (final t in active) _row(context, ref, t)]),
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: () => context.push('/tracker'),
          icon: const Icon(Icons.add_rounded),
          label: const Text('New tracker'),
        ),
        if (hidden.isNotEmpty) ...[
          const SectionTitle('Hidden', detail: 'Their entries are kept.'),
          RowsCard(rows: [for (final t in hidden) _row(context, ref, t)]),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, Tracker t) {
    void edit() => context.push('/tracker/${t.id}');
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
          MenuItemButton(
            leadingIcon: const Icon(Icons.edit_outlined),
            onPressed: edit,
            child: const Text('Edit'),
          ),
          MenuItemButton(
            leadingIcon: Icon(
              t.hidden
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
            onPressed: () => _toggle(context, ref, t),
            child: Text(t.hidden ? 'Show again' : 'Hide'),
          ),
        ],
        builder: (_, menu, _) => IconButton(
          tooltip: 'Edit or hide ${t.name}',
          icon: const Icon(Icons.more_vert),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        ),
      ),
    );
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, Tracker t) async {
    final messenger = ScaffoldMessenger.of(context);
    final undo = await trySaving(
      messenger,
      () => ref.read(repositoryProvider).setHidden(t, !t.hidden),
    );
    if (undo == null) return;
    showMessage(
      messenger,
      t.hidden
          ? '${t.name} is back'
          : '${t.name} hidden. Its entries are kept.',
      undo: undo,
    );
  }
}
