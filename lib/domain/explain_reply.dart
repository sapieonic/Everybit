import 'dart:math';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'explain.dart';
import 'explain_app.dart';
import 'explain_link.dart';
import 'explain_question.dart';
import 'explain_subjects.dart';
import 'explain_topics.dart';
import 'explain_words.dart';
import 'health.dart';
import 'links.dart';
import 'meanings.dart';
import 'period.dart';
import 'score.dart';
import 'statements.dart';
import 'tracker_type.dart';
import 'trends.dart';

/// Everything saved that a question may need.
class ExplainData {
  ExplainData({
    required this.days,
    required this.trackers,
    this.tags = const {},
    this.earlier = const [],
    this.medicines = const [],
    this.lastSync,
    this.score,
  });

  /// See [StatementBook]. As many as Trends reads, so that both say the same.
  final List<DailySummary> days;

  /// All days before those, back to the first with anything in it. For months,
  /// and for when something was last.
  final List<DailySummary> earlier;
  final List<Tracker> trackers;

  /// Every tag you ever used.
  final Set<String> tags;

  /// The names of your medicines, also of those you stopped.
  final List<String> medicines;

  /// When your Fitbit data was last read, on the clock of this phone.
  final DateTime? lastSync;

  /// The rules of your own score. Null when you never chose any.
  final ScoreRules? score;

  late final book = StatementBook(days, trackers);
  late final _all = [...earlier, ...days];

  /// About every day there is.
  late final history = StatementBook(_all, trackers);

  /// About one week or month.
  StatementBook during(Period p) => StatementBook.during(p, _all, trackers);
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

/// About Everybit itself.
class AboutApp extends Reply {
  const AboutApp(this.help);
  final AppHelp help;
}

/// To be answered from the naps that the Fitbit recorded, from one day to
/// another.
class AboutNaps extends Reply {
  const AboutNaps(
    this.days,
    this.when, {
    this.isLast = false,
    required this.hasSleep,
    this.notes = const [],
  });
  final DaySpan days;

  /// "today", "last week".
  final String when;

  /// Whether only the last one of them was asked for.
  final bool isLast;

  /// Whether the Fitbit ever recorded any sleep. Without it, "no nap" would
  /// claim too much.
  final bool hasSleep;

  /// To stand below the answer.
  final List<Statement> notes;
}

/// To be answered from the doses you marked.
class AboutDoses extends Reply {
  const AboutDoses();
}

/// About your numbers, but in a way Explain has no sentences for.
class NotCovered extends Reply {
  const NotCovered(this.why, {this.isInTrends = false, this.isBedtime = false});
  final Uncovered why;

  /// Whether Trends has what was asked about, so that it is worth opening.
  final bool isInTrends;

  /// Whether it asks when you went to bed or woke up, which Sleep shows.
  final bool isBedtime;
}

enum Uncovered {
  /// A time such as last year or the weekends.
  time,

  /// The best day, a time of day, or days above a number.
  search,

  /// Doses at a time that they aren't counted for.
  doses,

  /// Blood oxygen, which Google doesn't share.
  oxygen,

  /// Your score for more than one day.
  score,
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

  /// How it was in a place.
  place,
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
  int firstWeekday = DateTime.sunday % 7,
}) {
  Reply to(String q) =>
      _replyTo(q, data, clock: clock, firstWeekday: firstWeekday);
  final reply = to(question);
  final foundNothing =
      reply is Unclear ||
      reply is Pointed && reply.kind == QuestionKind.offTopic;
  final slip = foundNothing ? _slipIn(question, data) : null;
  if (slip == null) return reply;
  // The rules for a doctor and for emergencies see the name in its place too.
  return switch (to(slip.meant)) {
    Said(:final topic, :final caveat) when topic.statements.isNotEmpty => Said(
      ExplainTopic(
        question: question,
        statements: [
          Statement(
            subject: 'note',
            period: 'slip',
            text:
                'Everybit took “${slip.typed}” for your tracker '
                '“${slip.name}”.',
          ),
          ...topic.statements,
        ],
        facts: topic.facts,
      ),
      caveat: caveat,
    ),
    final Pointed other => other,
    final NotCovered other => other,
    _ => reply,
  };
}

