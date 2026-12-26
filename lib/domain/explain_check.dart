import 'explain.dart';
import 'explain_question.dart' show asksForLink;
import 'explain_words.dart';
import 'quantities.dart';

// How an answer is checked
//
// No list of wrong answers can ever be complete, so this works the other way
// round. An answer is shown only when all of it is understood:
//
// 1. Every word is on a list of plain words for describing numbers, or is part
//    of the facts. So there is no way to say "dangerous", "reduces" or
//    "melatonin".
// 2. Every number is in the facts, and is used for the right thing: the right
//    metric, and the right side of a comparison.
// 3. "More" and "less" fit the facts, and a link is only named when the facts
//    name one.
//
// Many harmless answers fail this. That is fine: the plain facts are always
// there instead.

/// Removes the decoration a model may add around plain sentences.
String tidyAnswer(String raw) => raw
    .replaceAll(RegExp(r'```\w*|\*+|^#+ *|^[-•] +', multiLine: true), '')
    .replaceFirst(RegExp(r'^\s*answer:\s*', caseSensitive: false), '')
    .replaceAll("'", '’')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Says what is wrong with [answer], or null if it may be shown.
///
/// Notes among the [facts] don't count: they can say anything.
AnswerProblem? checkAnswer(
  String answer, {
  required String question,
  required List<ExplainFact> facts,
}) {
  final sentences = answer
      .replaceAll(RegExp(r'\bvs\.', caseSensitive: false), 'vs')
      .split(RegExp(r'(?<=[.!?])\s+'))
      .where((s) => s.trim().isNotEmpty)
      .toList();
  if (sentences.isEmpty || sentences.length > 7 || answer.length > 900) {
    return AnswerProblem.shape;
  }
  if (isAboutHealth(answer)) return AnswerProblem.claims;
  final reader = _Reader(question, _Known(factsForAi(facts)));
  for (final s in sentences) {
    if (reader.read(s) case final problem?) return problem;
  }
  return null;
}

/// Lower case, digits for number words, and "not" for every "n’t".
String _plain(String text) => simplify(text)
    .replaceAllMapped(
      RegExp(r'(?<!\d |beats |breaths )\ban? (hour|minute)\b'),
      (m) => '1 ${m[1]}',
    )
    .replaceAll(RegExp("['‘`´]"), '’')
    .replaceAll(RegExp(r'\b(can’t|cannot)\b'), 'can not')
    .replaceAll(RegExp(r'\bwon’t\b'), 'will not')
    .replaceAll('n’t', ' not')
    .replaceAll(RegExp('[“”"]'), '')
    .replaceAll(eatingOut, 'eatout')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

// What the facts say -----------------------------------------------------------

/// Two sides of the facts that get compared: this week and the weeks before,
/// the end and the start of a period, or days with and without a habit. The
/// first of each is [here].
class _Compared {
  _Compared({
    required this.strong,
    required this.weak,
    required this.here,
    required this.there,
    required this.gap,
    required this.direction,
    this.whole = const [],
    this.hereOf = const [],
    this.thereOf = const [],
    this.countsDays = false,
    this.clear,
  });

  /// Words that name it, and words that may name others as well. "Sleep" can
  /// be all sleep, or deep sleep.
  final Set<String> strong, weak;
  final List<Quantity> here, there, gap;

  /// The average of everything, where there is one.
  final List<Quantity> whole;

  /// The 7 of "2 of 7 days", which must not turn into "on 7 days".
  final List<Quantity> hereOf, thereOf;

  /// Whether it says on how many days something was logged. Null for a yes or
  /// no over time: "more" and "on more days" are the same there.
  final bool? countsDays;

  /// 1 when [here] is more, -1 when it is less, 0 for the same. Null when the
  /// facts don't say.
  final int? direction;

  /// Whether the gap is more than ordinary ups and downs. Null when the facts
  /// don't say.
  final bool? clear;

  bool get asleep => weak.contains('slept');

  /// Whether "about the same" is a fair thing to say.
  bool get muchTheSame {
    if (clear != null) return !clear!;
    if (direction == 0) return true;
    if (here.isEmpty || there.isEmpty) return false;
    final (a, b) = (here.first.value, there.first.value);
    return direction != null && (a - b).abs() <= b.abs() * .03;
  }
}

enum _Kind { week, trend, link }

