import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'common.dart';
import 'day_line.dart';
import 'health_providers.dart';
import 'health_tiles.dart';
import 'insight_providers.dart';
import 'medicines_screen.dart';
import 'period_view.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// One day, or the week or month around it.
class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(todayPageProvider.select((p) => p.view));
    return Column(
      children: [
        // Stays in place, so that a screen reader doesn't lose it.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
          child: ViewSwitch(
            view: view,
            onChanged: ref.read(todayPageProvider.notifier).show,
          ),
        ),
        Expanded(
          child: switch (view.period) {
            null => const _DayView(),
            final kind => PeriodView(kind, key: ValueKey(kind)),
          },
        ),
      ],
    );
  }
}

class _DayView extends ConsumerWidget {
  const _DayView();

  /// Leaves room for the Add button that floats over the end of the list.
  static const _padding = EdgeInsets.fromLTRB(20, 4, 20, 96);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(shownDayProvider);
    final today = ref.watch(todayProvider);
    final trackers = ref.watch(trackersProvider).value;
    final entries = ref.watch(dayEntriesProvider(day)).value;
    // The days either side are loaded ahead, so the arrows don't flash an empty
    // screen.
    ref.watch(dayEntriesProvider(day.addDays(-1)));
    if (day != today) ref.watch(dayEntriesProvider(day.addDays(1)));
    final text = Theme.of(context).textTheme;
    final isToday = day == today;
    // Fitbit data never holds up your own entries: it fills in when it's there.
    final readings = ref.watch(dayReadingsProvider(day)).value;
    final numbers = ref.watch(dayNumbersProvider(day)).value;
    ref.watch(dayReadingsProvider(day.addDays(-1)));
    ref.watch(dayNumbersProvider(day.addDays(-1)));
    final synced = isToday ? ref.watch(healthLastSyncProvider).value : null;

    final date = formatDate(day.date, now: today.date);
    final header = DayRow(
      label: isToday
          ? 'Today, $date'
                '${synced == null ? '' : '\n${syncedText(context, synced, ref.read(nowProvider)())}'}'
          : dayName(day, today) == 'Yesterday'
          ? 'Yesterday, $date'
          : date,
      day: day,
      today: today,
      onChanged: ref.read(todayPageProvider.notifier).openDay,
    );
    if (trackers == null || entries == null) {
      return ListView(padding: _padding, children: [header]);
    }

    final shown = [
      for (final t in trackers)
        if (t.showOnToday && !t.hidden) DaySummary(t, entries),
    ];
    final all = [for (final t in trackers) DaySummary(t, entries)];
    final byId = {for (final t in trackers) t.id: t};
    return ListView(
      padding: _padding,
      children: [
        header,
        const SizedBox(height: 4),
        Text(
          headline(shown, entries.length, today: isToday),
          style: text.headlineSmall,
        ),
        if (numbers != null && HealthTiles.hasAny(numbers)) ...[
          const SizedBox(height: 10),
          HealthTiles(day: day, numbers: numbers),
        ],
        if (!isToday)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () =>
                  ref.read(todayPageProvider.notifier).openDay(today),
              child: const Text('Back to today'),
            ),
          ),
        if (ref.watch(backupDueProvider)) ...[
          const SizedBox(height: 12),
          Tile(
            title: 'Time to back up',
            detail: 'You haven’t backed up for a week or more',
            onTap: () => context.go('/data'),
          ),
        ],
        MedicinesTile(day: day),
        const SizedBox(height: 16),
        DayLine(summaries: all, readings: readings),
        const SizedBox(height: 12),
        for (final s in shown) ...[
          const Divider(),
          _SummaryRow(s, onTap: () => context.push('/log/${s.tracker.id}')),
        ],
        if (entries.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text('Logged', style: text.titleMedium),
          const SizedBox(height: 4),
          for (final e in entries.reversed)
            if (byId[e.trackerId] case final t?) ...[
              const Divider(),
              _EntryRow(t, e),
            ],
        ],
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow(this.s, {required this.onTap});
  final DaySummary s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (big, small) = s.value;
    final below = _below();
    // Words can be long, and are in full under Logged. A goal is shown nowhere
    // else.
    final short = s.tracker.type == TrackerType.words;
    return Semantics(
      button: true,
      hint: 'Add an entry',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            children: [
              TrackerIcon(s.tracker),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.tracker.name, style: text.bodyLarge),
                    if (below != null)
                      Text(
                        below,
                        style: text.bodySmall,
                        maxLines: short ? 1 : null,
                        overflow: short ? TextOverflow.ellipsis : null,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Up to about three fifths of the row, so that large text wraps.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * .55,
                ),
                child: Text.rich(
                  textAlign: TextAlign.end,
                  TextSpan(
                    text: big,
                    style: text.titleLarge,
                    children: [
                      if (small != null)
                        TextSpan(text: ' $small', style: text.bodySmall),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _below() {
    if ((s.overBy ?? 0) > 0) {
      return '${formatAmount(s.overBy!, s.tracker.unit)} over';
    }
    if (s.stillToGo == 0) return 'Goal reached';
    if (s.isEmpty) return null;
    return switch (s.tracker.type) {
      TrackerType.words => s.entries.last.words,
      TrackerType.rating when s.count > 1 => 'Average of ${s.count}',
      _ => null,
    };
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow(this.tracker, this.entry);
  final Tracker tracker;
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final extra = [
      if (entry.tags.isNotEmpty) entry.tags.join(', '),
      ?entry.note,
    ].join(' · ');
    return Semantics(
      button: true,
      hint: 'Edit',
      child: InkWell(
        onTap: () => context.push('/entry/${entry.id}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 64),
                child: Text(
                  formatTime(context, wallOf(entry)),
                  style: text.bodyMedium?.copyWith(
                    color: Palette.of(context).soft,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${tracker.name}, '
                      '${formatValue(tracker, entry.number, entry.words)}',
                      style: text.bodyMedium,
                    ),
                    if (extra.isNotEmpty) Text(extra, style: text.bodySmall),
                  ],
                ),
              ),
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
