import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/day.dart';
import '../domain/period.dart';
import 'common.dart';
import 'insight_providers.dart';
import 'period_charts.dart';
import 'period_providers.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// Day, Week or Month, on top of Today.
class ViewSwitch extends StatelessWidget {
  const ViewSwitch({super.key, required this.view, required this.onChanged});
  final TodayView view;
  final ValueChanged<TodayView> onChanged;

  @override
  Widget build(BuildContext context) => Material(
    color: Palette.of(context).track,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Row(
        children: [
          for (final v in TodayView.values) Expanded(child: _part(context, v)),
        ],
      ),
    ),
  );

  Widget _part(BuildContext context, TodayView v) {
    final scheme = Theme.of(context).colorScheme;
    final chosen = v == view;
    return Semantics(
      container: true,
      button: true,
      selected: chosen,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: chosen ? scheme.primary : Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onChanged(v),
          child: SizedBox(
            height: 48,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  v.label,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: 16,
                    letterSpacing: 0,
                    color: chosen ? scheme.onPrimary : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
      padding: const EdgeInsets.only(top: 4, bottom: belowList),
      children: [
        for (final part in [
          // Any larger, and "December" would break in the middle.
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: DayRow(
              label: period.dates(today),
              detail: period.near(today),
              day: day,
              today: today,
              period: period,
              onChanged: page.moveTo,
            ),
          ),
          if (summary != null)
            if (kind == PeriodKind.week)
              ..._week(context, summary, page)
            else if (!choice.isLoading)
              ..._month(
                context,
                ref,
                summary,
                page,
                summary.choose(choice.value),
              ),
        ])
          // The picker scrolls to both edges of the screen.
          part is FigurePicker
              ? part
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: sides),
                  child: part,
                ),
      ],
    );
  }

  List<Widget> _week(
    BuildContext context,
    PeriodSummary s,
    TodayPageNotifier page,
  ) {
    FigureCard card(Figure f, {bool wide = false}) =>
        FigureCard(f, chart: WeekChart(f, height: wide ? 56 : 44));
    final sleep = s.ofHealth.where((f) => lookOf(f).$1 == Glyph.sleep);
    return [
      _headline(context, s),
      ..._back(s, page),
      DayStrip(s, onDay: page.openDayFromHere),
      for (final f in sleep) ...[_gap, card(f, wide: true)],
      ..._rest(
        context,
        s,
        page,
        health: [...s.ofHealth.where((f) => !sleep.contains(f))],
        card: card,
      ),
    ];
  }

  List<Widget> _month(
    BuildContext context,
    WidgetRef ref,
    PeriodSummary s,
    TodayPageNotifier page,
    Figure figure,
  ) => [
    // An empty calendar says the same.
    if (!s.isEmpty) _headline(context, s),
    if (s.choices.length > 1) ...[
      const SizedBox(height: 4),
      FigurePicker(
        figures: s.choices,
        chosen: figure,
        onChosen: (f) => trySaving(ScaffoldMessenger.of(context), () async {
          await ref
              .read(insightsStoreProvider)
              .setPreference(monthChoiceKey, f.id);
          return true;
        }),
      ),
    ],
    ..._back(s, page),
    _gap,
    MonthCalendar(figure, today: s.today, onDay: page.openDayFromHere),
    ..._rest(
      context,
      s,
      page,
      health: s.ofHealth,
      card: (f, {wide = false}) => FigureCard(f, chart: MonthChart(f)),
    ),
  ];

  Widget _headline(BuildContext context, PeriodSummary s) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
    child: WholeWords(
      s.headline,
      style: Theme.of(context).textTheme.headlineSmall,
    ),
  );

  static const _gap = SizedBox(height: TileGrid.gap);

  List<Widget> _back(PeriodSummary s, TodayPageNotifier page) => [
    if (s.isOver)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          onPressed: () => page.moveTo(s.today),
          child: Text('Back to this ${kind.word}'),
        ),
      ),
  ];

  /// What a week and a month have in common, below their days.
  List<Widget> _rest(
    BuildContext context,
    PeriodSummary s,
    TodayPageNotifier page, {
    required List<Figure> health,
    required Widget Function(Figure, {bool wide}) card,
  }) {
    final isWeek = kind == PeriodKind.week;
    final doses = s.ofDoses;
    final key = ChartKey([
      ...s.ofTrackers,
      ...s.ofHealth,
      ?doses,
    ], isWeek: isWeek);
    return [
      if (s.moodDays case (:final best, :final hardest)) ...[
        _gap,
        TileGrid(
          tiles: [
            _MoodCard(
              'Best ${best.day == null ? 'days' : 'day'}',
              Icons.sentiment_very_satisfied_rounded,
              best,
              onDay: page.openDayFromHere,
            ),
            _MoodCard(
              'Hardest ${hardest.day == null ? 'days' : 'day'}',
              Icons.sentiment_dissatisfied_rounded,
              hardest,
              onDay: page.openDayFromHere,
            ),
          ],
        ),
      ],
      if (s.isEmpty && !s.isOver)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 0),
          child: Text(
            'Log a few things, and your ${kind.word} takes shape here.\n\n'
            'Sleep, steps and heart rate join in once your Fitbit data is in '
            'the app, and medicines once you add one.',
          ),
        ),
      if (s.ofTrackers.isNotEmpty) ...[
        SectionTitle('Your trackers', detail: s.noteFor(s.ofTrackers)),
        key,
        TileGrid(tiles: [for (final f in s.ofTrackers) card(f)]),
      ],
      if (s.silent.isNotEmpty && !s.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Text(
            'Nothing logged ${s.isOver ? 'that' : 'yet this'} ${kind.word} '
            'for ${s.silent.map((t) => t.name).join(', ')}.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      if (health.isNotEmpty || doses != null) ...[
        SectionTitle(
          doses == null
              ? 'From your Fitbit'
              : health.isEmpty
              ? 'Your medicines'
              : 'Fitbit and medicines',
          detail: s.noteFor([...health, ?doses]),
        ),
        if (s.ofTrackers.isEmpty) key,
      ],
      TileGrid(
        tiles: [
          for (final f in health) card(f),
          if (doses != null && !isWeek) card(doses),
        ],
      ),
      if (doses != null && isWeek) ...[
        if (health.isNotEmpty) _gap,
        card(doses, wide: true),
      ],
    ];
  }
}

