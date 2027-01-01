import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/day.dart';
import '../domain/energy.dart';
import '../domain/summary.dart';
import 'charts.dart';
import 'common.dart';
import 'day_line.dart' show wallOf;
import 'energy_providers.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// "1,450 kcal". A part of one would only look exact.
String formatKcal(double v) => '${formatNumber(v.roundToDouble())} kcal';

/// Closer than this, two rough numbers are as good as the same.
const _aboutTheSame = 50;

/// "310 kcal less than you burned", as the end of a sentence.
String lessOrMore(double difference) => difference.abs() < _aboutTheSame
    ? 'about as much as you burned'
    : '${formatKcal(difference.abs())} '
          '${difference < 0 ? 'less' : 'more'} than you burned';

/// On Today: what you ate next to what you burned.
class CaloriesTile extends ConsumerWidget {
  const CaloriesTile({super.key, required this.day});
  final LocalDay day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = ref.watch(energyProvider((from: day, to: day)))?.single;
    return Tile(
      title: 'Calories',
      detail: e == null ? null : _words(e),
      leading: const TrackerIcon.glyph(Glyph.energy, size: 38),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => context.open('/calories'),
    );
  }

  static String _words(EnergyDay e) {
    final burned = switch (e.burned) {
      null => null,
      final b =>
        '${b.source == BurnSource.estimate ? 'about ' : ''}'
            '${formatKcal(b.kcal)}${e.isOver ? '' : ' so far'}',
    };
    return switch ((e.eaten, burned)) {
      (null, null) => 'What you eat, next to what you burn',
      (null, final b?) => 'Burned $b. No food logged.',
      (final a?, null) => 'Eaten ${formatKcal(a)}',
      (final a?, final b?) => 'Eaten ${formatKcal(a)}, burned $b',
    };
  }
}

/// What you ate and what you burned, day by day.
class CaloriesScreen extends ConsumerStatefulWidget {
  const CaloriesScreen({super.key});

  @override
  ConsumerState<CaloriesScreen> createState() => _CaloriesScreenState();
}

class _CaloriesScreenState extends ConsumerState<CaloriesScreen> {
  /// Null for the day on Today.
  LocalDay? _day;

  static const _days = 7;

