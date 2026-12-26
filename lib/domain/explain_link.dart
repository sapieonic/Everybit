import '../data/database.dart';
import 'daily.dart';
import 'explain_question.dart' show asksForLink;
import 'explain_words.dart';
import 'health.dart';
import 'links.dart';
import 'tracker_type.dart';

/// Answers a typed question such as "Do I sleep worse after outside food?"
/// with the same comparison as Trends, or null if it isn't such a question.
///
/// This week against the weeks before would answer it wrongly: someone who
/// eats out just as often every week sees no change, however badly they sleep
/// after it.
///
/// [days] must be in order without holes, and end on the current day.
LinkResult? askedLink(
  String question,
  List<DailySummary> days,
  List<Tracker> trackers, {
  ClockFormat clock = clock24,
}) {
  final q = plainWords(question);
  final compares = asksForLink(question);
  final outcome = _outcome(q);
  if (outcome == null && !compares) return null;
  // "Did my mood and my sleep change this week?" asks for the week.
  // So does "Was my mood better this week?"
  if ((!compares || outcome == null) &&
      RegExp(r'\b(this|last|past) week\b|\bchanged?\b').hasMatch(q)) {
    return null;
  }
  // "How much coffee after 3 pm?" asks for an amount.
  if (outcome == null && RegExp(r'^how (many|much|often)\b').hasMatch(q)) {
    return null;
  }
  // The other numbers belong to the day itself, and not to the night after it.
  if (outcome == null && _otherNumber.hasMatch(q)) return null;

  final named = [
    for (final t in trackers)
      if (!t.hidden) (tracker: t, tag: null, score: howMuchNamed(q, t.name)),
    for (final tag in {for (final d in days) ...d.tags})
      (tracker: null, tag: tag, score: howMuchNamed(q, tag)),
  ].where((n) => n.score > 0).toList();
  if (named.isEmpty) return null;
  final best = named.reduce((a, b) => b.score > a.score ? b : a);
  // "Does coffee affect my mood?" is about two trackers and no night.
  if (outcome == null && named.where((n) => n.score == best.score).length > 1) {
    return null;
  }
  LinkResult compare(Habit h) => findLink(
    h,
    outcome ?? DayMetric.asleepMinutes,
    days,
    trackers,
    clock: clock,
  );
  final t = best.tracker;
  if (t == null) return compare(Habit.tag(best.tag!));
  switch (t.type) {
    case TrackerType.yesNo:
      return compare(Habit.yes(t.id));
    case TrackerType.rating:
      return compare(
        Habit.rated(t.id, RegExp(r'\b(low|bad|poor)\b').hasMatch(q) ? 3 : 4),
      );
    case TrackerType.amount || TrackerType.words:
      if (_time(question) case final minute?) {
        return compare(Habit.after(t.id, minute));
      }
      final any = compare(Habit.logged(t.id));
      // Logged nearly every day: then only the amount can tell days apart.
      if (t.type == TrackerType.words || any.stillNeededWithout == 0) {
        return any;
      }
      return compare(Habit.atLeast(t.id, _usualAmount(t, days)));
  }
}

/// The night or heart number that [q] names.
DayMetric? _outcome(String q) {
  for (final (words, metric) in _outcomes) {
    if (RegExp('\\b($words)\\b').hasMatch(q)) return metric;
  }
  return null;
}

const _outcomes = [
  (r'deep', DayMetric.deepMinutes),
  (r'rem', DayMetric.remMinutes),
  (r'awake|w[oa]ke( up)?|waking( up)?', DayMetric.awakeMinutes),
  (r'hrv|variability', DayMetric.variability),
  (r'breath(s|e|ing)?', DayMetric.breathing),
  (r'heart ?(rate|beat)?|pulse|resting', DayMetric.restingHeartRate),
  (r'sleep|sleeps|sleeping|slept|asleep|nights?', DayMetric.asleepMinutes),
];

final _otherNumber = RegExp(
  r'\b(steps?|walk(ed|ing)?|exercise|workouts?|calories|weigh(t|ed)?|fat|'
  r'distance|floors?|temperature|vo2|fitness|active)\b',
);

/// "after 3 pm", "past 15:00", or just "late".
int? _time(String question) {
  final q = question.toLowerCase();
  final m = RegExp(
    r'\b(?:after|past|from|later than) (\d{1,2})(?:[:.](\d{2}))?'
    r'(?: ?([ap])\.?m\b)?',
  ).firstMatch(q);
  if (m != null && (m[2] != null || m[3] != null)) {
    final hour = int.parse(m[1]!), minute = int.parse(m[2] ?? '0');
    if (hour < 24 && minute < 60) {
      return switch (m[3]) {
                'p' => hour % 12 + 12,
                'a' => hour % 12,
                _ => hour,
              } *
              60 +
          minute;
    }
  }
  // The time that Trends starts from as well.
  return RegExp(r'\b(late|evenings?|afternoons?)\b').hasMatch(q)
      ? 15 * 60
      : null;
}

/// Your goal, or an ordinary day. The same start as on Trends.
double _usualAmount(Tracker t, List<DailySummary> days) {
  if (t.goalValue case final goal? when goal > 0) return goal;
  final totals = [
    for (final d in days)
      if (d.trackers[t.id] case final s?) s.total,
  ]..sort();
  return totals.isEmpty ? 1 : totals[totals.length ~/ 2];
}