/// Chooses what the calendar shows. Only the chosen one has its name written
/// out; a long press shows the others.
class FigurePicker extends StatefulWidget {
  const FigurePicker({
    super.key,
    required this.figures,
    required this.chosen,
    required this.onChosen,
  });
  final List<Figure> figures;
  final Figure chosen;
  final ValueChanged<Figure> onChosen;

  @override
  State<FigurePicker> createState() => _FigurePickerState();
}

class _FigurePickerState extends State<FigurePicker> {
  final _chosen = GlobalKey();

  @override
  void initState() {
    super.initState();
    _showChosen();
  }

  @override
  void didUpdateWidget(FigurePicker old) {
    super.didUpdateWidget(old);
    if (old.chosen.id != widget.chosen.id) _showChosen();
  }

  /// It may be far to the right.
  void _showChosen() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_chosen.currentContext case final context?) {
      // Only this row: the page would move along with it.
      Scrollable.of(context).position
          .ensureVisible(context.findRenderObject()!, alignment: .5);
    }
  });

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: sides),
    child: Row(
      spacing: 8,
      children: [for (final f in widget.figures) _chip(context, f)],
    ),
  );

  Widget _chip(BuildContext context, Figure f) {
    final scheme = Theme.of(context).colorScheme;
    final isChosen = f.id == widget.chosen.id;
    final colours = coloursOf(context, f);
    final ink = isChosen ? scheme.onPrimary : colours.on;
    return Semantics(
      key: isChosen ? _chosen : null,
      container: true,
      button: true,
      selected: isChosen,
      inMutuallyExclusiveGroup: true,
      label: f.name,
      onTap: () => widget.onChosen(f),
      excludeSemantics: true,
      child: Tooltip(
        message: f.name,
        child: Material(
          color: isChosen ? scheme.primary : colours.block,
          borderRadius: BorderRadius.circular(17),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onChosen(f),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: 48,
                minHeight: 48,
                maxWidth: MediaQuery.sizeOf(context).width - 2 * sides,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: isChosen ? 14 : 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Icon(lookOf(f).$1.icon, color: ink),
                    if (isChosen)
                      Flexible(
                        child: Text(
                          f.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontSize: 16, color: ink),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// How a card of a figure and one of a day look alike.
class _Card extends StatelessWidget {
  const _Card({
    required this.colour,
    required this.ink,
    required this.iconColour,
    required this.icon,
    required this.name,
    required this.children,
    this.onTap,
  });
  final Color colour;
  final Color ink;
  final Color iconColour;
  final IconData icon;
  final String name;
  final List<Widget> children;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge
        ?.copyWith(fontSize: 15, height: 1.27, letterSpacing: 0, color: ink);
    return Material(
      color: colour,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 13, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, size: 24, color: iconColour),
                  const SizedBox(width: 8),
                  Expanded(
                    child: oneColumn(context)
                        ? WholeWords(name, style: style)
                        : name.contains(' ') || name.length > 24
                        ? Text(
                            name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: style,
                          )
                        // One long word would break in half the width.
                        : FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(name, style: style),
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// One figure of a period: its number, its days, and a few short lines.
class FigureCard extends StatelessWidget {
  const FigureCard(this.figure, {super.key, required this.chart});
  final Figure figure;
  final Widget chart;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final (glyph, _) = lookOf(figure);
    final colours = coloursOf(context, figure);
    final (big, small) = figure.big;
    final line = text.bodySmall?.copyWith(
      height: 1.36,
      letterSpacing: -.2,
      color: colours.on,
    );
    return Semantics(
      container: true,
      child: _Card(
        colour: colours.block,
        ink: colours.on,
        iconColour: colours.on,
        icon: glyph.icon,
        name: figure.name,
        children: [
          // What follows the number moves below it where there is no room.
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 5,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  big,
                  style: bold(text.titleLarge)?.copyWith(
                    fontSize: 24,
                    height: 1.2,
                    letterSpacing: -.6,
                    color: colours.on,
                  ),
                ),
              ),
              if (small != null)
                Padding(
                  // Puts both on one line of writing.
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.textScalerOf(context).scale(2.5),
                  ),
                  child: Text(
                    small,
                    style: text.bodyLarge?.copyWith(
                      fontSize: 14,
                      letterSpacing: 0,
                      color: colours.on,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(padding: const EdgeInsets.only(right: 4), child: chart),
          const SizedBox(height: 8),
          for (final l in figure.lines) Text(keepWhole(l), style: line),
        ],
      ),
    );
  }
}

/// The best or the hardest day. A single one opens when you tap it.
class _MoodCard extends StatelessWidget {
  const _MoodCard(this.name, this.icon, this.of, {required this.onDay});
  final String name;
  final IconData icon;
  final MoodDay of;
  final ValueChanged<LocalDay> onDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = Palette.of(context);
    final day = of.day;
    final title = bold(theme.textTheme.titleLarge)
        ?.copyWith(fontSize: 20, height: 1.2);
    return MergeSemantics(
      child: Semantics(
        button: day != null,
        hint: day == null ? null : 'Open this day',
        child: _Card(
          colour: p.tint,
          ink: theme.colorScheme.onSurface,
          iconColour: theme.colorScheme.primary,
          icon: icon,
          name: name,
          onTap: day == null ? null : () => onDay(day),
          children: [
            if (oneColumn(context))
              WholeWords(of.title, style: title)
            else
              // "Wednesday" has to stay whole in half the width.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(of.title, style: title),
              ),
            Text(
              keepWhole(of.detail),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: p.softOnTint),
            ),
          ],
        ),
      ),
    );
  }
}
