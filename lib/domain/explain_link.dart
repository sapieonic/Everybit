import '../data/database.dart';
import 'daily.dart';
import 'explain_question.dart' show asksForLink;
import 'explain_words.dart';
import 'health.dart';
import 'links.dart';
import 'tracker_type.dart';

/// A comparison that was asked for.
typedef AskedLink = ({
  LinkResult result,

  /// The tracker or tag it is about.
  String name,

  /// Those that were named as well, and not compared.
  List<String> others,

  /// Whether the question plainly asks about the night after the habit.
  bool isHabitFirst,
});

/// Answers a typed question such as "Do I sleep worse after outside food?"
/// with the same comparison as Trends, or null if it isn't such a question.
///
/// This week against the weeks before would answer it wrongly: someone who
/// eats out just as often every week sees no change, however badly they sleep
/// after it.
///
/// [days] must be in order without holes, and end on the current day.
AskedLink? askedLink(
  String question,
  List<DailySummary> days,
  List<Tracker> trackers, {
  ClockFormat clock = clock24,
}) {
  final q = plainWords(question);
  // "What affects my mood?" is about no night, so there is nothing to compare.
  if (_outcome(q) == null) return null;
  // "Does sleep affect my mood?" is the other way round.
  final order = _orderIn(q, _names(days, trackers));
  if (order == _Order.nightFirst) return null;
  // "Did my mood and my sleep change this week?" asks for the week.
  if (!asksForLink(question) &&
      RegExp(r'\b(this|last|past) week\b|\bchanged?\b').hasMatch(q)) {
    return null;
  }

  final named = [
    for (final t in trackers)
      if (!t.hidden)
        (tracker: t, tag: null, name: t.name, score: howMuchNamed(q, t.name)),
    for (final tag in {for (final d in days) ...d.tags})
      (tracker: null, tag: tag, name: tag, score: howMuchNamed(q, tag)),
  ].where((n) => n.score > 0 && _outcomeBeside(n.name, q) != null).toList();
  if (named.isEmpty) return null;
  // "Late coffee" is a better match for "after late coffee" than "Coffee" is.
  final asked = nameWords(q);
  int said(String name) => nameWords(name).intersection(asked).length;
  int unsaid(String name) => nameWords(name).difference(asked).length;
  final best = named.reduce((a, b) {
    final order = [
      b.score.compareTo(a.score),
      said(b.name) - said(a.name),
      unsaid(a.name) - unsaid(b.name),
    ].firstWhere((c) => c != 0, orElse: () => 0);
    return order > 0 ? b : a;
  });
  final outcome = _outcomeBeside(best.name, q)!;
  // Only one can be compared. "Late coffee" doesn't name "Coffee" as well.
  final words = nameWords(best.name);
  final others = [
    for (final n in named)
      if (n.score == best.score &&
          n.name.toLowerCase() != best.name.toLowerCase() &&
          !words.containsAll(nameWords(n.name)) &&
          !nameWords(n.name).containsAll(words))
        n.name,
  ];
  AskedLink compare(Habit h) => (
    result: findLink(h, outcome, days, trackers, clock: clock),
    name: best.name,
    others: others,
    isHabitFirst: order == _Order.habitFirst,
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
      // The "late" of "Late coffee" is part of its name, and no time.
      final own = ' ${plainWords(best.name)} ';
      final isNamed = own.trim().contains(' ') && ' $q '.contains(own);
      if (_time(isNamed ? ' $q '.replaceAll(own, ' , ') : question)
          case final minute?) {
        return compare(Habit.after(t.id, minute));
      }
      final any = compare(Habit.logged(t.id));
      // Logged nearly every day: then only the amount can tell days apart.
      if (t.type == TrackerType.words || any.result.stillNeededWithout == 0) {
        return any;
      }
      return compare(Habit.atLeast(t.id, usualAmount(t, days)));
  }
}

/// Everything that can be compared with a night.
Set<String> _names(List<DailySummary> days, List<Tracker> trackers) => {
  for (final t in trackers)
    if (!t.hidden) t.name,
  for (final d in days) ...d.tags,
};

