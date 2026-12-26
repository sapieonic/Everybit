import 'dart:math';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'explain.dart';
import 'explain_link.dart';
import 'explain_question.dart';
import 'explain_subjects.dart';
import 'explain_topics.dart';
import 'explain_words.dart';
import 'health.dart';
import 'links.dart';
import 'meanings.dart';
import 'metrics.dart';
import 'statements.dart';

/// Everything saved that a question may need.
class ExplainData {
  ExplainData({
    required this.days,
    required this.trackers,
    this.tags = const {},
    this.medicines = const [],
    this.lastSync,
  });

  /// See [StatementBook].
  final List<DailySummary> days;
  final List<Tracker> trackers;

  /// Every tag you ever used.
  final Set<String> tags;

  /// The names of your medicines, also of those you stopped.
  final List<String> medicines;

  /// When your Fitbit data was last read, on the clock of this phone.
  final DateTime? lastSync;

  late final book = StatementBook(days, trackers);
}

/// What Explain does with a question. No reply ever holds words from the AI.
sealed class Reply {
  const Reply();
}

/// Not for this app, with where to go instead.
class Pointed extends Reply {
  const Pointed(this.kind);
  final QuestionKind kind;
}

/// Says what a word means.
class Meant extends Reply {
  const Meant(this.meaning);
  final Meaning meaning;
}

/// To be answered from the doses you marked.
class AboutDoses extends Reply {
  const AboutDoses();
}

/// About your numbers, but in a way Explain has no sentences for.
class NotCovered extends Reply {
  const NotCovered(this.why);
  final Uncovered why;
}

enum Uncovered {
  /// A time such as October or last year.
  time,

  /// The best day, a time of day, or days above a number.
  search,

  /// Doses at a time that they aren't counted for.
  doses,
}

/// Nothing at all was recorded in the last four weeks.
class NothingYet extends Reply {
  const NothingYet();
}

/// Sentences by the app.
class Said extends Reply {
  const Said(this.topic, {this.caveat, this.chosenByAi = false});
  final ExplainTopic topic;
  final Caveat? caveat;
  final bool chosenByAi;
}

/// What the sentences below it don't answer.
enum Caveat {
  /// Whether something is good, normal or enough.
  judgement,

  /// Why something is so.
  cause,

  /// Whether two things go together that Trends can't compare.
  pair,
}

/// The words alone don't say what it is about.
class Unclear extends Reply {
  const Unclear(this.topics, this.forAi, this.about);

  /// Everything there is to choose from.
  final List<Subject> topics;

  /// What the AI may choose from. Empty when it must not see the question.
  final List<Subject> forAi;

  /// The answer about some of them.
  final Said Function(List<Subject> chosen) about;
}

/// Finds the answer to a typed question.
Reply replyTo(
  String question,
  ExplainData data, {
  ClockFormat clock = clock24,
}) {
  final book = data.book;
  final kind = sortQuestion(
    question,
    names: [for (final t in book.trackers) t.name, ...data.tags],
    medicines: data.medicines,
  );
  switch (kind) {
    case QuestionKind.emergency || QuestionKind.doctor || QuestionKind.offTopic:
      return Pointed(kind);
    case QuestionKind.meaning:
      return Meant(meaningOf(question)!);
    case QuestionKind.doses:
      return _countsDoses(question, book.today)
          ? const AboutDoses()
          : const NotCovered(Uncovered.doses);
    case QuestionKind.judgement || QuestionKind.numbers:
      break;
  }

  final own = ownSubjects(question, book.trackers, data.tags);
  // "Sunday roast" is no Sunday, and "Night walk" has no steps.
  var q = plainWords(question);
  for (final s in own) {
    q = ' $q '.replaceAll(' ${plainWords(s.name)} ', ' , ').trim();
  }
  final time = AskedTime.of(q, book.today);
  if (time.isUnknown) return const NotCovered(Uncovered.time);

  final judges = kind == QuestionKind.judgement;
  if (time.days.isEmpty) {
    final link = askedLink(question, data.days, data.trackers, clock: clock);
    if (link != null) {
      return Said(
        topicFromLink(link, question: question),
        caveat: judges ? Caveat.judgement : null,
      );
    }
  }
  if (_search.hasMatch(q)) return const NotCovered(Uncovered.search);

  final metrics = metricsNamed(q);
  final subjects = [...own, for (final m in metrics) HealthSubject(m)];
  // "How was last night?"
  if (subjects.isEmpty && time.days.any((d) => d.isNight)) {
    subjects.add(const HealthSubject(DayMetric.asleepMinutes));
  }
  Said say(List<Subject> about, {Caveat? caveat, bool byAi = false}) => Said(
    ExplainTopic(
      question: question,
      statements: [..._answer(book, about, time), ..._freshness(data, about)],
    ),
    caveat: caveat,
    chosenByAi: byAi,
  );

  if (subjects.isNotEmpty) {
    return say(
      subjects,
      caveat: judges
          ? Caveat.judgement
          : _why.hasMatch(q)
          ? Caveat.cause
          : _pairs.hasMatch(q)
          ? Caveat.pair
          : null,
    );
  }
  if (judges && !_everything.hasMatch(q)) {
    return Said(
      ExplainTopic(question: question, statements: const []),
      caveat: Caveat.judgement,
    );
  }
  if (book.withData.isEmpty) return const NothingYet();
  if (_everything.hasMatch(q)) {
    final ExplainTopic all;
    if (time.days.isEmpty) {
      all = book.overview(question, time.lengths.firstOrNull ?? 7);
    } else {
      all = ExplainTopic(
        question: question,
        statements: [
          for (final x in _answer(book, book.withData, time))
            if (!x.isMissing) x,
        ],
      );
    }
    if (all.statements.isEmpty) return const NothingYet();
    return Said(
      ExplainTopic(
        question: question,
        statements: [...all.statements, ..._freshness(data, book.withData)],
        facts: all.facts,
      ),
      caveat: judges
          ? Caveat.judgement
          : _why.hasMatch(q)
          ? Caveat.cause
          : null,
    );
  }
  return Unclear(
    book.withData,
    mayAskAi(question, data)
        ? [
            for (final s in book.withData)
              if (s is HealthSubject || starterNames.contains(s.name)) s,
          ]
        : const [],
    (chosen) => say(chosen, byAi: true),
  );
}