class _Known {
  _Known(List<ExplainFact> facts) {
    final value = {for (final f in facts) f.label: f.value};
    final sides = [
      for (final f in facts)
        if (RegExp(r'^Days with “(.*)”$').firstMatch(f.label) case final m?)
          m[1]!,
    ];
    final sure = value['How sure'] ?? '';
    final clear = sure.contains('is bigger than your usual ups and downs');
    // How big the difference is.
    final gap = [
      for (final f in facts)
        if (f.label == 'Change' || f.label.startsWith('Difference after “'))
          ...findQuantities(f.value),
    ];
    // Everything else only adds days and dates that belong to no side.
    final rest = <Quantity>[];
    if (sides.length == 2) {
      kind = _Kind.link;
      withName = _plain(sides[0]);
      withoutName = _plain(sides[1]);
      final averages = [
        for (final side in sides)
          facts
              .where(
                (f) =>
                    f.label.endsWith(' after “$side”') &&
                    !f.label.startsWith('Difference'),
              )
              .firstOrNull,
      ];
      final (strong, weak) = _wordsFor(
        averages[0]?.label.split(' after “').first ?? '',
      );
      final (a, b) = (
        findQuantities(averages[0]?.value ?? ''),
        findQuantities(averages[1]?.value ?? ''),
      );
      List<Quantity> days(String side) =>
          findQuantities('${value['Days with “$side”']} days');
      compared.add(
        _Compared(
          strong: strong,
          weak: weak,
          here: [...a, ...days(sides[0])],
          there: [...b, ...days(sides[1])],
          gap: gap,
          direction: _direction(a, b),
          clear: clear,
        ),
      );
      rest.addAll(findQuantities('${value['Period']} ; $sure'));
    } else if (value['Result'] case final result?) {
      kind = _Kind.trend;
      final ends = value['Start and end'] ?? '';
      part = int.tryParse(RegExp(r'last (\d+)\b').firstMatch(ends)?[1] ?? '');
      final (strong, weak) = _wordsFor(
        result.split(RegExp(r':| rose from | fell from ')).first,
      );
      final (end, start) = (
        value['Average at the end'],
        value['Average at the start'],
      );
      if (end != null && start != null) {
        final stars = RegExp(r' of 5$');
        if (stars.hasMatch(end)) fiveStars = true;
        final a = findQuantities(end.replaceFirst(stars, ''));
        final b = findQuantities(start.replaceFirst(stars, ''));
        compared.add(
          _Compared(
            strong: strong,
            weak: weak,
            here: a,
            there: b,
            gap: gap,
            whole: findQuantities(value['Over the whole period'] ?? ''),
            direction: _direction(a, b),
            clear: clear,
            countsDays: end.endsWith('%') ? null : false,
          ),
        );
      }
      // "Logged on 14 of 14 days at the start, and on 7 of 14 at the end".
      final logged = findQuantities(value['Days logged'] ?? '');
      if (logged.length == 4) {
        final [before, beforeOf, after, afterOf] = logged;
        compared.add(
          _Compared(
            strong: strong,
            weak: weak,
            here: [after],
            there: [before],
            hereOf: [afterOf],
            thereOf: [beforeOf],
            gap: const [],
            direction: (after.value / afterOf.value).compareTo(
              before.value / beforeOf.value,
            ),
            clear: sure.contains('Logged on'),
            countsDays: true,
          ),
        );
      }
      rest.addAll(findQuantities('${value['Period']} ; $ends'));
    } else {
      kind = _Kind.week;
      for (final f in facts) {
        final c = _week(f);
        c == null ? rest.addAll(findQuantities(f.value)) : compared.add(c);
      }
    }
    neutral = [
      for (final q in rest)
        if (const {'days', 'weeks', 'months'}.contains(q.unit) || _isWhen(q)) q,
      if (kind == _Kind.week) ...findQuantities('7 days, 21 days, 3 weeks'),
      // Clock times in a name, such as "Coffee after 15:00". Other numbers in
      // names stay out, so that no name can put "3 h" into an answer.
      for (final f in facts) ...findQuantities(f.label).where(_isWhen),
    ];
    fiveStars |= facts.any((f) => f.label.endsWith('out of 5'));
    words = {
      ..._vocabulary,
      for (final c in compared) ...[...c.strong, ...c.weak],
      for (final f in facts)
        for (final w in _wordsIn(_plain('${f.label} ; ${f.value}')))
          if (!_loaded.hasMatch(w)) ...[w, _other(w)],
    };
  }

  late final _Kind kind;
  final compared = <_Compared>[];

  /// The two names in a link, such as "coffee after 15:00".
  String? withName, withoutName;

  /// Whether some numbers are ratings out of 5.
  bool fiveStars = false;

  /// How many days the start and the end of a trend each have.
  int? part;

  static bool _isWhen(Quantity q) =>
      q.kind == QuantityKind.clock || q.kind == QuantityKind.date;

  /// Whether [q] is a date, a time of day or a number of days that belongs to
  /// neither side.
  bool isNeutral(Quantity q) =>
      neutral.any((n) => q.unit == n.unit && q.matches(n));

  /// Numbers that belong to neither side, such as how many days were compared.
  late final List<Quantity> neutral;

  /// Every word an answer may use.
  late final Set<String> words;
}

int? _direction(List<Quantity> here, List<Quantity> there) =>
    here.isEmpty || there.isEmpty
    ? null
    : here.first.value.compareTo(there.first.value);

