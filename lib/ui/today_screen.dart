import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/health_connection.dart';
import '../domain/quick_items.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'calories_screen.dart';
import 'common.dart';
import 'day_hero.dart';
import 'day_line.dart';
import 'energy_providers.dart';
import 'deleted_entries.dart';
import 'form_draft.dart';
import 'health_providers.dart';
import 'insight_providers.dart';
import 'medicines_screen.dart';
import 'period_view.dart';
import 'providers.dart';
import 'quick_log.dart';
import 'tab_bar.dart';
import 'theme.dart';
import 'tracker_icon.dart';
import 'tracker_tile.dart';

/// One day, or the week or month around it.
class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(todayPageProvider.select((p) => p.view));
    final choice = ViewSwitch(
      view: view,
      onChanged: ref.read(todayPageProvider.notifier).show,
    );
    // A low screen has no height to spare for it.
    final low = isLowScreen(context);
    final top = low
        ? Padding(padding: const EdgeInsets.only(top: 8), child: choice)
        : null;
    return Column(
      children: [
        // Stays in place, so that a screen reader doesn't lose it.
        if (!low)
          Padding(
            padding: const EdgeInsets.fromLTRB(sides, 8, sides, 0),
            child: choice,
          ),
        Expanded(
          child: switch (view.period) {
            null => _DayView(top: top),
            final kind => PeriodView(kind, key: ValueKey(kind), top: top),
          },
        ),
      ],
    );
  }
}

class _DayView extends ConsumerStatefulWidget {
  const _DayView({this.top});

  /// Goes above everything else, and scrolls away with it.
  final Widget? top;

  @override
  ConsumerState<_DayView> createState() => _DayViewState();
}

class _DayViewState extends ConsumerState<_DayView> with QuickLog {
  static const _padding = EdgeInsets.fromLTRB(sides, 0, sides, belowList);

  @override
  Widget build(BuildContext context) {
    final day = ref.watch(shownDayProvider);
    final today = ref.watch(todayProvider);
    final trackers = ref.watch(trackersProvider).value;
    final entries = ref.watch(dayEntriesProvider(day)).value;
    // The days either side are loaded ahead, so the arrows don't flash an empty
    // screen.
    loadAhead(ref, dayEntriesProvider(day.addDays(-1)));
    if (day != today) loadAhead(ref, dayEntriesProvider(day.addDays(1)));
    // Fitbit data never holds up your own entries: it fills in when it's there.
    final readings = ref.watch(dayReadingsProvider(day)).value;
    loadAhead(ref, dayReadingsProvider(day.addDays(-1)));
    loadAhead(ref, dayNumbersProvider(day.addDays(-1)));
    loadAhead(ref, daySleepProvider(day.addDays(-1)));
    final isToday = day == today;
    final synced = isToday ? ref.watch(healthLastSyncProvider).value : null;

    final header = DayRow(
      // In full, unless large text would break the words.
      label: largeText(context)
          ? formatDate(day.date, now: today.date)
          : DateFormat(
              day.date.year == today.date.year
                  ? 'EEEE d MMMM'
                  : 'EEEE d MMMM y',
            ).format(day.date),
      detail: isToday
          ? [
              'Today',
              if (synced != null)
                _syncedText(context, synced, ref.read(nowProvider)()),
            ].join(', ')
          : dayName(day, today) == 'Yesterday'
          ? 'Yesterday'
          : null,
      day: day,
      today: today,
      onChanged: ref.read(todayPageProvider.notifier).moveTo,
    );
    if (trackers == null || entries == null) {
      return ListView(padding: _padding, children: [?widget.top, header]);
    }

    final shown = [
      for (final t in trackers)
        if (t.showOnToday && !t.hidden) DaySummary(t, entries),
    ];
    final byId = {for (final t in trackers) t.id: t};
    final usual = {
      for (final q in quickItems(trackers, const []))
        if (q.tracker.type == TrackerType.amount) q.tracker.id: q,
    };
    // Above your trackers once you use it. Until then it is out of their way.
    final food = ref.watch(foodTrackerProvider).value;
    final logsFood = food != null && !food.hidden;
    const gap = SizedBox(height: TileGrid.gap);
    return ListView(
      padding: _padding,
      children: [
        ?widget.top,
        header,
        if (!isToday)
          Center(
            child: TextButton(
              onPressed: () =>
                  ref.read(todayPageProvider.notifier).moveTo(today),
              child: const Text('Back to today'),
            ),
          ),
        const SizedBox(height: 4),
        DayHero(day: day, trackers: trackers, entries: entries),
        const UnfinishedForms(),
        if (isToday) ...[
          if (ref.watch(firstSavedProvider) case AsyncData(value: null)
              when trackers.any((t) => !t.hidden)) ...[
            gap,
            const _Welcome(),
          ],
          if (ref.watch(silentAppProvider) case final app?) ...[
            gap,
            _Silent(app),
          ],
        ],
        MedicinesTile(day: day),
        if (ref.watch(backupDueProvider)) ...[
          gap,
          Tile(
            title: 'Time to back up',
            detail: 'You haven’t backed up for a week or more',
            leading: const Icon(Icons.save_alt_rounded),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.go('/data'),
          ),
        ],
        gap,
        if (logsFood) ...[CaloriesTile(day: day), gap],
        if (trackers.every((t) => t.hidden)) ...[
          const Text('Make a tracker for anything you want to log.'),
          gap,
          FilledButton(
            onPressed: () => context.open('/tracker'),
            child: const Text('New tracker'),
          ),
        ],
        TileGrid(
          wideFirst: true,
          tiles: [
            for (final s in shown)
              TrackerTile(
                s,
                day: day,
                isToday: isToday,
                last: isToday && s.isEmpty && showsLatest(s.tracker)
                    ? ref.watch(lastEntryProvider(s.tracker.id)).value
                    : null,
                onTap: () => context.open(
                  s.tracker.id == food?.id ? '/food' : '/log/${s.tracker.id}',
                  extra: shownMoment,
                ),
                usual: usual[s.tracker.id],
                onUsual: () => log(usual[s.tracker.id]!, shownMoment),
              ),
          ],
        ),
        if (!logsFood) ...[gap, CaloriesTile(day: day)],
        if (entries.isNotEmpty) ...[
          const SectionTitle('Logged'),
          RowsCard(
            rows: [
              for (final e in entries.reversed)
                if (byId[e.trackerId] case final t?)
                  _EntryRow(t, e, isFood: t.id == food?.id),
            ],
          ),
        ],
        DeletedEntriesLine(day),
        if (readings != null && !readings.isEmpty) ...[
          const SectionTitle('Hour by hour'),
          PlainCard(
            child: DayLine(
              summaries: [for (final t in trackers) DaySummary(t, entries)],
              readings: readings,
            ),
          ),
        ],
      ],
    );
  }
}

