import '../data/database.dart';
import '../data/health_store.dart' show DayNumbers;
import 'daily.dart';
import 'day.dart';
import 'explain.dart';
import 'health.dart';
import 'links.dart';
import 'metrics.dart';
import 'score.dart';
import 'statements.dart';
import 'trends.dart';

// What the Explain buttons show.

/// A comparison of days with and without a habit, in the words of Trends.
ExplainTopic topicFromLink(LinkResult r, {String? question}) {
  final outcome = lowerFirst(healthLabel(r.outcome));
  Statement say(String part, String text) => Statement(
    subject: 'health:${r.outcome.code}',
    period: '${LinkResult.nights} days/$part',
    text: text,
  );
  // "Tagged “travel”" has its own quotes.
  String quoted(String name) => name.contains('“') ? name : '“$name”';
  String side(LinkSide s) =>
      '${formatMetric(r.outcome, s.average!)} after '
      '${s.count == 1 ? '1 day' : '${s.count} days'} '
      '${s.name.contains('“') ? lowerFirst(s.name) : 'with “${s.name}”'}';
  return ExplainTopic(
    question:
        question ??
        'Is there a link between ${quoted(r.withName)} and $outcome?',
    statements: [
      say(
        'link',
        '${quoted(r.withName)} and your $outcome, over the last '
            '${LinkResult.nights} days: ${r.headline}.',
      ),
      if (r.isCompared)
        say(
          'averages',
          'The average was ${side(r.withHabit)}, and ${side(r.withoutHabit)}.',
        ),
      say('detail', r.detail),
      if (r.isCompared) say('caution', '${LinkResult.caution}.'),
    ],
    facts: [
      if (r.isCompared) (label: 'How it compares', value: LinkResult.rule),
    ],
  );
}

/// One number over time.
ExplainTopic topicFromTrend(
  TrendMetric m,
  List<DailySummary> days,
  List<Tracker> trackers, {
  required int length,
}) => ExplainTopic(
  question: '${m.label} over the last $length days: what changed?',
  statements: StatementBook(days, trackers).over(switch (m) {
    HealthTrend(:final metric) => HealthSubject(metric),
    TrackerTrend(:final tracker) => TrackerSubject(tracker),
  }, length),
);

/// The night you woke up from on [day].
ExplainTopic topicFromNight(LocalDay day, DayNumbers numbers, LocalDay today) =>
    ExplainTopic(
      question: day == today
          ? 'How did you sleep last night?'
          : 'How did you sleep in the night to ${fullDate(day, today)}?',
      statements: [
        for (final m in const [
          DayMetric.asleepMinutes,
          DayMetric.inBedMinutes,
          DayMetric.deepMinutes,
          DayMetric.remMinutes,
          DayMetric.lightMinutes,
          DayMetric.awakeMinutes,
        ])
          if (numbers[m] case final v?)
            StatementBook.healthOnDay(m, v, day, today),
      ],
    );

/// Your own score, and where its points came from. Null without a score.
ExplainTopic? topicFromScore(Score s, LocalDay day, LocalDay today) {
  final total = s.total;
  if (total == null) return null;
  final when = day == today ? 'today' : 'yesterday';
  Statement say(String part, String text) =>
      Statement(subject: 'score', period: '$day/$part', text: text);
  return ExplainTopic(
    question: 'Where does your score for $when come from?',
    statements: [
      say('total', 'Your own score for $when is $total of 100.'),
      for (final p in s.parts)
        say(
          p.part.measure.code,
          p.counted
              ? '${p.part.measure.label} gave ${p.points} of ${p.outOf} '
                    'points: ${p.detail}. '
                    '${p.part.measure.explain(p.part.target)}'
              : '${p.part.measure.label}: ${lowerFirst(p.detail)}.',
        ),
      say('own', ScoreRules.notGoogles),
    ],
    facts: [
      (
        label: when == 'today' ? 'Today' : 'Yesterday',
        value: fullDate(day, today),
      ),
    ],
  );
}