/// Reads a fact such as "58 bpm this week (6 days), 61 bpm before (20 days),
/// 3 bpm less this week".
_Compared? _week(ExplainFact f) {
  final m = RegExp(
    r'^(.*?)(?: this week( \(\d+ days?\))?, )(.*?)(?: before)( \(\d+ days?\))?'
    r'(?:, (.*?)(more|less|higher|lower|change)( this week)?)?$',
  ).firstMatch(f.value);
  if (m == null) return null;
  final name = f.label.split(
    RegExp(r', (average|days logged|total on|average rating|days with a yes)'),
  );
  final (strong, weak) = _wordsFor(name.first.replaceFirst('Days tagged ', ''));
  (List<Quantity>, List<Quantity>) read(String text) {
    final all = findQuantities(text);
    if (!text.contains(' of ') || all.length != 2) return (all, const []);
    // For 7 of 7, both are true.
    return (all[0].value == all[1].value ? all : [all[0]], [all[1]]);
  }

  final (here, hereOf) = read(m[1]!);
  final (there, thereOf) = read(m[3]!);
  return _Compared(
    strong: strong,
    weak: weak,
    here: [...here, ...findQuantities(m[2] ?? '')],
    there: [...there, ...findQuantities(m[4] ?? '')],
    gap: findQuantities(m[5] ?? ''),
    hereOf: hereOf,
    thereOf: thereOf,
    countsDays: hereOf.isNotEmpty,
    direction: switch (m[6]) {
      'more' || 'higher' => 1,
      'less' || 'lower' => -1,
      'change' => 0,
      _ => null, // 3 of 7 days and 8 of 21 days can't be compared like that.
    },
  );
}

/// The words for one of the app's own numbers, or for a tracker or tag.
(Set<String>, Set<String>) _wordsFor(String label) => switch (label
    .toLowerCase()) {
  'asleep' ||
  'time asleep' => (const {}, const {'sleep', 'slept', 'asleep', 'sleeping'}),
  'in bed' || 'time in bed' => (const {'bed'}, const {}),
  'deep sleep' => (const {'deep'}, const {'sleep'}),
  'rem sleep' => (const {'rem'}, const {'sleep'}),
  'light sleep' => (const {'light'}, const {'sleep'}),
  'awake in the night' => (const {'awake'}, const {}),
  'resting heart rate' => (const {'resting'}, const {'heart', 'rate', 'pulse'}),
  'average heart rate' => (const {}, const {'heart', 'rate', 'pulse'}),
  'heart rate variability' => (
    const {'variability', 'hrv'},
    const {'heart', 'rate'},
  ),
  'breathing rate' => (
    const {'breathing', 'breath', 'breaths', 'breathed'},
    const {'rate'},
  ),
  'steps' => (const {'step', 'steps'}, const {'walk', 'walked', 'walking'}),
  'distance' => (const {'distance', 'covered'}, const {'walked', 'walking'}),
  'exercise' => (const {'exercise', 'exercised', 'exercising'}, const {}),
  'calories' => (const {'calories', 'burned', 'energy'}, const {}),
  'floors' => (const {'floor', 'floors', 'climbed'}, const {}),
  'weight' => (const {'weight', 'weigh', 'weighed'}, const {}),
  'vo2 max' => (const {'vo2', 'max'}, const {}),
  'body fat' => (const {'fat'}, const {'body'}),
  'skin temperature change' => (const {'skin', 'temperature'}, const {}),
  final name => (
    {
      for (final w in _wordsIn(_plain(name)))
        if (!_vocabulary.contains(w) && !_loaded.hasMatch(w)) ...[w, _other(w)],
    },
    const {},
  ),
};

/// "Cups" for "cup", and the other way round.
String _other(String w) {
  if (w.endsWith('ss')) return '${w}es';
  if (w.endsWith('sses')) return w.substring(0, w.length - 2);
  return w.length > 2 && w.endsWith('s')
      ? w.substring(0, w.length - 1)
      : '${w}s';
}

Iterable<String> _wordsIn(String plain) => RegExp(
  r'(?<![\p{L}\p{N}])\p{L}[\p{L}\p{N}]*',
  unicode: true,
).allMatches(plain).map((m) => m[0]!);

// The words --------------------------------------------------------------------

/// Plain words for describing numbers. Left out on purpose: good, bad, normal,
/// too, enough, should, try, avoid, so, because, makes, keeps, most.
final _vocabulary = {
  ...'''
a an the this that these those it its they them there here you your yours
is are was were be been being has have had having do does did
may might can could seem seems seemed appear appears appeared
and or but nor yes no not none nothing neither either both
as which who when while whereas where although though however also only just
than instead rather again overall each every all any some
other others otherwise another same different differently similar alike equal
with without within between among across during before after until up down to
from of on in at by for over under about around near nearly almost roughly
approximately exactly by per past many
more less fewer higher lower longer shorter bigger smaller larger
extra additional greater upwards downwards
rose risen rising fell fallen falling dropped increased decreased decreasing
increasing grew grown climbed declined went gone going came moved shifted
changed change changes unchanged stayed stay remained steady stable differ
differed differs difference differences gap apart compared comparing
comparison compare versus vs against close
average averages averaged averaging usual usually typical typically
number numbers figure figures value values fact facts data records recorded
record log logged logging tracked measured counted count listed shown show
shows say says said tell tells
clear clearly ups downs
day days night nights week weeks month months hour hours minute minutes min
mins h m am pm late
later early earlier last latest first previous prior recent recently now
currently period start started beginning began end ended time based
intake january february
march april may june july august september october november december
bpm beats beat ms milliseconds kcal km kilometres kilometers metres meters kg
kilos kilograms ml millilitres litres liters l percent degrees rating rated
out drank drinking had ate eating got took spent reached answered marked used
'''
      .trim()
      .split(RegExp(r'\s+')),
};