/// "How much cofee did I drink?", when only one of your trackers fits. Null for
/// a question that isn't plainly about you, for short names, and for a slip in
/// the first letter: "food" is not "mood", and "later" is not "water".
({String typed, String name, String meant})? _slipIn(
  String question,
  ExplainData data,
) {
  final plain = plainWords(question);
  if (isAboutHealth(plain) || !RegExp(r'\b(i|my)\b').hasMatch(plain)) {
    return null;
  }
  bool isSlip(String typed, String word) =>
      typed != word &&
      typed[0] == word[0] &&
      !isCommonWord(typed) &&
      sameWord(typed, word);
  final found = [
    for (final typed in {...plain.split(' ')})
      for (final t in data.book.trackers)
        for (final word in tellingWords(t.name))
          if (isSlip(nameWords(typed).firstOrNull ?? typed, word))
            (typed: typed, name: t.name, word: word),
  ];
  if (found.length != 1) return null;
  final (:typed, :name, :word) = found.single;
  if (data.medicines.any((m) => tellingWords(m).any((w) => isSlip(typed, w)))) {
    return null;
  }
  final meant = question.replaceAll(
    RegExp(
      '(?<![\\p{L}\\p{N}])${RegExp.escape(typed)}(?![\\p{L}\\p{N}])',
      unicode: true,
      caseSensitive: false,
    ),
    word,
  );
  return (typed: typed, name: name, meant: meant);
}