/// Whether doses can be counted for the time in [question]: see `dosePeriod`.
bool _countsDoses(String question, LocalDay today) {
  final time = AskedTime.of(
    plainWords(question)
        .replaceAll(RegExp(r'\b(this|last|past|the) month\b'), ' '),
    today,
  );
  return !time.isUnknown &&
      !time.lengths.contains(90) &&
      time.days.every((d) => !d.isNight && today.daysSince(d.day) < 2) &&
      time.days.length < 2;
}

/// Looks for one day, a time of day, or days above or below a number.
final _search = RegExp(
  r'\b(highest|lowest|(?<!at )(most|least)|best|worst|longest|shortest|'
  r'biggest|smallest|maximum|minimum|record|peak|which (day|night|week)s?|'
  r'what (day|night|time)|when did|what time|bedtimes?|'
  r'(over|above|under|below|more than|less than|fewer than|at least|at most) '
  r'\d+|\d{1,2} ?(am|pm|a m|p m)|(at|after|before|past) \d{1,2} \d{2}|streak|'
  r'in a row)\b',
);

/// Asks about everything at once.
final _everything = RegExp(
  r"\b(changed?|differ\w*|stands? out|stood out|unusual|summary|recap|"
  r'overview|sum up|numbers|data|trends?|habits?|entries|logged|tracked|'
  r"compare|how (am|was) i doing|how (did|do) i do|about my (day|week))\b|^how('s| is| was| did) "
  r'(my |the )?((this |last |past )?week|day|yesterday|today|'
  r'((last |on )?\w+day))( go| going)?$',
);

final _why = RegExp(r"\b(why|reasons?|caus(e|es|ed|ing)|how come)\b");
final _pairs = RegExp(
  r'\b(affect(s|ed)?|effects?|impact(s|ed)?|influences?|links?|linked|'
  r'depends?|after|before|because of|when i|if i|helps?|related|'
  r'on (days|nights) with(out)?)\b',
);