/// Words that must not come in through a name, such as a tracker called
/// "Healthy lunch" or "Sleep better tea".
final _loaded = RegExp(
  r'^(health\w*|unhealthy|good|great|best|bad|worst|better|worse|normal\w*|'
  r'abnormal\w*|perfect|excellent|ideal|poor|fine|ok|okay|safe|unsafe|risk\w*|'
  r'danger\w*|serious\w*|severe\w*|problem\w*|harm\w*|toxic|fit|strong|weak|'
  r'low|high|too|enough|should|must|need\w*|try|avoid\w*|stop\w*|start|take|'
  r'cut|drink|eat|sleep|go|get|use|do|keep\w*|reduc\w*|increase|decrease|'
  r'improv\w*|boost\w*|help\w*|hurt\w*|caus\w*|make\w*|made|led|leads?|why|'
  r'because|so|cure\w*|treat\w*|heal\w*|doctor\w*|hospital|results?|behind|sure|proof|if|then)$',
);

// Reading an answer ------------------------------------------------------------

enum _Side { here, there }

/// More words for "the facts don’t say whether …".
final _doubtWords = {
  ...'whether why how what cause causes caused causing because reason reasons '
          'affect affects affected prove proves proof mean means goal answer '
          'influence influenced enough effect link linked links make makes made '
          'better worse sure be'
      .split(' '),
};

const _something =
    r'(something else|other things|other factors|other reasons|another reason|'
    r'something different)';

class _Reader {
  _Reader(this.question, this.known) {
    questionWords = _wordsIn(_plain(question)).toSet();
  }

  final String question;
  final _Known known;
  late final Set<String> questionWords;

  // Carried from one sentence to the next, for "that is 38 min less".
  List<_Compared> _about = [];
  _Side? _side;
  _Side? _lastSide;
  bool _bothSides = false;

