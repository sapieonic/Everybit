import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/quick_items.dart';
import 'common.dart';
import 'energy_providers.dart';
import 'providers.dart';
import 'quick_log.dart';
import 'theme.dart';
import 'tracker_icon.dart';

class AddScreen extends ConsumerStatefulWidget {
  const AddScreen({super.key});

  @override
  ConsumerState<AddScreen> createState() => _AddScreenState();
}

class _AddScreenState extends ConsumerState<AddScreen> with QuickLog {
  /// Null means "now", worked out at the moment you tap.
  Moment? _chosen;

  DateTime get _now => ref.read(nowProvider)();
  Moment get _moment => _chosen ?? Moment.fromLocal(_now);

  @override
  void initState() {
    super.initState();
    _chosen = shownMoment;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(todayProvider);
    // Now again, unless a tap on a reminder has just brought you here.
    ref.listen(
      returnsProvider,
      (_, _) => setState(() => _chosen = shownMoment),
    );
    final trackers = ref.watch(trackersProvider).value ?? const [];
    final quick = quickItems(
      trackers,
      ref.watch(usualsProvider).value ?? const [],
    );
    final food = ref.watch(foodTrackerProvider).value?.id;
    final day = dayName(_moment.day, LocalDay.ofWall(_now));
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: FittedTitle(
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
                for (final (q, glyph) in [
                  for (final q in quick) (q, Glyph.ofTracker(q.tracker)),
                ])
                  Tile(
                    hue: glyph.hue,
                    leading: Icon(
                      glyph.icon,
                      size: 34,
                      color: Palette.of(context)[glyph.hue].on,
                    ),
                    title: q.title,
                    detail: q.detail,
                    onTap: () => log(q, _chosen),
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
              // Its own form, which can estimate the calories.
              Tile(
                leading: const TrackerIcon.glyph(Glyph.meal, size: 38),
                title: 'Food and calories',
                onTap: () => context.open('/food', extra: _chosen),
              ),
              for (final t in trackers)
                if (!t.hidden && t.id != food)
                  Tile(
                    leading: TrackerIcon(t, size: 38),
                    title: t.name,
                    onTap: () => context.open('/log/${t.id}', extra: _chosen),
                  ),
            ],
          ),
          const SizedBox(height: TileGrid.gap),
          OutlinedButton.icon(
            onPressed: () => context.open('/tracker'),
            icon: const Icon(Icons.add_rounded),
            label: const Text('New tracker'),
          ),
        ],
      ),
    );
  }
}