/// How to begin, until the first thing is saved.
class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return PlainCard(
      color: p.tint,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(
              'Your day starts here',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Tap Add to log something, such as a glass of water. The curve '
            'above is your day, and what you log appears on it.',
          ),
        ],
      ),
    );
  }
}

/// Without this, a set-up that was only half done looks like a broken app.
class _Silent extends StatelessWidget {
  const _Silent(this.app);
  final String app;

  @override
  Widget build(BuildContext context) {
    return Tile(
      title: app == googleHealthApp
          ? 'No Fitbit data yet'
          : 'No data from ${healthAppName(app)} yet',
      detail: 'See what to do',
      leading: const Icon(Icons.watch_outlined),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.go('/data'),
    );
  }
}

/// "synced 15:40", with the date when that was on another day.
String _syncedText(BuildContext context, DateTime at, DateTime now) {
  final local = at.toLocal();
  final time = formatTime(context, local);
  final sameDay =
      (local.year, local.month, local.day) == (now.year, now.month, now.day);
  return sameDay
      ? 'synced $time'
      : 'synced ${formatDate(local, now: now)}, $time';
}

class _EntryRow extends StatelessWidget {
  const _EntryRow(this.tracker, this.entry, {required this.isFood});
  final Tracker tracker;
  final Entry entry;

  /// Whether it is a meal, which has a form of its own. That one has no tags.
  final bool isFood;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final extra = [
      if (entry.tags.isNotEmpty) entry.tags.join(', '),
      ?entry.note,
    ].join(' · ');
    final time = Text(
      formatTime(context, wallOf(entry)),
      style: text.bodySmall,
    );
    // Large text needs the whole width.
    final below = oneColumn(context);
    // A name in Arabic, say, would pull the number to its other side.
    final name = Bidi.hasAnyRtl(tracker.name)
        ? '\u2068${tracker.name}\u2069'
        : tracker.name;
    final line =
        '$name, '
        '${formatValue(tracker, entry.number, entry.words)}';
    return Semantics(
      button: true,
      hint: 'Edit',
      child: InkWell(
        onTap: () => context.open(
          isFood && entry.tags.isEmpty
              ? '/meal/${entry.id}'
              : '/entry/${entry.id}',
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              if (!below) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 40),
                  child: time,
                ),
                const SizedBox(width: 10),
              ],
              TrackerIcon(tracker, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (below) time,
                    Text(
                      below ? keepWhole(line) : line,
                      style: text.bodyMedium,
                    ),
                    if (extra.isNotEmpty) Text(extra, style: text.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.edit_outlined,
                size: 18,
                color: Palette.of(context).soft,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
