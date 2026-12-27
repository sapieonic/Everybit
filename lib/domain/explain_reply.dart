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
import 'tracker_type.dart';
import 'trends.dart';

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
  const NotCovered(this.why, {this.isInTrends = false});
  final Uncovered why;

  /// Whether Trends has what was asked about, so that it is worth opening.
  final bool isInTrends;
}

enum Uncovered {
  /// A time such as October or last year.
  time,

  /// The best day, a time of day, or days above a number.
  search,

  /// Doses at a time that they aren't counted for.
  doses,

  /// Blood oxygen, which Google doesn't share.
  oxygen,
}

final _oxygen = RegExp(r'\b(oxygen|spo2|oximeter|saturation)\b');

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
    case QuestionKind.offTopic when _oxygen.hasMatch(plainWords(question)):
      return const NotCovered(Uncovered.oxygen);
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
  var named = question.toLowerCase();
  for (final s in own) {
    final words = plainWords(s.name).split(' ').map(RegExp.escape);
    named = named.replaceAll(
      RegExp(
        '(?<![\\p{L}\\p{N}])${words.join('[^\\p{L}\\p{N}]+')}'
        '(?![\\p{L}\\p{N}])',
        unicode: true,
      ),
      ' , ',
    );
  }
  // Unless you keep it yourself, in a tracker of that name.
  if (_oxygen.hasMatch(named)) return const NotCovered(Uncovered.oxygen);
  final time = AskedTime.of(named, book.today);
  // Trends has no tags, no words and no oxygen.
  NotCovered notCovered(Uncovered why) {
    final inTrends = {
      for (final m in metricsWithData(data.days, book.trackers))
        switch (m) {
          HealthTrend(:final metric) => HealthSubject(metric).id,
          TrackerTrend(:final tracker) => TrackerSubject(tracker).id,
        },
    };
    final asked = {
      for (final s in own) s.id,
      for (final m in metricsNamed(time.rest)) HealthSubject(m).id,
    };
    return NotCovered(
      why,
      isInTrends: asked.isEmpty
          ? inTrends.isNotEmpty
          : asked.any(inTrends.contains),
    );
  }

  if (time.isUnknown) return notCovered(Uncovered.time);
  // Without the time, "the day before yesterday" isn't before anything.
  final q = time.rest;

  final judges = kind == QuestionKind.judgement;
  final link = time.days.isEmpty || asksForLink(q)
      ? askedLink(question, data.days, data.trackers, clock: clock)
      : null;
  if (link != null) {
    final compared = topicFromLink(link.result, question: question);
    final asked = [
      for (final d in time.days)
        for (final x in _answer(book, [
          HealthSubject(link.result.outcome),
        ], AskedTime.on(d)))
          x,
    ];
    return Said(
      ExplainTopic(
        question: question,
        statements: [
          ...asked,
          if (!time.isNone && !time.lengths.contains(LinkResult.nights))
            _linkNote,
          if (!link.isHabitFirst) _nightAfterNote,
          ...compared.statements,
          if (link.others.isNotEmpty)
            Statement(
              subject: 'note',
              period: 'others',
              text:
                  'This is only about “${link.name}”. Explain compares one '
                  'thing at a time, so ask about '
                  '${link.others.map((n) => '“$n”').join(' and ')} separately.',
            ),
        ],
        facts: compared.facts,
      ),
      caveat: judges ? Caveat.judgement : null,
    );
  }
  if (_search.hasMatch(q)) return notCovered(Uncovered.search);

  // "What did I eat yesterday?"
  if (_meals.hasMatch(q)) {
    final written = [
      for (final t in book.trackers)
        if (t.type == TrackerType.words &&
            (own.isEmpty || own.any((s) => s.name == t.name)))
          t,
    ];
    final words = [
      for (final t in written)
        for (final d
            in time.isNone
                ? [book.today, book.today.addDays(-1)]
                : [for (final d in time.days) d.day])
          ?book.wordsOn(t, d),
    ];
    if (words.isNotEmpty) {
      return Said(ExplainTopic(question: question, statements: words));
    }
    if (own.isEmpty) own.addAll(written.map(TrackerSubject.new));
  }

  final metrics = metricsNamed(q);
  final subjects = [...own, for (final m in metrics) HealthSubject(m)];
  // "How was last night?", "Was it a bad night?"
  if (subjects.isEmpty && time.days.any((d) => d.isNight)) {
    subjects.add(const HealthSubject(DayMetric.asleepMinutes));
  }
  Said say(List<Subject> about, {Caveat? caveat, bool byAi = false}) => Said(
    ExplainTopic(
      question: question,
      statements: [
        if (_isPartOfDay(time, about)) _wholeDayNote,
        ..._answer(book, about, time),
        ..._freshness(data, about),
      ],
    ),
    caveat: caveat,
    chosenByAi: byAi,
  );

  if (subjects.isNotEmpty) {
    return say(
      subjects,
      caveat: asksWhatNightDoes(question, data.days, data.trackers)
          ? Caveat.pair
          : judges
          ? Caveat.judgement
          : _why.hasMatch(q)
          ? Caveat.cause
          : _pairs.hasMatch(q) || subjects.length > 1 && _without.hasMatch(q)
          ? Caveat.pair
          : null,
    );
  }
  // "How was yesterday?", "Was Friday a good day?"
  final asksAll =
      _everything.hasMatch(q) ||
      _everything.hasMatch(plainWords(question)) ||
      !time.isNone && _howWas.hasMatch(q) ||
      judges && !time.isNone;
  if (judges && !asksAll) {
    return Said(
      ExplainTopic(question: question, statements: const []),
      caveat: Caveat.judgement,
    );
  }
  final caveat = judges
      ? Caveat.judgement
      : _why.hasMatch(q)
      ? Caveat.cause
      : null;
  if (asksAll && time.days.isNotEmpty) {
    final found = [
      for (final x in _answer(book, book.withData, time))
        if (!x.isMissing) x,
    ];
    return Said(
      ExplainTopic(
        question: question,
        statements: [
          if (time.isPart && found.isNotEmpty) _wholeDayNote,
          ...found,
          if (found.isEmpty)
            for (final d in time.days) book.nothingOn(d.day),
          ..._freshness(data, const [
            HealthSubject(DayMetric.steps),
          ], always: found.isEmpty),
        ],
      ),
      caveat: caveat,
    );
  }
  if (book.withData.isEmpty) return const NothingYet();
  if (asksAll) {
    final length = time.lengths.firstOrNull ?? 7;
    final all = book.overview(question, length);
    if (all.statements.isEmpty) return const NothingYet();
    return Said(
      ExplainTopic(
        question: question,
        statements: [...all.statements, ..._freshness(data, book.withData)],
        facts: all.facts,
      ),
      caveat: caveat,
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
    (chosen) => say(chosen, caveat: caveat, byAi: true),
  );
}

