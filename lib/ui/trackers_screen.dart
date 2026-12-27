import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'providers.dart';
import 'tracker_icon.dart';

/// "Amount in ml, at least 2 L a day".
String describe(Tracker t) {
  final base = t.type == TrackerType.amount && t.unit != null
      ? 'Amount in ${t.unit}'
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
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
      children: [
        Text('Trackers', style: text.headlineSmall),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const TrackerIcon.glyph(Glyph.pill),
          title: const Text('Medicines'),
          subtitle: Text('Doses, times and reminders', style: text.bodySmall),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/medicines'),
        ),
        if (active.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Make a tracker for anything you want to log.'),
          ),
        for (final t in active) ...[const Divider(), _row(context, ref, t)],
        const Divider(),
        if (hidden.isNotEmpty) ...[
          const SizedBox(height: 28),
          Text('Hidden', style: text.titleMedium),
          Text('Their entries are kept.', style: text.bodySmall),
          const SizedBox(height: 8),
          for (final t in hidden) ...[const Divider(), _row(context, ref, t)],
          const Divider(),
        ],
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, Tracker t) {
    void edit() => context.push('/tracker/${t.id}');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: TrackerIcon(t),
      title: Text(t.name),
      subtitle: Text(describe(t), style: Theme.of(context).textTheme.bodySmall),
      onTap: edit,
      trailing: MenuAnchor(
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