  AnswerProblem? read(String sentence) {
    var s = _plain(sentence);
    s = _markNames(s);

    // "You did not have coffee". By itself, "have coffee" would be advice.
    s = s.replaceAllMapped(
      RegExp(r'\b(did|do|had)( not)? (eat|drink|use|log|have)\b'),
      (m) => '${m[1]}${m[2] ?? ''} had',
    );

    // "Yes" and "no" must fit what was asked.
    if (RegExp(r'^(yes|no)\s*([,.;:!-]+\s*|$)').firstMatch(s) case final m?) {
      if (_expectsYes() != (m[1] == 'yes')) return AnswerProblem.numbers;
      s = s.substring(m.end);
    }

    // "A link, not proof."
    s = s
        .replaceAll(RegExp(r'\b(not|no|without) (a )?proof\b'), ' ')
        .replaceAll(RegExp(r'\bso (?=the (facts|numbers|data)\b)'), ' ');

    // "The facts don’t say why", up to the next part of the sentence.
    var allowed = true;
    s = s.replaceAllMapped(
      RegExp(
        r'\b(facts?|numbers?|data|records?|it|this|that|these|they|there is|you) '
        r'((do|does|did|can|could|is|are) )?not '
        r'(say|show|tell|mean|prove|answer|'
        r'enough (data|days|nights|numbers|facts)|clear (if|why|whether|how)|'
        r'sure)\b[^,;:.]*?(?= but | and |[,;:.]|$)',
      ),
      (m) {
        allowed &=
            _wordsIn(m[0]!).every(
              (w) =>
                  known.words.contains(w) ||
                  _doubtWords.contains(w) ||
                  questionWords.contains(w) && !_loaded.hasMatch(w),
            ) &&
            readQuantities(m[0]!).every(known.isNeutral);
        return ' ';
      },
    );
    // "It could also be due to something else."
    s = s.replaceAllMapped(
      RegExp(
        '(\\b(because|as|though|although|but) )?'
        r'(\b(it|this|that|the (difference|gap|change)) )?'
        r'\b((may|might|could) (also |still )?(be |have )?'
        r'(due to |because of |down to |caused by |behind )?'
        '$_something|$_something [^,;:.]*?(may|might|could))[^,;:.]*',
      ),
      (m) {
        allowed &=
            _wordsIn(m[0]!).every(
              (w) =>
                  known.words.contains(w) ||
                  const {
                    'something',
                    'things',
                    'factors',
                    'reason',
                    'reasons',
                    'else', //
                    'due', 'because', 'caused', 'behind', 'explain', 'involved',
                    'still', 'role', 'play', 'played', 'influenced', 'affected',
                  }.contains(w),
            ) &&
            readQuantities(m[0]!).isEmpty;
        return ' ';
      },
    );
    if (!allowed) return AnswerProblem.claims;

    final all = known.compared;
    final states = {for (final c in all) c.clear};
    final clear = states.length == 1 ? states.single : null;

    // Ups and downs are only in the facts of links and trends.
    var fits = true;
    s = s.replaceAllMapped(
      RegExp(
        r'\b(not |no )?((clearly )?(bigger|larger|more|greater|smaller|less) '
        r'than|within|inside|beyond|outside)( the| your)?( usual| typical)? '
        r'ups and downs( from day to day)?',
      ),
      (m) {
        final beyond = RegExp('bigger|larger|more|greater|beyond|outside')
            .hasMatch(m[2]!);
        fits &= clear != null && clear == (beyond != (m[1] != null));
        return ' ';
      },
    );
    if (!fits || s.contains('ups and downs')) return AnswerProblem.numbers;

    // "May be linked".
    if (RegExp(
          r'\b(links?|linked|related|relation|connected|connection|pattern|'
          r'associated|association|tied)\b',
        ).allMatches(s).toList()
        case final links when links.isNotEmpty) {
      if (links.length > 1) return AnswerProblem.claims;
      final before = s.substring(0, links.single.start);
      final part = before.split(RegExp(r'[,;:]| but | and ')).last;
      final denied = RegExp(r'\b(no|not)\b').allMatches(part).length;
      if (denied > 1 ||
          RegExp(denied == 0 ? r'\b(clearly|only|just)\b' : r'\b(only|just)\b')
              .hasMatch(part) ||
          known.kind != _Kind.link ||
          (clear ?? false) != (denied == 0)) {
        return AnswerProblem.claims;
      }
      s = [
        before.substring(0, before.length - part.length),
        // The "not" and "clear" belong to the link.
        part.replaceAll(RegExp(r'\b(no|not|clear|clearly)\b'), ' '),
        s.substring(links.single.end),
      ].join();
    }

    if (known.fiveStars) s = s.replaceAll(RegExp(r'\b(out )?of 5\b'), ' ');

    // "Better" and "worse" only mean something for sleep.
    s = s.replaceAllMapped(
      RegExp(r'\b(sle(?:ep|pt)(?: \w+)?|a) (better|worse)\b'),
      (m) => '${m[1]} ${m[2] == 'better' ? 'longer' : 'shorter'}',
    );

    for (final w in _wordsIn(s)) {
      if (!known.words.contains(w) && w != 'namewith' && w != 'namewithout') {
        return AnswerProblem.claims;
      }
    }
    // "Coffee changed your sleep" is a cause in other words.
    if (RegExp(
      r'\b(increased|decreased|dropped|changed|moved|shifted|cost|took|raised|'
      r'lowered|gave|got|had|ended|started) (you\b|your\b|how\b|the (?!same|'
      r'coffee|other|namewith))',
    ).hasMatch(s)) {
      return AnswerProblem.claims;
    }
    // Only a comparison of days can say "after coffee" or "when you walked
    // more". A week of numbers can't.
    if (known.kind != _Kind.link &&
        RegExp(r'\b(when|after|(?<!compared )with(?! an average)|without)\b')
            .hasMatch(s)) {
      return AnswerProblem.claims;
    }
    // "Your sleep fell from eating out."
    if (known.kind == _Kind.link &&
        RegExp('\\bfrom ($_habit)\\b').hasMatch(s)) {
      return AnswerProblem.claims;
    }
    if (RegExp(r'\bsho(ws?|wn|wed) (in|on|up)\b').hasMatch(s)) {
      return AnswerProblem.claims;
    }
    // "The more you walk, the longer you sleep."
    if (RegExp(
      r'\bthe (more|less|fewer|longer|higher|lower|shorter) (you|your|the)\b',
    ).hasMatch(s)) {
      return AnswerProblem.claims;
    }
    return _parts(s);
  }

  /// Marks the names in a link, so that the words in them can't be mistaken
  /// for anything else.
  String _markNames(String s) {
    final (a, b) = (known.withName, known.withoutName);
    if (a == null || b == null) return s;
    s = s.replaceAll(b, ' namewithout ').replaceAll(a, ' namewith ');
    // "Healthy" is a verdict, except in "after a healthy lunch".
    final name = a.replaceFirst(RegExp(r': yes$'), '');
    if (name != a && name.contains(' ')) {
      s = s.replaceAll(RegExp('\\b${RegExp.escape(name)}\\b'), ' namewith ');
    }
    return s.replaceAll(RegExp(' +'), ' ');
  }

  // Yes and no

