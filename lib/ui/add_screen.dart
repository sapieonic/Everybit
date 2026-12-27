import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import 'common.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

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
        padding: const EdgeInsets.fromLTRB(sides, 4, sides, 24),
        children: [
          WhenField(
            moment: _moment,
            now: _now,
            isNow: _chosen == null,
            onChanged: (wall) =>
                setState(() => _chosen = Moment.fromPhoneWall(wall)),
          ),
          if (quick.isNotEmpty) ...[
            const SectionTitle('Your usuals', detail: 'One tap logs it'),
            TileGrid(
              tiles: [
                for (final q in quick)
                  Tile(
                    hue: Glyph.ofTracker(q.tracker).hue,
                    leading: Icon(
                      Glyph.ofTracker(q.tracker).icon,
                      size: 34,
                      color: Palette.of(
                        context,
                      )[Glyph.ofTracker(q.tracker).hue].on,
                    ),
                    title: q.title,
                    detail: q.detail,
                    onTap: () => _log(q),
                  ),
              ],
            ),
          ],
          const SectionTitle(
            'Something else',
            detail: 'Choose the amount or write it yourself',
          ),
          TileGrid(
            tiles: [
              for (final t in trackers)
                if (!t.hidden)
                  Tile(
                    leading: TrackerIcon(t, size: 38),
                    title: t.name,
                    onTap: () => context.push('/log/${t.id}', extra: _chosen),
                  ),
            ],
          ),
          const SizedBox(height: TileGrid.gap),
          OutlinedButton.icon(
            onPressed: () => context.push('/tracker'),
            icon: const Icon(Icons.add_rounded),
            label: const Text('New tracker'),
          ),
        ],
      ),
    );
  }
}