Reply _replyTo(
  String question,
  ExplainData data, {
  required ClockFormat clock,
  required int firstWeekday,
}) {
  final book = data.book, readings = OwnReadings(data.trackers);
  final names = [for (final t in book.trackers) t.name, ...data.tags];
  QuestionKind sort(List<String> names) =>
      sortQuestion(question, names: names, medicines: data.medicines);
  var kind = sort(names);
  // "What is my glucose now?", with a tracker called Blood sugar. Only for a
  // question that would be turned away, so none is taken from a doctor.
  if (kind == QuestionKind.offTopic && readings.otherNames.isNotEmpty) {
    kind = sort([...names, ...readings.otherNames]);
  }
  switch (kind) {
    case QuestionKind.offTopic when _oxygen.hasMatch(plainWords(question)):
      return const NotCovered(Uncovered.oxygen);
    case QuestionKind.emergency || QuestionKind.doctor || QuestionKind.offTopic:
      return Pointed(kind);
    case QuestionKind.app:
      return AboutApp(appHelpFor(plainWords(question))!);
    case QuestionKind.meaning:
      return Meant(meaningOf(question)!);
    case QuestionKind.doses:
      return asksLastDose(question, book.today) ||
              !_lastTime.hasMatch(plainWords(question)) &&
                  !_firstTime.hasMatch(plainWords(question)) &&
                  _countsDoses(question, book.today, firstWeekday)
          ? const AboutDoses()
          : const NotCovered(Uncovered.doses);
    case QuestionKind.judgement || QuestionKind.numbers:
      break;
  }

  final own = ownSubjects(question, book.trackers, data.tags);
  bool isEmpty(Subject s) => data.history.lastTime(s).isMissing;
  // Your own weight comes before the one from the scale, once it has any.
  if (metricsNamed(question).isNotEmpty) {
    own.removeWhere(
      (s) =>
          StatementBook.isReading(s) &&
          (isEmpty(s) || readings.isAboutFitbit(question)),
    );
  }
  if (own.isEmpty) {
    own.addAll(readings.namedIn(question).where((s) => !isEmpty(s)));
  }
  final instead = readings.insteadOf(own);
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
  if (own.isEmpty && _oxygen.hasMatch(named)) {
    return const NotCovered(Uncovered.oxygen);
  }
  // "When was my last headache?" asks for no time but for one entry.
  final asksLast = _lastTime.hasMatch(plainWords(named));
  if (asksLast) {
    named = plainWords(named).replaceAll(_lastTime, ' ').trim();
  }
  final asksFirst = !asksLast && _firstTime.hasMatch(plainWords(named));
  if (asksFirst) {
    named = plainWords(named).replaceAll(_firstTime, ' ').trim();
  }
  final time = AskedTime.of(named, book.today, firstWeekday: firstWeekday);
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
      for (final m in metricsNamed(time.rest))
        if (!instead.contains(m)) HealthSubject(m).id,
    };
    return NotCovered(
      why,
      isInTrends: asked.isEmpty
          ? inTrends.isNotEmpty
          : asked.any(inTrends.contains),
      isBedtime: why == Uncovered.search && _bedtime.hasMatch(time.rest),
    );
  }

  if (time.isUnknown) return notCovered(Uncovered.time);
  final judges = kind == QuestionKind.judgement;
  if (!judges && own.isEmpty && asksAboutNaps(question)) {
    // They are told for one time only, and "last" is the last of all.
    if (asksLast && !time.isNone) return notCovered(Uncovered.search);
    if (time.days.length + time.periods.length + time.lengths.length > 1) {
      return notCovered(Uncovered.time);
    }
    // "Do naps affect my sleep?"
    if (_pairs.hasMatch(time.rest) && metricsNamed(time.rest).isNotEmpty) {
      return Said(
        ExplainTopic(question: question, statements: const []),
        caveat: Caveat.pair,
      );
    }
    return _naps(data, time, isLast: asksLast);
  }
  // Without the time, "the day before yesterday" isn't before anything.
  final q = time.rest;
  final caveat = judges
      ? Caveat.judgement
      : _why.hasMatch(q)
      ? Caveat.cause
      : null;

  final link =
      !asksLast && !asksFirst && (time.days.isEmpty && time.periods.isEmpty) ||
          asksForLink(q)
      ? askedLink(question, data.days, data.trackers, clock: clock)
      : null;
  if (link != null) {
    final compared = topicFromLink(link.result, question: question);
    final asked = [
      for (final d in time.days)
        for (final x in _answer(
          data,
          [HealthSubject(link.result.outcome)],
          AskedTime.on(d),
          clock,
        ))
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
  final metrics = metricsNamed(q).difference(instead);
  if ((asksLast || asksFirst) && (own.isNotEmpty || metrics.isNotEmpty)) {
    // "When did I last sleep 8 hours?" looks for a number, and so does "When
    // did I last reach my goal?". "When was my
    // last headache in October?" for the last one of some days.
    if (!time.isNone || RegExp(r'\d').hasMatch(q) || asksAboutGoal(q)) {
      return notCovered(Uncovered.search);
    }
    // The Fitbit measured before its numbers reached the app.
    if (asksFirst &&
        metrics.any((m) => !StatementBook.isReading(HealthSubject(m)))) {
      return notCovered(Uncovered.search);
    }
    return Said(
      ExplainTopic(
        question: question,
        statements: [
          for (final s in [...own, for (final m in metrics) HealthSubject(m)])
            data.history.lastTime(s, clock: clock, isFirst: asksFirst),
        ],
      ),
      caveat: caveat,
    );
  }
  if (_search.hasMatch(q)) return notCovered(Uncovered.search);
  if (asksAboutGoal(q)) {
    return Said(
      _goals(question, data, own, metrics, time, firstWeekday),
      caveat: caveat,
    );
  }
  if (own.isEmpty && asksAboutScore(q)) {
    return _score(question, data, time, caveat);
  }

  // "What did I eat yesterday?"
  var asksWords = false;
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
    asksWords =
        written.isNotEmpty && time.periods.isNotEmpty | time.lengths.isNotEmpty;
  }

  final subjects = [...own, for (final m in metrics) HealthSubject(m)];
  // "How was last night?", "Was it a bad night?"
  if (subjects.isEmpty && time.days.any((d) => d.isNight)) {
    subjects.add(const HealthSubject(DayMetric.asleepMinutes));
  }
  Said say(List<Subject> about, {Caveat? caveat, bool byAi = false}) => Said(
    ExplainTopic(
      question: question,
      statements: [
        if (asksWords) _wordsNote,
        if (_isPartOfDay(time, about)) _wholeDayNote,
        ..._answer(data, about, time, clock),
        ..._freshness(data, about, time: time),
      ],
    ),
    caveat: caveat,
    chosenByAi: byAi,
  );

  if (subjects.isNotEmpty) {
    return say(
      subjects,
      caveat: _inPlace(question, q, own)
          ? Caveat.place
          : asksWhatNightDoes(question, data.days, data.trackers)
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
  if (asksAll && time.days.isNotEmpty) {
    final found = [
      for (final x in _answer(data, book.withData, time, clock))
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
  final hasNothing = ![...data.earlier, ...data.days].any(_hasAny);
  if (asksAll && time.periods.isNotEmpty && !hasNothing) {
    return Said(
      ExplainTopic(
        question: question,
        statements: [
          for (final p in time.periods) ..._allIn(question, data, p),
          ..._freshness(data, book.withData, time: time),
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

const _wordsNote = Statement(
  subject: 'note',
  period: 'words',
  text:
      'Explain can only show your words for single days. Ask about one, such as '
      'yesterday.',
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
bool _countsDoses(String question, LocalDay today, int firstWeekday) {
  final plain = plainWords(question);
  final time = AskedTime.of(plain, today, firstWeekday: firstWeekday);
  return !time.isUnknown &&
      time.periods.length +
              (time.days.isEmpty ? 0 : 1) +
              (time.lengths.isEmpty ? 0 : 1) <
          2 &&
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
  r'what (day|night|time)|when (did|do|does)|what time|bedtimes?|'
  r'(over|above|under|below|more than|less than|fewer than|at least|at most) '
  r'\d+|\d{1,2} ?(am|pm|a m|p m)|(at|after|before|past) \d{1,2} \d{2}|streak|'
  r'in a row|noon|midnight|dawn|lunch ?time|dinner ?time|(at|for|during|before|after) '
  r'(lunch|dinner|breakfast)|(?<!good )(mornings?|afternoons?|evenings?))\b',
);

/// Asks when something was last, or how long ago.
final _lastTime = RegExp(
  r'\bwhen (was|were|is|did|have)( (my|the|i|we))* (last|latest|most recent)\b'
  r'( time( i)?)?|\b(the |my )?last time( (i|we|that i))?\b|'
  r'\b(how (long|many (days|weeks))\b.{0,20}|days |weeks |time )\bsince'
  r'( (was|did|is))?( (i|my|the|we))*( last)?\b|'
  r'\bhow (long|many (days|weeks)) ago( (was|did|is))?( (i|my|the|we))*'
  r'( last)?\b',
);

/// "What was my first weight?" Not "my first week", which is a time.
final _firstTime = RegExp(
  r'\b(what|when|which) (was|were|is|did)( (my|the|i))*( very)? first( time)?'
  r'( i)?\b(?! (day|night|week|month|year|morning|evening)s?\b)',
);

/// "How often did I weigh myself?"
final _howOften = RegExp(r'\bhow (often|many (days|times))\b');

/// "When did I last take Crocin?" asks for the last dose of all, and for no
/// count. Not for one that you skipped, or for the last of some days.
bool asksLastDose(String question, LocalDay today) {
  final q = plainWords(question);
  return _lastTime.hasMatch(q) &&
      !RegExp(r'\b(skip|skipped|miss|missed|forgot|forget)\b').hasMatch(q) &&
      AskedTime.of(q.replaceAll(_lastTime, ' ').trim(), today).isNone;
}

/// Asks when you go to bed or wake up.
final _bedtime = RegExp(
  r'\bbedtimes?\b|\b(go|going|went|get|got|gone|gotten) (to|in|into|out of) '
  r'(bed|sleep)\b|\b(in|to) bed\b|\b(fall|fell) asleep\b|'
  r'\b(w[oa]ke|get up|got up)\b|\bi( \w+)? sleep$',
);

/// "Did I sleep better in Lisbon?", or "at home". A name has a capital letter.
bool _inPlace(String question, String q, List<Subject> own) {
  if (own.any((s) => s is TagSubject)) return false;
  return RegExp(
        r'\b(at|in) (home|work|the office|office|hotels?|a hotel|the hotel|'
        r'hospital|school|college|the village|the mountains|the city)\b|'
        r'\b(abroad|on (vacation|a trip|trips))\b',
      ).hasMatch(q) ||
      RegExp(r'\b(in|at|near) (\p{Lu}\p{Ll}\S*)', unicode: true)
          .allMatches(question)
          .any((m) => q.split(' ').contains(plainWords(m[2]!)));
}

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
  r'(my |the )?((this |last |past )?(week|month)|day|yesterday|today|'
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

/// The sentences about [subjects] for [time], or the latest day and the last
/// days when the question names no time.
List<Statement> _answer(
  ExplainData data,
  List<Subject> subjects,
  AskedTime time,
  ClockFormat clock,
) {
  final book = data.book, today = book.today;
  final periods = {for (final p in time.periods) p: data.during(p)};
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
    if (n == 7) return book.over(s, n);
    final whole = book.whole(s, n);
    return [...whole, if (whole.any((x) => !x.isMissing)) ...book.over(s, n)];
  }

  /// The last week, or 90 days for a weight of once a week: that never has the
  /// values that a comparison of weeks needs.
  List<Statement> lately(Subject s) {
    final week = book.over(s, 7);
    return StatementBook.isReading(s) &&
            week.first.change == Change.tooEarly &&
            book.hasSeveral(s)
        ? long(s, 90)
        : week;
  }

  /// What today has so far, where the averages leave it out. The last 7 or 14
  /// days are full days, also for your weight.
  Statement? soFar(Subject s, [int? length]) =>
      StatementBook.growsToday(s) ||
          s is TrackerSubject && length != null && length <= 14
      ? book.soFar(s)
      : null;

  Iterable<Statement> about(Subject s) => [
    if (time.isNone) ..._latest(data, s, clock),
    for (final d in time.days)
      for (final day in days(s, d)) ...[
        ?book.onDay(s, day),
        // Weighed on Monday, and asked on Friday.
        if (StatementBook.isReading(s) &&
            day == today &&
            book.onDay(s, day)!.isMissing)
          data.history.lastTime(s, clock: clock),
      ],
    for (final MapEntry(key: p, value: during) in periods.entries) ...[
      ...during.inPeriod(s),
      if (p.contains(today)) ?soFar(s),
    ],
    if (time.isNone)
      ...lately(s)
    else
      for (final n in time.lengths)
        if (long(s, n) case final asked) ...[
          ...asked,
          // Without anything else, last night is not left unsaid.
          ?(asked.every((x) => x.isMissing) ? book.soFar(s) : soFar(s, n)),
        ],
  ];

  final all = <String, Statement>{};
  void add(Iterable<Statement> some) {
    for (final x in some) {
      all.putIfAbsent(x.id, () => x);
    }
  }

  add([for (final during in periods.values) ?during.whichDays]);
  for (final s in subjects) {
    final countsDays = _howOften.hasMatch(time.rest);
    add(about(s).where((x) => countsDays || !StatementBook.saysHowOften(s, x)));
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

/// What to say first when no time was asked for: today when it has anything,
/// or else yesterday. The same for all that you log and all that grows during
/// the day, so that "How much coffee?" and "How many steps?" mean the same day.
List<Statement> _latest(ExplainData data, Subject s, ClockFormat clock) {
  final book = data.book;
  if (StatementBook.isReading(s)) {
    final x = data.history.lastTime(s, clock: clock);
    return [if (!x.isMissing) x];
  }
  if (s is TagSubject) return const [];
  final now = book.onDay(s, book.today)!;
  if (!now.isMissing || s is HealthSubject && isNightly(s.metric)) return [now];
  final before = book.onDay(s, book.today.addDays(-1))!;
  // With nothing on both days, the sentence about the week says enough.
  return [if (!before.isMissing) before];
}

/// What changed in [p]. While it is too early to tell, also what changed in the
/// last days, whichever week or month they are in.
List<Statement> _allIn(String question, ExplainData data, Period p) {
  final during = data.during(p), today = data.book.today;
  final all = during.overviewOfPeriod(question).statements;
  final isClear = all.any((x) => x.change != Change.tooEarly);
  final length = p.kind == PeriodKind.week ? 7 : 28;
  final last = isClear || !p.contains(today) || data.book.withData.isEmpty
      ? const <Statement>[]
      : data.book.overview(question, length).statements;
  return [
    ?during.whichDays,
    if (last.any((x) => x.change != Change.tooEarly)) ...[
      Statement(
        subject: 'note',
        period: 'too early/$p',
        text:
            'It is too early to say what changed ${periodName(p, today)}, so '
            'here are the last $length ${length == 7 ? 'full ' : ''}days.',
      ),
      ...last,
    ] else if (all.isEmpty)
      Statement(
        subject: 'all',
        period: '${p.kind.word} ${p.first}',
        text: during.days.any((d) => p.contains(d.day) && _hasAny(d))
            ? 'There is nothing to compare it with.'
            : 'Nothing is recorded for ${periodName(p, today)}.',
        isMissing: true,
      )
    else
      ...all,
  ];
}

bool _hasAny(DailySummary d) => d.loggedAnything || d.health.isNotEmpty;

/// How often you kept to the goals that a question is about.
ExplainTopic _goals(
  String question,
  ExplainData data,
  List<Subject> own,
  Set<DayMetric> metrics,
  AskedTime time,
  int firstWeekday,
) {
  final today = data.book.today;
  bool hasGoal(Tracker t) => t.type == TrackerType.amount && t.goalKind != null;
  final named = [
    for (final s in own)
      if (s is TrackerSubject) s.tracker,
  ];
  final asked = named.isEmpty && metrics.isEmpty ? data.book.trackers : named;
  // Without a time, this week and this month, or the last ones that have a day.
  Period started(Period p) => p.first == today ? p.previous : p;
  Statement note(String about, String text) =>
      Statement(subject: 'note', period: 'goal/$about', text: text);
  final periods = time.isNone
      ? {
          started(Period.week(today, firstWeekday: firstWeekday)),
          started(Period.month(today)),
        }
      : time.periods;
  return ExplainTopic(
    question: question,
    statements: [
      if (metrics.isNotEmpty)
        note(
          'fitbit',
          'Everybit has no goals for what your Fitbit measures. You can only '
              'set one for a tracker with an amount.',
        )
      else if (!asked.any(hasGoal) && named.isEmpty)
        note(
          'none',
          'None of your trackers has a goal. You can set one for a tracker '
              'with an amount, under Trackers.',
        ),
      for (final t in asked)
        if (hasGoal(t)) ...[
          for (final d in time.days) data.book.goalOn(t, d.day),
          for (final p in periods) ?data.during(p).goalInPeriod(t),
          for (final n in time.lengths) data.book.goalOver(t, n),
          if ((time.isNone ||
                  time.lengths.isNotEmpty ||
                  periods.any((p) => p.contains(today))) &&
              data.book.soFar(TrackerSubject(t)) != null)
            data.book.goalOn(t, today),
        ] else if (named.isNotEmpty)
          note(
            t.id,
            t.type == TrackerType.amount
                ? '“${t.name}” has no goal. You can set one under Trackers.'
                : '“${t.name}” can’t have a goal, as only a tracker with an '
                      'amount can.',
          ),
    ],
  );
}

/// Your own score for one day.
Reply _score(
  String question,
  ExplainData data,
  AskedTime time,
  Caveat? caveat,
) {
  final rules = data.score, today = data.book.today;
  if (rules == null || !rules.on) return AboutApp(scoreHelp);
  if (time.lengths.isNotEmpty ||
      time.periods.isNotEmpty ||
      time.days.length > 1) {
    return const NotCovered(Uncovered.score);
  }
  final day = time.days.firstOrNull?.day ?? today;
  ExplainTopic? of(LocalDay d) =>
      topicFromScore(Score.of(rules, data.days, d), d, today);
  final asked = of(day);
  // Last night may not have synced yet.
  final before = asked == null && day == today ? of(today.addDays(-1)) : null;
  return Said(
    ExplainTopic(
      question: question,
      statements: [
        if (asked == null)
          Statement(
            subject: 'score',
            period: '$day/none',
            text:
                'There is no score for ${whenWas(day, today).replaceFirst('on ', '')}. Less than half '
                'of what you chose has what it needs.',
            isMissing: true,
          ),
        ...?(asked ?? before)?.statements,
      ],
      facts: (asked ?? before)?.facts ?? const [],
    ),
    caveat: caveat,
  );
}

Reply _naps(ExplainData data, AskedTime time, {required bool isLast}) {
  final today = data.book.today;
  const sleep = HealthSubject(DayMetric.asleepMinutes);
  Reply on(LocalDay from, LocalDay to, String when) => AboutNaps(
    (from: from, to: to.compareTo(today) > 0 ? today : to),
    when,
    isLast: isLast,
    hasSleep: !data.history.lastTime(sleep).isMissing,
    notes: _freshness(data, const [sleep], time: time),
  );
  // As far back as Explain knows single nights.
  final length = isLast ? LinkResult.nights : time.lengths.firstOrNull;
  if (length != null) {
    return on(today.addDays(1 - length), today, 'in the last $length days');
  }
  if (time.periods.firstOrNull case final p?) {
    final name = periodName(p, today);
    final isMonth = p.kind == PeriodKind.month && !p.contains(today);
    return on(p.first, p.last, isMonth ? 'in $name' : name);
  }
  final day = time.days.firstOrNull?.day ?? today;
  return on(day, day, whenWas(day, today));
}

/// Says when Fitbit data is missing because it wasn't read, which otherwise
/// looks like a quiet day. A sentence, and no fact below it, as the ones above
/// it can't be understood without it.
///
/// With [always], also when that was today. Not for a [time] that was over by
/// then.
List<Statement> _freshness(
  ExplainData data,
  List<Subject> about, {
  bool always = false,
  AskedTime? time,
}) {
  final at = data.lastSync, today = data.book.today;
  if (at == null || !about.any((s) => s is HealthSubject)) return const [];
  final day = LocalDay(at.year, at.month, at.day);
  if (time != null &&
      time.periods.isNotEmpty &&
      time.days.isEmpty &&
      time.lengths.isEmpty &&
      time.periods.every((p) => p.last.compareTo(day) < 0)) {
    return const [];
  }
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
    ...words,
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

  // "Nights" is as common as "night", and no slip in "Fights".
  bool isCommon(String word) => nameWords(word).every(isCommonWord);

  final all = nameWords(question, letters: true);
  bool names(String name) {
    final own = plainWords(name).split(' ');
    // "T4" for "T 4".
    if (own.length > 1 && asked.contains(own.join())) return true;
    // Also as they are written, or a slip in the ending would hide one: "ksises"
    // is close to "Kisses", but not to its "kiss".
    final telling = {
      ...tellingWords(name),
      for (final w in own)
        if (tellingWords(w).isNotEmpty) w,
    };
    final whole = nameWords(name, letters: true);
    return telling.isEmpty
        ? whole.isNotEmpty && all.containsAll(whole)
        : telling.any(
            (t) => asked.any(
              (a) =>
                  a == t ||
                  !isCommon(a) && (sameWord(a, t, shortest: 3) || alike(a, t)),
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