  /// What a true answer starts with, or null when that can't be said for sure.
  bool? _expectsYes() {
    final q = _plain(question);
    final wants = _claimed(
      q
          .replaceAll(RegExp(r'\bbetter\b'), 'longer')
          .replaceAll(RegExp(r'\bworse\b'), 'shorter'),
    );
    if (RegExp(r'\bnot\b').hasMatch(q) || wants == 2) return null;
    final asked = _named(q);
    final about = asked.isEmpty && known.kind != _Kind.week
        ? known.compared
        : asked;
    if (about.length != 1) return null;
    final c = about.single;
    if (RegExp(r'\b(better|worse)\b').hasMatch(q) && !c.asleep) return null;
    if (c.clear == false) return false;
    if (known.kind == _Kind.week && RegExp(r'\b(after|on)\b').hasMatch(q)) {
      return null;
    }
    if (wants != 0) return c.direction == null ? null : c.direction == wants;
    return asksForLink(question) && known.kind == _Kind.link ? c.clear : null;
  }

  // Numbers and directions

  static final _contrast = RegExp(
    r'\bthan\b|\bcompared (?:with|to)\b|\bversus\b|\bvs\b|\bagainst\b|'
    r'\binstead of\b|\brather than\b|'
    r'\bfrom (?=(?:(?:about|around|roughly|an average of|the|your) )*\d)'
    r'(?!\d+:\d)(?!\d+ ?[ap]m)',
  );
  static final _break = RegExp(
    r',(?!\d)|[;)?!]|:(?!\d)|\.(?!\d)|-(?= )|\band\b|\bbut\b|\bwhile\b|'
    r'\bwhereas\b|\bwhich\b|\bthough\b|\balthough\b|\bhowever\b',
  );

  /// "Walk more" is advice. "Walk" at the start is fine only as in "exercise
  /// rose".
  static final _order = RegExp(
    r'^\W*(then |just |instead )?(walk|sleep|exercise|start|end|log|record|'
    r'compare|change|step|weigh|have|mark|count|show|tell|say|do|breath)\b'
    r'(?! (is|are|was|were|has|had|rose|fell|went|stayed|dropped|increased|'
    r'decreased|changed|did|may|might|could|time)\b)(?= \w)',
  );

  /// Reads the parts of a sentence one by one. Each is about one side.
  AnswerProblem? _parts(String sentence) {
    // The facts are averages for one day, and "last week" could be either.
    if (RegExp(
      r'\b(a|per|each|every) (week|month|hour)\b|\b(in|a) total\b|'
      r'\btotal of\b|\blast week\b',
    ).hasMatch(sentence)) {
      return AnswerProblem.numbers;
    }
    if (known.kind == _Kind.week &&
        RegExp(r'\b(in|over) \d+ (days|weeks)\b').hasMatch(sentence)) {
      return AnswerProblem.numbers;
    }
    // "1 hour and 8 minutes" is one number.
    var s = sentence.replaceAllMapped(
      RegExp(r'\b(\d+ ?h(?:ours?)?),? and (?=\d+ ?m)'),
      (m) => '${m[1]} ',
    );
    // An average in brackets belongs to what stands before them.
    s = s.replaceAll('(', '\u0004');
    // "From 61 to 58": the first is the other side, the second is this one.
    s = s
        .replaceAllMapped(_break, (_) => '\u0001')
        .replaceAllMapped(_contrast, (_) => '\u0002')
        .replaceAllMapped(
          RegExp('(\u0002[^\u0001-\u0004]*?\\d[^\u0001-\u0004]*?) to '),
          (m) => '${m[1]}\u0003',
        );
    final follows = RegExp(
      r'^\W*(that|this|it|which|the (difference|gap|change))\b',
    ).hasMatch(s);
    // In a link, one side stays the subject until another is named.
    if (_bothSides || known.kind != _Kind.link && !follows) _side = null;
    final seen = <_Side>{};

    var kind = '\u0001';
    var at = 0;
    for (final m in [
      ...RegExp('[\u0001-\u0004]').allMatches(s).cast<Match?>(),
      null,
    ]) {
      final part = s.substring(at, m?.start ?? s.length);
      if (_part(part, kind, seen) case final problem?) return problem;
      if (m == null) break;
      kind = m[0]!;
      at = m.end;
    }
    _bothSides = seen.length == 2;
    return null;
  }

