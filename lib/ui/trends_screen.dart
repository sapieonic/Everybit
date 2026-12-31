import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/daily.dart';
import '../domain/explain.dart';
import '../domain/explain_topics.dart';
import '../domain/health.dart';
import '../domain/links.dart';
import '../domain/score.dart';
import '../domain/trends.dart';
import 'charts.dart';
import 'common.dart';
import 'explain_button.dart';
import 'health_words.dart';
import 'insight_providers.dart';
import 'link_section.dart';
import 'providers.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// Numbers over time, links between habits and nights, and your own score.
class TrendsScreen extends ConsumerWidget {
  const TrendsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final days = ref.watch(dailyProvider);
    final trackers = ref.watch(trackersProvider).value;
    final trend = ref.watch(trendChoiceProvider);
    final link = ref.watch(linkChoiceProvider);
    final rules = ref.watch(scoreRulesProvider);
    if (days == null ||
        trackers == null ||
        trend == null ||
        link == null ||
        rules == null) {
      return const SizedBox();
    }
    final score = rules.on ? ScoreTrend(rules, days) : null;
    final metrics = <Series>[
      ...metricsWithData(days, trackers),
      if (score != null && !score.isEmpty) score,
    ];
    final measured = days.any((d) => d.health.isNotEmpty);
    return ListView(
      padding: const EdgeInsets.fromLTRB(sides, 16, sides, belowList),
      children: [
        const ScreenTitle('Trends'),
        if (metrics.isEmpty)
          PlainCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nothing to show yet', style: text.titleMedium),
                const SizedBox(height: 6),
                const Text(
                  'This is where you see how things change over time. Log a '
                  'few things each day, and each one gets its own line '
                  'here.\n\n'
                  'Sleep, steps and heart rate join in once your Fitbit data '
                  'is in the app. Then you can also see whether a habit, such '
                  'as a late coffee, goes together with shorter nights. That '
                  'takes ${LinkResult.needed} days with the habit and '
                  '${LinkResult.needed} without.',
                ),
              ],
            ),
          )
        else ...[
          _TrendSection(
            days: days,
            trackers: trackers,
            metrics: metrics,
            choice: trend,
          ),
          if (measured)
            LinkSection(days: days, trackers: trackers, choice: link)
          else ...[
            const SectionTitle('Habits and nights'),
            const PlainCard(
              padding: EdgeInsets.all(16),
              child: Text(
                'This compares your habits with your sleep and heart numbers. '
                'There are none in the app yet.',
              ),
            ),
          ],
          if (measured || rules.on) _ScoreSection(days: days, rules: rules),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => context.push('/explain'),
            child: const Text(
              'Ask about your numbers',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
  }
}

/// The icon and the colour of what a trend shows.
Glyph _glyphOf(Series metric) => switch (metric) {
  HealthTrend(:final metric) => glyphOfMetric(metric),
  TrackerTrend(:final tracker) => Glyph.ofTracker(tracker),
  _ => Glyph.flag,
};

class _TrendSection extends ConsumerWidget {
  const _TrendSection({
    required this.days,
    required this.trackers,
    required this.metrics,
    required this.choice,
  });
  final List<DailySummary> days;
  final List<Tracker> trackers;
  final List<Series> metrics;
  final TrendChoice choice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Series? find(String? id) => metrics.where((m) => m.id == id).firstOrNull;
    final metric =
        find(choice.metricId) ??
        find(const HealthTrend(DayMetric.asleepMinutes).id) ??
        metrics.first;
    void choose({String? metricId, int? length}) =>
        chooseTrend(context, ref, metricId ?? metric.id, length: length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Picker<String>(
          label: 'What to show',
          value: metric.id,
          options: {for (final m in metrics) m.id: m.label},
          glyphs: {for (final m in metrics) m.id: _glyphOf(m)},
          onChanged: (id) => choose(metricId: id),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final n in TrendChoice.lengths)
              ChoiceChip(
                label: Text('$n days'),
                selected: n == choice.length,
                onSelected: (_) => choose(length: n),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _TrendCard(
          trend: Trend.of(metric, days, length: choice.length),
          hue: _glyphOf(metric).hue,
          normal: metric is HealthTrend
              ? NormalRange.before(days.last.day, days, metric.metric)
              : null,
          topic: metric is TrendMetric
              ? () => topicFromTrend(
                  metric,
                  days,
                  trackers,
                  length: choice.length,
                )
              : null,
        ),
      ],
    );
  }
}

/// What a number did over time: in words, as a line and, if you ask, day by
/// day.
class _TrendCard extends StatefulWidget {
  const _TrendCard({
    required this.trend,
    required this.hue,
    required this.normal,
    required this.topic,
  });
  final Trend trend;
  final Hue hue;
  final NormalRange? normal;

  /// Null where Explain has another place, as for your score.
  final ExplainTopic Function()? topic;

