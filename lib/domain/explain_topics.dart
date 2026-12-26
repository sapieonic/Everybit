import 'explain.dart';
import 'links.dart';
import 'metrics.dart';
import 'trends.dart';

// The app does the sums. These hand over finished numbers and what may be said
// about them, so that an explanation never has to work anything out.

/// What to ask about a comparison of days with and without a habit.
ExplainTopic topicFromLink(LinkResult r) {
  String average(double? v) => v == null ? 'none' : formatMetric(r.outcome, v);
  final outcome = healthLabel(r.outcome);
  return ExplainTopic(
    question:
        'Is there a link between “${r.withName}” and '
        '${lowerFirst(outcome)}?',
    facts: [
      (label: 'Result', value: r.headline),
      (label: 'Days with “${r.withName}”', value: '${r.withHabit.count}'),
      (
        label: '$outcome after “${r.withName}”',
        value: average(r.withHabit.average),
      ),
      (label: 'Days with “${r.withoutName}”', value: '${r.withoutHabit.count}'),
      (
        label: '$outcome after “${r.withoutName}”',
        value: average(r.withoutHabit.average),
      ),
      (label: 'How sure', value: r.detail),
      (label: 'Keep in mind', value: LinkResult.caution),
    ],
  );
}

/// What to ask about one number over time.
ExplainTopic topicFromTrend(Trend t) {
  final label = t.metric.label;
  return ExplainTopic(
    question: '$label over the last ${t.length} days: what changed?',
    facts: [
      (label: 'Result', value: t.headline),
      if (t.all.count > 0) (label: 'Average', value: t.averageText),
      if (t.enoughToCompare) ...[
        (
          label: 'Average at the start',
          value: t.metric.format(t.comparison.before.average!),
        ),
        (
          label: 'Average at the end',
          value: t.metric.format(t.comparison.after.average!),
        ),
      ],
      (label: 'How sure', value: t.detail),
    ],
  );
}