/// Links are never about one night or one week.
const _linkNote = Statement(
  subject: 'note',
  period: 'link',
  text:
      'One night or a few weeks can’t show whether two things go together, so '
      'this compares the last ${LinkResult.nights} days.',
);

/// For a question that doesn't plainly say which comes first.
const _nightAfterNote = Statement(
  subject: 'note',
  period: 'order',
  text: 'This looks at the night after, not the night before.',
);

const _wholeDayNote = Statement(
  subject: 'note',
  period: 'day',
  text: 'Explain only knows whole days, so this is about all of that day.',
);

/// "Yesterday morning", or "last night" for something that isn't sleep.
bool _isPartOfDay(AskedTime time, List<Subject> about) =>
    (time.isPart || time.days.any((d) => d.isNight)) &&
    about.any(
      (s) =>
          s is! HealthSubject ||
          !isNightly(s.metric) && s.metric != DayMetric.restingHeartRate,
    );

/// Whether doses can be counted for the time in [question]: see `dosePeriod`.
bool _countsDoses(String question, LocalDay today) {
  final plain = plainWords(question);
  final time = AskedTime.of(
    plain.replaceAll(RegExp(r'\b(this|last|past|the) month\b'), ' '),
    today,
  );
  return !time.isUnknown &&
      time.lengths.every((n) => n == 7 || n == 28) &&
      (time.days.isEmpty ||
          time.days.length == 1 &&
              !time.days.single.isNight &&
              today.daysSince(time.days.single.day) < 2 &&
              RegExp(r'\b(today|yesterday|this morning)\b').hasMatch(plain));
}

/// Looks for one day, a time of day, or days above or below a number.
final _search = RegExp(
  r'\b(highest|lowest|(?<!at )(most|least)|best|worst|longest|shortest|'
  r'biggest|smallest|maximum|minimum|record|peak|which (day|night|week)s?|'
  r'what (day|night|time)|when did|what time|bedtimes?|'
  r'(over|above|under|below|more than|less than|fewer than|at least|at most) '
  r'\d+|\d{1,2} ?(am|pm|a m|p m)|(at|after|before|past) \d{1,2} \d{2}|streak|'
  r'in a row|noon|midnight|dawn|lunch ?time|dinner ?time|(at|for|during|before|after) '
  r'(lunch|dinner|breakfast)|(?<!good )(mornings?|afternoons?|evenings?))\b',
);