  @override
  State<_TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends State<_TrendCard> {
  bool _everyDay = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = Palette.of(context);
    final trend = widget.trend;
    final metric = trend.metric;
    final hasDays = trend.all.count > 0;
    final buttons = [
      if (widget.topic case final topic? when trend.enoughToCompare)
        ExplainButton(topic, about: metric.label),
      if (hasDays)
        Semantics(
          expanded: _everyDay,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              side: BorderSide(color: p.edge),
            ),
            onPressed: () => setState(() => _everyDay = !_everyDay),
            child: Text(
              _everyDay ? 'Hide the days' : 'See every day',
              textAlign: TextAlign.center,
            ),
          ),
        ),
    ];
    return PlainCard(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 14),
      radius: 28,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(trend.headline, style: text.titleLarge),
          const SizedBox(height: 4),
          Text(trend.detail, style: text.bodySmall),
          if (hasDays) ...[
            const SizedBox(height: 18),
            TrendChart(
              // What you picked on another line means nothing here.
              key: ValueKey((metric.id, trend.length)),
              trend,
              hue: widget.hue,
              normal: widget.normal,
            ),
            const SizedBox(height: 14),
            ChartKey(
              trend.averageText,
              mark: metric.isYesNo ? null : ChartKey.dashes(p.soft),
              isMain: true,
            ),
            if (widget.normal case final normal?) ...[
              const SizedBox(height: 4),
              ChartKey(
                _normalText(metric, normal),
                mark: ChartKey.band(p[widget.hue].pale),
              ),
            ],
            if (trend.isWeekly) ...[
              const SizedBox(height: 4),
              Text('Each dot is the average of a week.', style: text.bodySmall),
            ],
            if (metric is ScoreTrend) ...[
              const SizedBox(height: 4),
              Text(ScoreTrend.note, style: text.bodySmall),
            ],
            if (trend.leftOutText case final why?) ...[
              const SizedBox(height: 4),
              Text(why, style: text.bodySmall),
            ],
            if (metric.growsDuringDay) ...[
              const SizedBox(height: 4),
              Text(
                'Today isn’t in here yet, because it isn’t over.',
                style: text.bodySmall,
              ),
            ],
          ],
          if (buttons.isNotEmpty) ...[
            const SizedBox(height: 14),
            if (oneColumn(context))
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: buttons,
              )
            else
              Row(
                spacing: 8,
                children: [for (final b in buttons) Expanded(child: b)],
              ),
          ],
          if (hasDays && _everyDay) ...[
            const SizedBox(height: 8),
            _EveryDay(trend),
          ],
        ],
      ),
    );
  }

  static String _normalText(Series m, NormalRange n) {
    final (low, high) = (m.format(n.low), m.format(n.high));
    final range = low == high ? low : '$low to $high';
    // There can be far fewer workouts than days.
    return m is HealthTrend && m.metric == DayMetric.exerciseMinutes
        ? 'Normal for a day with a workout: $range, going by most of those in '
              'the last four weeks'
        : 'Normal for you: $range, going by most days of the last four weeks';
  }
}

/// Every value in words, for when a line isn't enough.
class _EveryDay extends StatelessWidget {
  const _EveryDay(this.trend);
  final Trend trend;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final now = trend.days.last.day.date;
    final m = trend.metric;
    return Column(
      children: [
        for (final (i, d) in trend.days.indexed.toList().reversed) ...[
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(formatDate(d.day.date, now: now)),
                        // Your words often explain an odd number.
                        if (d.words.isNotEmpty)
                          Text(shorten(d.words.join(', ')), style: small),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(switch (trend.values[i]) {
                    null => switch (m) {
                      HealthTrend(:final metric)
                          when d.leftOut.containsKey(metric) =>
                        '${m.format(d.leftOut[metric]!)}, left out',
                      _ => 'Nothing',
                    },
                    final v when m.isYesNo => v == 1 ? 'Yes' : 'No',
                    final v => m.format(v),
                  }),
                ],
              ),
            ),
          ),
          if (i > 0) const Divider(),
        ],
      ],
    );
  }
}

class _ScoreSection extends StatelessWidget {
  const _ScoreSection({required this.days, required this.rules});
  final List<DailySummary> days;
  final ScoreRules rules;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionTitle('Your own score'),
      PlainCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (rules.on)
              ..._score(context)
            else
              const Text(
                'One number from 0 to 100 for each day, by rules you choose, '
                'such as hours slept and steps.',
              ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () => context.push('/score'),
              child: Text(
                rules.on ? 'Change the rules' : 'Set up a score',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  List<Widget> _score(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = Palette.of(context);
    final today = days.last.day;
    // Last night may not have synced yet.
    final now = Score.of(rules, days, today);
    final before = Score.of(rules, days, today.addDays(-1));
    final useBefore = now.total == null && before.total != null;
    final score = useBefore ? before : now;
    final name = useBefore ? 'yesterday' : 'today';
    final shown = useBefore ? today.addDays(-1) : today;
    return [
      if (score.total case final total?) ...[
        Text.rich(
          TextSpan(
            text: '$total',
            style: text.displaySmall,
            children: [
              TextSpan(text: '  of 100 for $name', style: text.bodyMedium),
            ],
          ),
        ),
        if (score.isPartial)
          Text(
            'Part of it is missing, so this counts only the rest.',
            style: text.bodySmall,
          ),
      ] else
        Text(
          rules.parts.isEmpty
              ? 'Choose at least one thing to count.'
              : 'No score for today. Less than half of what you chose has '
                    'what it needs.',
        ),
      const SizedBox(height: 8),
      for (final s in score.parts)
        LabelledBar(
          name: s.part.measure.label,
          below: s.detail,
          value: s.counted ? '${s.points} of ${s.outOf}' : '–',
          fraction: s.counted && s.outOf! > 0 ? s.points! / s.outOf! : null,
          colour: p[glyphOfMetric(s.part.measure.metric).hue].deep,
        ),
      const SizedBox(height: 8),
      Text(
        'To see it over time, choose “Your own score” at the top.\n\n'
        '${ScoreRules.notGoogles}',
        style: text.bodySmall,
      ),
      if (topicFromScore(score, shown, today) case final topic?) ...[
        const SizedBox(height: 14),
        ExplainButton(() => topic, about: 'Your own score'),
      ],
    ];
  }
}
