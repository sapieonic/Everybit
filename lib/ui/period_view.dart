import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/period.dart';
import '../domain/trends.dart';
import 'common.dart';
import 'insight_providers.dart';
import 'link_section.dart' show Picker;
import 'period_charts.dart';
import 'period_providers.dart';
import 'providers.dart';
import 'theme.dart';

/// Day, Week or Month, on top of Today.
class ViewSwitch extends StatelessWidget {
  const ViewSwitch({super.key, required this.view, required this.onChanged});
  final TodayView view;
  final ValueChanged<TodayView> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<TodayView>(
    expandedInsets: EdgeInsets.zero,
    showSelectedIcon: false,
    style: SegmentedButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      side: BorderSide(color: Palette.of(context).edge, width: 1.5),
    ),
    segments: [
      for (final v in TodayView.values)
        ButtonSegment(
          value: v,
          label: FittedBox(fit: BoxFit.scaleDown, child: Text(v.label)),
        ),
    ],
    selected: {view},
    onSelectionChanged: (s) => onChanged(s.single),
  );
}

/// A week or a month on Today: what you logged, what your Fitbit measured and
/// your medicines, next to the one before.
class PeriodView extends ConsumerWidget {
  const PeriodView(this.kind, {super.key});
  final PeriodKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(todayPageProvider.select((p) => p.day));
    final today = ref.watch(todayProvider);
    final firstWeekday = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    Period around(LocalDay day) => switch (kind) {
      PeriodKind.week => Period.week(day, firstWeekday: firstWeekday),
      PeriodKind.month => Period.month(day),
    };
    final period = around(day);
    final summary = ref.watch(periodProvider(period));
    final choice = ref.watch(monthChoiceProvider);
    // Loaded ahead, so that the arrows don't flash an empty screen.
    ref.watch(periodProvider(period.previous));
    if (!period.contains(today)) {
      ref.watch(periodProvider(around(period.last.addDays(1))));
    }
    final page = ref.read(todayPageProvider.notifier);
    return ListView(
      // Leaves room for the Add button that floats over the end of the list.
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
      children: [
        DayRow(
          label: period.title(today),
          day: day,
          today: today,
          period: period,
          onChanged: page.moveTo,
        ),
        if (summary != null && (kind == PeriodKind.week || !choice.isLoading))
          ..._body(context, ref, summary, choice.value),
      ],
    );
  }

  List<Widget> _body(
    BuildContext context,
    WidgetRef ref,
    PeriodSummary s,
    String? choice,
  ) {
    final text = Theme.of(context).textTheme;
    final page = ref.read(todayPageProvider.notifier);
    final isWeek = kind == PeriodKind.week;
    return [
      const SizedBox(height: 4),
      Text(s.headline, style: text.headlineSmall),
      if (s.isOver)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => page.moveTo(s.today),
            child: Text('Back to this ${kind.word}'),
          ),
        ),
      if (s.note case final note?) ...[
        const SizedBox(height: 6),
        Text(note, style: text.bodySmall),
      ],
      const SizedBox(height: 12),
      if (isWeek)
        DayStrip(s, onDay: page.openDay)
      else
        ..._calendar(context, ref, s, s.choose(choice)),
      const SizedBox(height: 4),
      Text(
        isWeek && !s.isEmpty
            ? 'The number under a day is how many things you logged. Tap a day '
                  'to open it.'
            : 'Tap a day to open it.',
        style: text.bodySmall,
      ),
      if (s.isEmpty && !s.isOver) ...[
        const SizedBox(height: 20),
        Text(
          'Log a few things, and your ${kind.word} takes shape here: each '
          'tracker ${isWeek ? 'day by day' : 'in the calendar'}, with its '
          'average or total next to the ${kind.word} before.\n\n'
          'Sleep, steps and heart rate join in once your Fitbit data is in '
          'the app, and medicines once you add one.',
        ),
      ],
      if (s.ofTrackers.isNotEmpty) ...[
        const SizedBox(height: 24),
        Text('Your trackers', style: text.titleMedium),
        for (final f in s.ofTrackers) _card(ref, f),
      ],
      if (s.silent.isNotEmpty && !s.isEmpty) ...[
        SizedBox(height: s.ofTrackers.isEmpty ? 24 : 12),
        Text(
          'Nothing logged ${s.isOver ? 'that' : 'yet this'} ${kind.word} for '
          '${s.silent.map((t) => t.name).join(', ')}.',
          style: text.bodySmall,
        ),
      ],
      if (s.ofHealth.isNotEmpty) ...[
        const SizedBox(height: 24),
        Text('From your Fitbit', style: text.titleMedium),
        for (final f in s.ofHealth) _card(ref, f),
      ],
      if (s.ofDoses case final f?) ...[
        const SizedBox(height: 24),
        _card(ref, f),
      ],
    ];
  }

  Widget _card(WidgetRef ref, Figure f) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: FigureCard(
      f,
      chart: kind == PeriodKind.week
          ? WeekChart(f, onDay: ref.read(todayPageProvider.notifier).openDay)
          : null,
    ),
  );

  List<Widget> _calendar(
    BuildContext context,
    WidgetRef ref,
    PeriodSummary s,
    Figure figure,
  ) => [
    if (s.choices.length > 1) ...[
      const SizedBox(height: 4),
      Picker<String>(
        label: 'What to show',
        value: figure.id,
        options: {for (final f in s.choices) f.id: f.name},
        onChanged: (id) => trySaving(ScaffoldMessenger.of(context), () async {
          await ref
              .read(insightsStoreProvider)
              .setPreference(monthChoiceKey, id);
          return true;
        }),
      ),
      const SizedBox(height: 12),
    ],
    MonthCalendar(
      figure,
      today: s.today,
      onDay: ref.read(todayPageProvider.notifier).openDay,
    ),
    const SizedBox(height: 8),
    CalendarKey(figure),
  ];
}

