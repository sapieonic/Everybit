import 'explain.dart';
import 'links.dart';
import 'metrics.dart';
import 'trends.dart';

// The app does the sums. These hand over finished numbers and what may be said
// about them, so that an explanation never has to work anything out.

/// What to ask about a comparison of days with and without a habit.
ExplainTopic topicFromLink(LinkResult r) {
  final outcome = healthLabel(r.outcome);
  List<ExplainFact> side(LinkSide s) => [
    (label: 'Days with “${s.name}”', value: '${s.count}'),
    if (s.average case final average?)
      (
        label: '$outcome after “${s.name}”',
        value: formatMetric(r.outcome, average),
      ),
  ];
  return ExplainTopic(
    question:
        'Is there a link between “${r.withName}” and '
        '${lowerFirst(outcome)}?',
    facts: [
      (label: 'Result', value: r.headline),
      if (r.isCompared)
        (
          label: 'Difference after “${r.withName}”',
          value: _difference(r.difference, isClear: r.state == LinkState.clear),
        ),
      ...side(r.withHabit),
      ...side(r.withoutHabit),
      (label: 'Period', value: formatPeriod(LinkResult.nights)),
      (label: 'How sure', value: r.detail),
      if (r.isCompared) (label: 'How it compares', value: LinkResult.rule),
      (label: 'Keep in mind', value: LinkResult.caution),
    ],
  );
}

/// What to ask about one number over time.
ExplainTopic topicFromTrend(Trend t) {
  final label = t.metric.label;
  final part = formatPeriod(t.part);
  return ExplainTopic(
    question: '$label over the last ${t.length} days: what changed?',
    facts: [
      (label: 'Result', value: t.headline),
      if (t.hasAverages) ...[
        (
          label: 'Change',
          value: _difference(t.difference, isClear: t.averageChanged),
        ),
        (
          label: 'Average at the start',
          value: t.metric.format(t.comparison.before.average!),
        ),
        (
          label: 'Average at the end',
          value: t.metric.format(t.comparison.after.average!),
        ),
      ],
      if (t.daysText case final text?) (label: 'Days logged', value: text),
      if (t.all.count > 0)
        (label: 'Over the whole period', value: t.averageText),
      (label: 'Period', value: formatPeriod(t.length)),
      if (t.enoughToCompare)
        (label: 'Start and end', value: 'The first $part and the last $part'),
      (label: 'How sure', value: t.detail),
    ],
  );
}

String _difference(String? text, {required bool isClear}) => text == null
    ? 'None'
    : isClear
    ? text
    : '$text, which is within your usual ups and downs';