  AnswerProblem? _part(String part, String after, Set<_Side> seen) {
    if (part.trim().isEmpty) return null;
    if (_order.hasMatch(part)) return AnswerProblem.claims;
    final named = _named(part);
    if (named.isNotEmpty) _about = named;
    final contrast = after == '\u0002';

    final (:side, :unclear) = _sideOf(part);
    if (unclear) return AnswerProblem.numbers;
    final base = _side ?? _Side.here;
    final other = base == _Side.here ? _Side.there : _Side.here;
    if (contrast && side == base && _side != null) return AnswerProblem.numbers;
    final at =
        side ?? (contrast ? other : (after == '\u0004' ? _lastSide : _side));
    _lastSide = at;
    if (side != null) seen.add(side);
    if (!contrast && side != null) _side = side;

    final found = readQuantities(part);
    final direction = _claimed(part);
    final same = RegExp(
      r'\b(the same|unchanged|steady|stable|similar|alike|equal)\b|'
      r'\b(no|not|never|nothing|none)\b.{0,20}\b(change|changed|difference|'
      r'differ|different|differently|gap)\b',
    ).hasMatch(part);
    // Nothing in the facts says "you did not walk".
    final denied = RegExp(
      r'\b(not|no|nor|neither|none|nothing)\b(?! recorded\b)',
    ).hasMatch(part.replaceAll(_without, ' '));
    if (denied && !same) return AnswerProblem.numbers;
    if (direction == 2) return AnswerProblem.numbers;
    if (direction != 0 && same) return AnswerProblem.numbers;
    // "A clear difference", without a side.
    final differs =
        !same &&
        RegExp(r'\b(clear|clearly|different|differently|changed)\b')
            .hasMatch(part);
    final every = RegExp(r'\b(every|each|all)\b').hasMatch(part);
    if (found.isEmpty && direction == 0 && !same && !differs && !every) {
      return null;
    }

    // With nothing compared, only the numbers can be checked.
    if (known.compared.isEmpty) {
      return direction == 0 && !same && !differs && found.every(known.isNeutral)
          ? null
          : AnswerProblem.numbers;
    }

    final speaksOfDays = RegExp(
      r'\b(more|fewer|less|other) (often|days|nights)\b',
    ).hasMatch(part);
    var about = _about.isNotEmpty ? _about : known.compared;
    // "More coffee" is about the amount, not about how many days had any.
    // But "no change in coffee" is about both.
    final both =
        same &&
        known.kind == _Kind.trend &&
        !RegExp(r'\b(averages?|amount)\b').hasMatch(part);
    if (found.isEmpty && !every && !both) {
      final fit = about.where((c) => c.countsDays != !speaksOfDays).toList();
      if (fit.isNotEmpty) about = fit;
    }
    // In a link, an average means nothing without its side.
    final sideKnown = known.kind != _Kind.link || at != null;
    bool holds(_Compared c) {
      if (same && !c.muchTheSame) return false;
      if (differs && (c.clear == false || c.direction == 0)) return false;
      if (direction != 0) {
        if (c.direction == null || c.direction == 0) return false;
        final here = at != _Side.there;
        if ((c.direction == direction) != here) return false;
        // Within the ups and downs, neither side is "less".
        if (c.clear == false) return false;
        // "On fewer days" is not "less on an ordinary day".
        if (c.countsDays == !speaksOfDays) return false;
      }
      // "Every day" has to be 7 of 7.
      if (RegExp(
            r'\b(every|each|all)( of)?( the| your)?( \d+)? (day|night)s?\b',
          ).hasMatch(part) &&
          !(c.here.length > 1 &&
              '${c.here[0].value}' == '${c.here[1].value}')) {
        return false;
      }
      return found.every((q) {
        // 14 days with a beer are not 14 beers, and 2 beers are not 2 days.
        final counts = part.substring(q.end).trimLeft();
        bool fits(Quantity fact) {
          final isDays = fact.unit == 'days' || c.countsDays == true;
          if (!isDays && q.unit == 'days') return false;
          if (isDays && q.unit == null && _countedThing.hasMatch(counts)) {
            return false;
          }
          return q.matches(fact);
        }

        if (RegExp(r'\d( \w+)? of (the |your )?$')
            .hasMatch(part.substring(0, q.start))) {
          return (at == _Side.there ? c.thereOf : c.hereOf).any(fits);
        }
        if (known.isNeutral(q)) {
          // "The last 7 days", but not "you ate out on 7 days".
          return q.unit == null ||
              RegExp(
                r'\b(the|these|those|last|past|previous|prior|earlier|first|all|'
                r'of|your|full) $',
              ).hasMatch(part.substring(0, q.start)) ||
              (at == _Side.there ? c.there : c.here).any(fits);
        }
        // "The last 9" of "the last 9 days".
        if (known.part != null &&
            q.raw == known.part &&
            RegExp(r'\b(first|last) $').hasMatch(part.substring(0, q.start))) {
          return true;
        }
        if (_isGap(part, q, direction)) {
          // From 40% to 60% is 20 points more, and not 20% more.
          final points =
              q.kind != QuantityKind.percent ||
              part.substring(q.end).trimLeft().startsWith('points');
          return points && c.gap.any(fits);
        }
        // "Your average was 64 bpm" is about all of the days.
        if (c.whole.isNotEmpty &&
            at == null &&
            RegExp(r'\b(averaged?|overall|usual|last \d+ (days|weeks))\b')
                .hasMatch(part)) {
          return c.whole.any(fits);
        }
        return sideKnown && (at == _Side.there ? c.there : c.here).any(fits);
      });
    }

    final fitting = about.where(holds).toList();
    if (fitting.isEmpty) return AnswerProblem.numbers;
    // Without a number to tell them apart, all must agree.
    if (found.isEmpty && !every && fitting.length < about.length) {
      return AnswerProblem.numbers;
    }
    _about = fitting;
    return null;
  }

