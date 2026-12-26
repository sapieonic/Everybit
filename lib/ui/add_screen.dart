import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'providers.dart';

/// Something that logs with one tap.
typedef QuickItem = ({
  Tracker tracker,
  String title,
  String detail,
  double? number,
  String? words,
  List<String> tags,
});

/// Trackers with an obvious value come first, then the usuals you saved.
/// The order never shuffles, so your thumb learns where things are.
List<QuickItem> quickItems(List<Tracker> trackers, List<Usual> usuals) {
  final active = [
    for (final t in trackers)
      if (!t.hidden) t,
  ];
  return [
    for (final t in active)
      if (t.type == TrackerType.amount && t.usualAmount != null)
        (
          tracker: t,
          title: t.name,
          detail: formatAmount(t.usualAmount!, t.unit),
          number: t.usualAmount,
          words: null,
          tags: const [],
        )
      else if (t.type == TrackerType.yesNo)
        (
          tracker: t,
          title: t.name,
          detail: 'Yes',
          number: 1,
          words: null,
          tags: const [],
        ),
    for (final t in active)
      for (final u in usuals)
        if (u.trackerId == t.id)
          (
            tracker: t,
            title: u.label,
            detail: t.type == TrackerType.words
                ? (u.label == shorten(u.words!) ? t.name : u.words!)
                : '${t.name}, ${formatValue(t, u.number, u.words)}',
            number: u.number,
            words: u.words,
            tags: u.tags,
          ),
  ];
}

class AddScreen extends ConsumerStatefulWidget {
  const AddScreen({super.key});

  @override
  ConsumerState<AddScreen> createState() => _AddScreenState();
}

class _AddScreenState extends ConsumerState<AddScreen> {
  /// Null means "now", worked out at the moment you tap.
  Moment? _chosen;

  /// Tiles tapped a moment ago, so that a shaky double tap logs once.
  final _justTapped = <String, Timer>{};

  @override
  void dispose() {
    for (final t in _justTapped.values) {
      t.cancel();
    }
    super.dispose();
  }

  DateTime get _now => ref.read(nowProvider)();
  Moment get _moment => _chosen ?? Moment.fromLocal(_now);

  @override
  void initState() {
    super.initState();
    final day = ref.read(shownDayProvider);
    if (day != ref.read(todayProvider)) {
      final now = _now;
      _chosen = Moment.fromPhoneWall(day.wallAt(now.hour, now.minute));
    }
  }

  Future<void> _log(QuickItem q) async {
    final tile = '${q.tracker.id} ${q.title} ${q.detail}';
    if (_justTapped.containsKey(tile)) return;
    _justTapped[tile] = Timer(
      const Duration(milliseconds: 500),
      () => _justTapped.remove(tile),
    );
    final messenger = ScaffoldMessenger.of(context);
    final at = _moment;
    if (WhenField.isInFuture(at, _now)) {
      return showMessage(messenger, WhenField.notYet);
    }
    final time = _chosen == null ? '' : ' at ${formatTime(context, at.wall)}';
    final value = shorten(formatValue(q.tracker, q.number, q.words));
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
          ),
    );
    if (saved != null) {
      showMessage(
        messenger,
        '${q.tracker.name}, $value added'
        '${toDay(at.day, LocalDay.ofWall(_now))}$time',
        undo: saved.$2,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(todayProvider);
    ref.listen(returnsProvider, (_, _) => setState(() => _chosen = null));
    final trackers = ref.watch(trackersProvider).value ?? const [];
    final quick = quickItems(
      trackers,
      ref.watch(usualsProvider).value ?? const [],
    );
    final day = dayName(_moment.day, LocalDay.ofWall(_now));
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text(
          'Add to ${switch (day) {
            'Today' => 'today',
            'Yesterday' => 'yesterday',
            _ => day,
          }}',
        ),
        actions: [
          TextButton(onPressed: context.pop, child: const Text('Close')),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
        children: [
          WhenField(
            moment: _moment,
            now: _now,
            isNow: _chosen == null,
            onChanged: (wall) =>
                setState(() => _chosen = Moment.fromPhoneWall(wall)),
          ),
          if (quick.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('Your usuals', style: text.titleMedium),
            const SizedBox(height: 8),
            TileGrid(
              tiles: [
                for (final q in quick)
                  Tile(title: q.title, detail: q.detail, onTap: () => _log(q)),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text('Something else', style: text.titleMedium),
          const SizedBox(height: 8),
          TileGrid(
            tiles: [
              for (final t in trackers)
                if (!t.hidden)
                  Tile(
                    title: t.name,
                    onTap: () => context.push('/log/${t.id}', extra: _chosen),
                  ),
              Tile(title: 'New tracker', onTap: () => context.push('/tracker')),
            ],
          ),
        ],
      ),
    );
  }
}