/// The sentences about [subjects] for [time], or the latest day and the week
/// when the question names no time.
List<Statement> _answer(
  StatementBook book,
  List<Subject> subjects,
  AskedTime time,
) {
  final today = book.today;
  List<LocalDay> days(Subject s, ({LocalDay day, bool isNight}) d) {
    final m = s is HealthSubject ? s.metric : null;
    final next = d.day.addDays(1);
    if (m == DayMetric.restingHeartRate && d.isNight) return [d.day, next];
    if (m == null || !isNightly(m)) return [d.day];
    if (d.isNight) return [next];
    // "How did I sleep yesterday?" can mean either night.
    return d.day == today.addDays(-1) ? [today, d.day] : [d.day];
  }

  Iterable<Statement> about(Subject s) => [
    if (time.isNone) ?_latest(book, s),
    for (final d in time.days)
      for (final day in days(s, d)) ?book.onDay(s, day),
    for (final n in time.isNone ? const {7} : time.lengths) ...book.over(s, n),
  ];

  final all = <String, Statement>{};
  void add(Iterable<Statement> some) {
    for (final x in some) {
      all.putIfAbsent(x.id, () => x);
    }
  }

  for (final s in subjects) {
    add(about(s));
    // A night has more to tell, when it was measured. Over a week, that is
    // only worth a word when it changed.
    if (s is HealthSubject && s.metric == DayMetric.asleepMinutes) {
      for (final m in const [
        DayMetric.deepMinutes,
        DayMetric.remMinutes,
        DayMetric.awakeMinutes,
      ]) {
        add([
          for (final x in about(HealthSubject(m)))
            if (!x.isMissing &&
                (x.change == null ||
                    x.change == Change.up ||
                    x.change == Change.down))
              x,
        ]);
      }
    }
  }
  return all.values.toList();
}

Statement? _latest(StatementBook book, Subject s) {
  final now = book.onDay(s, book.today);
  final before = book.onDay(s, book.today.addDays(-1));
  switch (s) {
    case TagSubject():
      return null;
    case HealthSubject(
      metric: DayMetric.weight || DayMetric.bodyFat || DayMetric.vo2max,
    ):
      // Not measured every day.
      for (var ago = 0; ago < 28; ago++) {
        final x = book.onDay(s, book.today.addDays(-ago));
        if (x != null && !x.isMissing) return x;
      }
      return null;
    case HealthSubject(:final metric) when isNightly(metric):
      return now;
    case HealthSubject(:final metric) when growsUntilMidnight(metric):
      return before;
    case HealthSubject() || TrackerSubject():
      return now?.isMissing ?? true ? before : now;
  }
}

/// Says when Fitbit data is missing because it wasn't read, which otherwise
/// looks like a quiet day. A sentence, and no fact below it, as the ones above
/// it can't be understood without it.
List<Statement> _freshness(ExplainData data, List<Subject> about) {
  final at = data.lastSync, today = data.book.today;
  if (at == null ||
      !about.any((s) => s is HealthSubject) ||
      !DateTime.utc(at.year, at.month, at.day).isBefore(today.date)) {
    return const [];
  }
  final day = LocalDay(at.year, at.month, at.day);
  return [
    Statement(
      subject: 'fitbit',
      period: '$day',
      text:
          'Your Fitbit data was last read on ${fullDate(day, today)}. '
          'Anything measured after that isn’t in these numbers.',
    ),
  ];
}

// The AI on the phone ---------------------------------------------------------

/// The trackers that come with the app. The AI may see these names and those
/// of the daily health numbers, and no others.
const starterNames = {'Water', 'Coffee', 'Meals', 'Mood'};

/// Whether the AI may see [question]. Not with a word from the name of a
/// medicine, a tag or a tracker of yours in it, also when that has a small
/// typing mistake, and not with a word about medicine or illness.
bool mayAskAi(String question, ExplainData data) {
  if (isAboutHealth(question)) return false;
  final asked = nameWords(question);
  // "Travelling" for a tag called "travel".
  bool starts(String a, String b) =>
      min(a.length, b.length) >= 4 && (a.startsWith(b) || b.startsWith(a));
  bool names(String name) {
    final telling = tellingWords(name);
    return telling.isEmpty
        ? howMuchNamed(question, name) > 0
        : telling.any((t) => asked.any((a) => sameWord(a, t) || starts(a, t)));
  }

  return ![
    ...data.medicines,
    ...data.tags,
    for (final t in data.trackers)
      if (!starterNames.contains(t.name)) t.name,
  ].any(names);
}

/// Asks for numbers from a list of topics, and nothing else.
String topicPrompt(String question, List<Subject> topics) => [
  'Which topics is the question about? Reply only with their numbers from the '
      'list, at most 3, with commas in between. Reply 0 if none '
      'fits. Do not answer the question.',
  '',
  for (final (i, t) in topics.indexed) '${i + 1}. ${t.name}',
  '',
  'Question: ${plainWords(question)}',
].join('\n');

/// The topics that the AI chose, or empty for any reply but a few numbers from
/// the list.
List<Subject> readTopics(String reply, List<Subject> topics) {
  if (!RegExp(r'^\d{1,2}( ?, ?\d{1,2}){0,2}$').hasMatch(reply.trim())) {
    return const [];
  }
  final numbers = {for (final n in reply.split(',')) int.parse(n.trim())};
  return numbers.any((n) => n < 1 || n > topics.length)
      ? const []
      : [for (final n in numbers) topics[n - 1]];
}