  @override
  Widget build(BuildContext context) {
    final today = ref.watch(todayProvider);
    final LocalDay shown = ref.watch(shownDayProvider);
    final day = _day ?? shown;
    final week = ref.watch(
      energyProvider((from: day.addDays(1 - _days), to: day)),
    );
    final tracker = ref.watch(foodTrackerProvider).value;
    final entries = ref.watch(dayEntriesProvider(day)).value;
    final food = [
      for (final e in entries ?? const <Entry>[])
        if (e.trackerId == tracker?.id) e,
    ];
    return Scaffold(
      appBar: AppBar(title: const FittedTitle('Calories')),
      bottomNavigationBar: BottomButton(
        label: 'Log food',
        onPressed: () => context.open('/food', extra: _moment(day, today)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(sides, 4, sides, 24),
          children: [
            DayRow(
              label: dayNameAndDate(day, today),
              day: day,
              today: today,
              onChanged: (d) => setState(() => _day = d),
            ),
            const SizedBox(height: 4),
            if (week != null) ...[
              _DayCard(week.last),
              if (week.last.burned == null) ...[
                const SizedBox(height: TileGrid.gap),
                Tile(
                  title: 'Nothing burned to show',
                  detail: 'Tell about your body for an estimate',
                  leading: const Icon(Icons.accessibility_new_rounded),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.open('/body'),
                ),
              ],
            ],
            if (food.isNotEmpty) ...[
              const SectionTitle('What you ate'),
              RowsCard(rows: [for (final e in food.reversed) _FoodRow(e)]),
            ],
            if (week != null && week.any((e) => e.eaten != null)) ...[
              SectionTitle(
                day == today ? 'Last $_days days' : '$_days days up to here',
                detail: _average(week),
              ),
              RowsCard(
                rows: [
                  for (final e in week.reversed)
                    _DayRow(
                      e,
                      today: today,
                      most: _most(week),
                      onTap: () => setState(() => _day = e.day),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            Tile(
              title: 'Your body',
              detail: 'For an estimate on days without a Fitbit number',
              leading: const Icon(Icons.accessibility_new_rounded),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.open('/body'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Text(
                'Both numbers are estimates, also those of a watch, and can be '
                'off by a few hundred kcal a day. What you ate is only as '
                'complete as what you logged.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Now, or the same time of day on an older day.
  Moment? _moment(LocalDay day, LocalDay today) {
    if (day == today) return null;
    final now = ref.read(nowProvider)();
    return Moment.fromPhoneWall(day.wallAt(now.hour, now.minute));
  }

  static double _most(List<EnergyDay> days) => days.fold(
    1,
    (most, e) => [most, e.eaten ?? 0, e.burned?.kcal ?? 0].reduce(max),
  );

  static String _average(List<EnergyDay> days) =>
      switch (EnergyAverage.of(days)) {
        null =>
          'A day counts once it is over, and has both food and a number for '
              'what you burned.',
        final a when a.days == 1 =>
          'One of these days is over and has both numbers.',
        final a =>
          'On ${a.days} days with both numbers, you ate '
              '${formatKcal(a.eaten)} a day on average: '
              '${lessOrMore(a.difference)}.',
      };
}

Color _eatenColour(BuildContext context) =>
    Palette.of(context)[Glyph.meal.hue].deep;
Color _burnedColour(BuildContext context) =>
    Palette.of(context)[Glyph.energy.hue].deep;

class _DayCard extends StatelessWidget {
  const _DayCard(this.energy);
  final EnergyDay energy;

  @override
  Widget build(BuildContext context) {
    final e = energy;
    final burned = e.burned;
    final most = max(1, max(e.eaten ?? 0, burned?.kcal ?? 0));
    return PlainCard(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabelledBar(
            name: 'Eaten',
            below: e.eaten == null ? 'No food logged' : null,
            value: e.eaten == null ? '–' : formatKcal(e.eaten!),
            fraction: (e.eaten ?? 0) / most,
            colour: _eatenColour(context),
          ),
          LabelledBar(
            name: e.isOver ? 'Burned' : 'Burned so far',
            below: switch (burned?.source) {
              null => null,
              BurnSource.fitbit => 'From your Fitbit, rest included',
              BurnSource.estimate =>
                'An estimate from your body, steps and workouts',
            },
            value: burned == null ? '–' : formatKcal(burned.kcal),
            fraction: (burned?.kcal ?? 0) / most,
            colour: _burnedColour(context),
          ),
          if (_sentence(e) case final s?) ...[
            const SizedBox(height: 8),
            Text(s),
          ],
        ],
      ),
    );
  }

  static String? _sentence(EnergyDay e) => switch (e.difference) {
    final d? => 'You ate ${lessOrMore(d)}.',
    null when !e.isOver && e.burned != null =>
      'Today isn’t over. The two can be compared tomorrow.',
    null => null,
  };
}

class _FoodRow extends StatelessWidget {
  const _FoodRow(this.entry);
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final what = entry.note ?? '';
    return Semantics(
      button: true,
      hint: 'Edit',
      child: InkWell(
        onTap: () => context.open('/entry/${entry.id}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${formatTime(context, wallOf(entry))}, '
                      '${formatKcal(entry.number ?? 0)}',
                      style: text.bodyLarge,
                    ),
                    if (what.isNotEmpty) Text(what, style: text.bodySmall),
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

/// One day of the week, with a thin bar for each number.
class _DayRow extends StatelessWidget {
  const _DayRow(
    this.energy, {
    required this.today,
    required this.most,
    required this.onTap,
  });
  final EnergyDay energy;
  final LocalDay today;
  final double most;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final e = energy;
    final text = Theme.of(context).textTheme;
    Widget bar(double? v, Color colour) => ExcludeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: LinearProgressIndicator(
          value: ((v ?? 0) / most).clamp(0, 1).toDouble(),
          minHeight: 6,
          color: colour,
          backgroundColor: Palette.of(context).track,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
    String amount(double? v) =>
        v == null ? '–' : formatNumber(v.roundToDouble());
    final name = e.day == today
        ? 'Today, so far'
        : DateFormat('EEE d MMM').format(e.day.date);
    return Semantics(
      button: true,
      hint: 'Show this day',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 12,
                  children: [
                    Text(name, style: text.bodyLarge),
                    Text(
                      '${amount(e.eaten)} eaten, '
                      '${amount(e.burned?.kcal)} burned',
                      semanticsLabel: [
                        e.eaten == null
                            ? 'no food logged'
                            : '${amount(e.eaten)} eaten',
                        e.burned == null
                            ? 'burned unknown'
                            : '${amount(e.burned!.kcal)} burned',
                      ].join(', '),
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
              bar(e.eaten, _eatenColour(context)),
              bar(e.burned?.kcal, _burnedColour(context)),
            ],
          ),
        ),
      ),
    );
  }
}