/// One figure of a period, with its days when there is room for them.
class FigureCard extends StatelessWidget {
  const FigureCard(this.figure, {super.key, this.chart});
  final Figure figure;
  final Widget? chart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final (big, small) = figure.big;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _FigureIcon(figure),
                const SizedBox(width: 10),
                Expanded(
                  // The value moves below a long name or large text.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(figure.name, style: text.titleMedium),
                      Text.rich(
                        TextSpan(
                          text: big,
                          style: text.titleLarge,
                          children: [
                            if (small != null)
                              TextSpan(text: ' $small', style: text.bodySmall),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (chart case final chart?) ...[const SizedBox(height: 12), chart],
          if (figure.lines.isNotEmpty) ...[
            const SizedBox(height: 10),
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, line) in figure.lines.indexed)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 3),
                      child: Text(line, style: text.bodySmall),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The sign at the start of a card. A tracker shows the first letter of its
/// name.
class _FigureIcon extends StatelessWidget {
  const _FigureIcon(this.figure);
  final Figure figure;

  static const _size = 32.0;

  @override
  Widget build(BuildContext context) {
    final colour = figureColour(context, figure);
    final icon = switch (figure) {
      DoseFigure() => Icons.medication_outlined,
      WorkoutFigure() => Icons.fitness_center,
      AverageFigure(metric: HealthTrend(:final metric)) => switch (metric) {
        DayMetric.asleepMinutes => Icons.bedtime_outlined,
        DayMetric.steps => Icons.directions_walk,
        _ => Icons.favorite_outline,
      },
      _ => null,
    };
    return ExcludeSemantics(
      child: Container(
        width: _size,
        height: _size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(10),
        ),
        child: icon != null
            ? Icon(icon, size: 20, color: colour)
            : Text(
                figure.name.characters.first.toUpperCase(),
                textScaler: TextScaler.noScaling,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: colour),
              ),
      ),
    );
  }
}
