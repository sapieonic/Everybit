import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/daily.dart';
import '../domain/explain_topics.dart';
import '../domain/health.dart';
import '../domain/links.dart';
import '../domain/score.dart';
import '../domain/trends.dart';
import 'charts.dart';
import 'common.dart';
import 'explain_button.dart';
import 'insight_providers.dart';
import 'link_section.dart';
import 'providers.dart';
import 'theme.dart';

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
    final metrics = metricsWithData(days, trackers);
    final measured = days.any((d) => d.health.isNotEmpty);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Text('Trends', style: text.headlineSmall),
        const SizedBox(height: 12),
        if (metrics.isEmpty) ...[
          Text('Nothing to show yet', style: text.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'This is where you see how things change over time. Log a few '
            'things each day, and each one gets its own line here.\n\n'
            'Sleep, steps and heart rate join in once your Fitbit data is in '
            'the app. Then you can also see whether a habit, such as a late '
            'coffee, goes together with shorter nights. That takes '
            '${LinkResult.needed} days with the habit and '
            '${LinkResult.needed} without.',
          ),
        ] else ...[
          _TrendSection(
            days: days,
            trackers: trackers,
            metrics: metrics,
            choice: trend,
          ),
          const SizedBox(height: 32),
          if (measured)
            LinkSection(days: days, trackers: trackers, choice: link)
          else ...[
            Text('Habits and nights', style: text.titleMedium),
            const SizedBox(height: 6),
            const Text(
              'This compares your habits with your sleep and heart numbers. '
              'There are none in the app yet.',
            ),
          ],
          if (measured || rules.on) ...[
            const SizedBox(height: 32),
            _ScoreSection(days: days, rules: rules),
          ],
          const SizedBox(height: 32),
          OutlinedButton(
            onPressed: () => context.push('/explain'),
            child: const Text('Ask about your numbers'),
          ),
        ],
      ],
    );
  }
}

class _TrendSection extends ConsumerWidget {
  const _TrendSection({
    required this.days,
    required this.trackers,
    required this.metrics,
    required this.choice,
  });
  final List<DailySummary> days;
  final List<Tracker> trackers;
  final List<TrendMetric> metrics;
  final TrendChoice choice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    TrendMetric? find(String? id) =>
        metrics.where((m) => m.id == id).firstOrNull;
    final metric =
        find(choice.metricId) ??
        find(const HealthTrend(DayMetric.asleepMinutes).id) ??
        metrics.first;
    final trend = Trend.of(metric, days, length: choice.length);
    void choose({String? metricId, int? length}) =>
        trySaving(ScaffoldMessenger.of(context), () async {
          await ref
              .read(insightsStoreProvider)
              .setPreference(
                TrendChoice.key,
                TrendChoice(
                  metricId: metricId ?? metric.id,
                  length: length ?? choice.length,
                ).encode(),
              );
          return true;
        });
    final normal = metric is HealthTrend
        ? NormalRange.before(days.last.day, days, metric.metric)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Picker<String>(
          label: 'What to show',
          value: metric.id,
          options: {for (final m in metrics) m.id: m.label},
          onChanged: (id) => choose(metricId: id),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final n in TrendChoice.lengths)
              ChoiceChip(
                label: Text('$n days'),
                selected: n == choice.length,
                onSelected: (_) => choose(length: n),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(trend.headline, style: text.titleLarge),
        const SizedBox(height: 4),
        Text(trend.detail, style: text.bodySmall),
        if (trend.enoughToCompare)
          ExplainButton(
            () => topicFromTrend(metric, days, trackers, length: choice.length),
          ),
        if (trend.all.count > 0) ...[
          const SizedBox(height: 16),
          TrendChart(trend),
          const SizedBox(height: 12),
          AverageKey(trend.averageText, dashed: !metric.isYesNo),
          if (normal != null) ...[
            const SizedBox(height: 4),
            Text(_normalText(metric, normal)),
          ],
          if (metric.growsDuringDay) ...[
            const SizedBox(height: 4),
            Text(
              'Today isn’t in here yet, because it isn’t over.',
              style: text.bodySmall,
            ),
          ],
          _Numbers(trend),
        ],
      ],
    );
  }

  static String _normalText(TrendMetric m, NormalRange n) {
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
class _Numbers extends StatelessWidget {
  const _Numbers(this.trend);
  final Trend trend;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    final now = trend.days.last.day.date;
    final m = trend.metric;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      title: Text(
        'See every day',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      children: [
        for (final (i, d) in trend.days.indexed.toList().reversed)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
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
                    null => 'Nothing',
                    final v when m.isYesNo => v == 1 ? 'Yes' : 'No',
                    final v => m.format(v),
                  }),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ScoreSection extends StatelessWidget {
  const _ScoreSection({required this.days, required this.rules});
  final List<DailySummary> days;
  final ScoreRules rules;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = Palette.of(context);
    void open() => context.push('/score');
    if (!rules.on) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Your own score', style: text.titleMedium),
          const SizedBox(height: 6),
          const Text(
            'One number from 0 to 100 for each day, by rules you choose, such '
            'as hours slept and steps.',
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: open,
            child: const Text('Set up a score', textAlign: TextAlign.center),
          ),
        ],
      );
    }
    final today = days.last.day;
    // Last night may not have synced yet.
    final now = Score.of(rules, days, today);
    final before = Score.of(rules, days, today.addDays(-1));
    final useBefore = now.total == null && before.total != null;
    final score = useBefore ? before : now;
    final name = useBefore ? 'yesterday' : 'today';
    final shown = useBefore ? today.addDays(-1) : today;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your own score', style: text.titleMedium),
        const SizedBox(height: 6),
        if (score.total case final total?) ...[
          Text.rich(
            TextSpan(
              text: '$total',
              style: text.displaySmall,
              children: [
                TextSpan(text: ' of 100 for $name', style: text.bodyMedium),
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
            colour: p[Hue.iris].deep,
          ),
        if (topicFromScore(score, shown, today) case final topic?)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ExplainButton(() => topic),
          ),
        const SizedBox(height: 8),
        Text(ScoreRules.notGoogles, style: text.bodySmall),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: open,
          child: const Text('Change the rules', textAlign: TextAlign.center),
        ),
      ],
    );
  }
}