/// Whether [question] asks what sleep or the heart does to something you
/// logged, such as "Do I get headaches when I sleep less?" Trends only compares
/// the night after, and that would answer a different question.
bool asksWhatNightDoes(
  String question,
  List<DailySummary> days,
  List<Tracker> trackers,
) =>
    _orderIn(plainWords(question), _names(days, trackers)) == _Order.nightFirst;

/// What a question takes for the cause of the other.
enum _Order { habitFirst, nightFirst, unclear }

_Order _orderIn(String q, Set<String> names) {
  bool isHabit(String part) => names.any((n) => howMuchNamed(part, n) > 0);
  bool isNight(String part) => _outcome(part) != null;

  /// [cause] and [effect] as they stand in the question.
  _Order? order(String cause, String effect) =>
      isHabit(cause) && !isNight(cause) && isNight(effect)
      ? _Order.habitFirst
      : isNight(cause) && !isHabit(cause) && isHabit(effect)
      ? _Order.nightFirst
      : null;
  (String, String) split(RegExpMatch m) =>
      (q.substring(0, m.start), q.substring(m.end));

  // "Is my headache caused by poor sleep?", "Does my mood depend on sleep?"
  if (_passive.firstMatch(q) case final m?) {
    final (effect, cause) = split(m);
    if (order(cause, effect) case final o?) return o;
  }
  if (_verb.firstMatch(q) case final m?) {
    final (cause, all) = split(m);
    // In "Does my heart rate increase after smoking?", nothing increases the
    // smoking. What comes after such a word is no effect.
    final end = _condition.firstMatch(all)?.start ?? all.length;
    if (order(cause, all.substring(0, end)) case final o?) return o;
  }
  for (final m in _condition.allMatches(q)) {
    final (effect, cause) = split(m);
    if (order(cause, effect) case final o?) return o;
  }
  // "After a bad night, do I drink more coffee?"
  if (_firstCondition.firstMatch(q) case final m?) {
    final words = q.substring(m.end).split(' ');
    for (var i = 1; i < words.length; i++) {
      final cause = words.take(i).join(' '), effect = words.skip(i).join(' ');
      if (isHabit(cause) || isNight(cause)) {
        return order(cause, effect) ?? _Order.unclear;
      }
    }
  }
  return _Order.unclear;
}

final _passive = RegExp(
  r'\b(caused|triggered|affected|influenced|changed|improved|raised|lowered|'
  r'made (better|worse)|helped|hurt|explained) by\b|\bdepends? (up)?on\b|'
  r'\b(a |the )?(result|effect|because) of\b',
);
final _verb = RegExp(
  r'\bhelp(s|ed)? with\b|'
  r'\b(affect|impact|influence|change|lower|raise|cause|improve|help|hurt|'
  r'make|give|trigger|cost|ruin|reduce|increase|worsen|bring( on)?|lead to|'
  r'result in|mean)(s|d|ed)?\b|\bleads to\b',
);

/// Not "coffee after 4 pm" or "after lunch", which say when you had it.
final _condition = RegExp(
  r'\b(after|following|when|whenever|if|because( of)?|due to|from|since|'
  r'with(out)?|on (days|nights)( (after|with(out)?|when|that))?)\b'
  r'(?! (\d|(lunch|dinner|breakfast|noon|midnight)\b))',
);
final _firstCondition = RegExp(
  r'^(so |and |do i |does it )?(after|following|when|whenever|if|on (days|'
  r'nights) (after|with(out)?|when|that))\b',
);

/// The night or heart number that [q] names.
DayMetric? _outcome(String q) {
  for (final (words, metric) in _outcomes) {
    if (RegExp('\\b($words)\\b').hasMatch(q)) return metric;
  }
  return null;
}

/// The one that [q] names besides the tracker or tag called [name]. The "pulse"
/// of "What is my pulse?" is your own tracker, and not a heart rate to compare
/// it with as well.
DayMetric? _outcomeBeside(String name, String q) {
  final own = nameWords(name);
  return _outcome(
    q.split(' ').where((w) => !own.any(nameWords(w).contains)).join(' '),
  );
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