  /// The words for the habit in a link, as a pattern. Those that could mean
  /// something else are left out, unless the name has no others.
  late final String _habit = () {
    if (known.kind != _Kind.link) return 'namewith';
    final c = known.compared.first;
    final base = known.withName!.replaceAll(
      RegExp(r'^tagged |: yes$|, .* or more$'),
      '',
    );
    final own = {
      for (final w in _wordsIn(base))
        if (!_vocabulary.contains(w) &&
            !c.weak.contains(w) &&
            !c.strong.contains(w)) ...[
          w,
          _other(w),
        ],
    };
    final words = own.isEmpty ? {base} : own;
    return ['namewith', ...words.map(RegExp.escape)].join('|');
  }();
  late final _with = RegExp(
    '\\b($_habit|with it|after it|those (days|nights))\\b',
  );
  late final _without = RegExp(
    r'\bdid not(?= *$)|\b(namewithout|otherwise|others|(other|remaining) '
    r'(days|nights|times)|(without|no|not|had not)( (?!after|slept|sleep)\w+){0,3} '
    '(it|1|any|$_habit)|without)\\b',
  );

  /// Which side [part] speaks of, if it says so.
  ({_Side? side, bool unclear}) _sideOf(String part) {
    final RegExp here, there;
    switch (known.kind) {
      case _Kind.week:
        here = RegExp(
          r'\b(this week|these (last )?7 days|(last|past|latest|recent) 7 days|'
          r'now|recently|currently)\b',
        );
        there = RegExp(
          r'\b(before|earlier|previous|previously|prior|the (3 weeks|21 days))\b',
        );
      case _Kind.trend:
        final n = switch (known.part) {
          null => '-',
          final days => '($days|${days ~/ 7} weeks)',
        };
        here = RegExp(
          '\\b(now|at the end|(last|latest|final|recent) $n|recently|latest|'
          'currently|ended)\\b',
        );
        there = RegExp(
          '\\b(before|earlier|beginning|(at )?the start|started|began|'
          'first|previously)\\b',
        );
      case _Kind.link:
        // Whatever names the habit after taking out "without coffee".
        final rest = part.replaceAll(_without, ' ');
        final (a, b) = (_with.hasMatch(rest), _without.hasMatch(part));
        return (
          side: a == b ? null : (a ? _Side.here : _Side.there),
          unclear: a && b,
        );
    }
    final (a, b) = (here.hasMatch(part), there.hasMatch(part));
    return (
      side: a == b ? null : (a ? _Side.here : _Side.there),
      unclear: a && b,
    );
  }

  /// What [part] names, by the words that fit best.
  List<_Compared> _named(String part) {
    final words = _wordsIn(part).toSet();
    final strong = [
      for (final c in known.compared)
        if (c.strong.any(words.contains)) c,
    ];
    return strong.isNotEmpty
        ? strong
        : [
            for (final c in known.compared)
              if (c.weak.any(words.contains) &&
                  // "Sleep" alone is all of it, not just the deep part.
                  (c.strong.isEmpty ||
                      !known.compared.any(
                        (o) => o.strong.isEmpty && o.weak.any(words.contains),
                      )))
                c,
          ];
  }

  /// The start of what follows a number, if that is a thing and not days.
  static final _countedThing = RegExp(
    r'^(?!(days?|nights?|of|at|to|and|or|in|on|this|before|after|when|with|'
    r'without|out|compared|then|now|from|down|up)\b)\p{L}',
    unicode: true,
  );

  static final _up = RegExp(
    r'\b(more|higher|longer|bigger|larger|greater|extra|additional|up|upwards|'
    r'rose|risen|rising|increased|increasing|grew|grown|climbed)\b',
  );
  static final _down = RegExp(
    r'\b(less|fewer|lower|shorter|smaller|down|downwards|fell|fallen|falling|'
    r'dropped|decreased|decreasing|declined)\b',
  );

  /// 1 for more, -1 for less, 0 for neither, 2 for both at once.
  static int _claimed(String part) =>
      switch ((_up.hasMatch(part), _down.hasMatch(part))) {
        (true, true) => 2,
        (true, false) => 1,
        (false, true) => -1,
        _ => 0,
      };

  /// Whether a number says how far apart the sides are, as in "38 min less"
  /// or "fell by 3".
  static bool _isGap(String part, Quantity q, int direction) {
    final (before, after) = (part.substring(0, q.start), part.substring(q.end));
    if (RegExp(r'\b(difference|gap|change|apart)\b').hasMatch(part)) {
      return true;
    }
    return direction != 0 &&
        (RegExp(
              r'^( ?[^\s\d]+){0,2} (more|less|fewer|higher|lower|longer|'
              r'shorter|extra|additional|bigger|smaller|up|down)\b',
            ).hasMatch(after) ||
            RegExp(
              r'\b(by|up|down|rose|risen|fell|fallen|dropped|increased|'
              r'decreased|declined|grew|climbed|extra|additional)'
              r'( by)?( about| around| roughly| almost| nearly| an average of)? '
              r'[-+]?$',
            ).hasMatch(before));
  }
}