/// Asks for the words you logged.
final _meals = RegExp(
  r"\b(what('s| is| was)?|which) .{0,12}\b(eat|ate|eaten|food|meals?|write|"
  r'wrote|written)\b|\bwhat did i have\b',
);

/// Asks about everything at once.
final _everything = RegExp(
  r"\b(changed?|differ\w*|stands? out|stood out|unusual|summary|recap|"
  r'overview|sum up|numbers|data|trends?|habits?|entries|log|logged|tracked|'
  r"compare|how (am|was) i doing|how (did|do) i do|about my (day|week))\b|^how('s| is| was| did) "
  r'(my |the )?((this |last |past )?week|day|yesterday|today|'
  r'((last |on )?\w+day))( go| going)?$',
);

/// What is left of "How was the day before yesterday?" without the time.
final _howWas = RegExp(r'^how (was|were|did)( my| the| on|,)*( go)?$');

final _why = RegExp(r"\b(why|reasons?|caus(e|es|ed|ing)|how come)\b");
final _pairs = RegExp(
  r'\b(affect(s|ed|ing)?|effects?|impact(s|ed|ing)?|influences?|links?|linked|'
  r'depends?|after|(?<!than )before|because of|due to|when (i|my)|if (i|my)|'
  r'help(s|ed|ing)?|matters?|(makes?|gives?) me|related|(?<!\bi )(raise|lower|improve|change|hurt)s? my|'
  r'on (days|nights) with(out)?)\b',
);

/// "How many days without coffee?" is about one thing.
final _without = RegExp(r'\bwithout\b');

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

  /// All of a longer time first, as that is what was asked.
  List<Statement> long(Subject s, int n) {
    if (n == 7 || time.isWeekByWeek) return book.over(s, n);
    final whole = book.whole(s, n);
    return [...whole, if (whole.any((x) => !x.isMissing)) ...book.over(s, n)];
  }

  Iterable<Statement> about(Subject s) => [
    if (time.isNone) ?_latest(book, s),
    for (final d in time.days)
      for (final day in days(s, d)) ?book.onDay(s, day),
    for (final n in time.isNone ? const {7} : time.lengths) ...long(s, n),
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
///
/// With [always], also when that was today.
List<Statement> _freshness(
  ExplainData data,
  List<Subject> about, {
  bool always = false,
}) {
  final at = data.lastSync, today = data.book.today;
  if (at == null || !about.any((s) => s is HealthSubject)) return const [];
  final day = LocalDay(at.year, at.month, at.day);
  if (day.compareTo(today) >= 0) {
    return [
      if (always)
        Statement(
          subject: 'fitbit',
          period: '$day',
          text: 'Your Fitbit data was last read today.',
        ),
    ];
  }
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

/// Whether the AI may see [question]. Not with a word about medicine or
/// illness, and not with a word from the name of a medicine, a tag or a tracker
/// of yours. A word with one slip counts too, if the one in the name has at
/// least three letters, and so does another form of it. When unsure, it says
/// no: tapping a topic works as well.
bool mayAskAi(String question, ExplainData data) {
  if (isAboutHealth(question)) return false;
  final words = plainWords(question).split(' ');
  final asked = {
    ...nameWords(question),
    // "T 4" for "T4", and "break up" for "breakup".
    for (var i = 1; i < words.length; i++) words[i - 1] + words[i],
  };
  // "Travelling" for a tag called "travel", and "therapist" for "therapy".
  bool alike(String a, String b) {
    if (isFormOf(a, b)) return true;
    final short = min(a.length, b.length), long = max(a.length, b.length);
    var same = 0;
    while (same < short && a[same] == b[same]) {
      same++;
    }
    return same >= 3 && same == short || same >= 4 && long - same <= 4;
  }

  final all = nameWords(question, letters: true);
  bool names(String name) {
    final telling = tellingWords(name);
    final whole = nameWords(name, letters: true);
    return telling.isEmpty
        ? whole.isNotEmpty && all.containsAll(whole)
        : telling.any(
            (t) => asked.any(
              (a) =>
                  a == t ||
                  !isCommonWord(a) &&
                      (sameWord(a, t, shortest: 3) || alike(a, t)),
            ),
          );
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
