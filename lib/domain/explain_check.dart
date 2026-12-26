import 'dart:math';

import 'explain.dart';

/// Removes the decoration a model may add around plain sentences.
String tidyAnswer(String raw) => raw
    .replaceAll(RegExp(r'```\w*|\*+|^#+ *|^[-•] +', multiLine: true), '')
    .replaceFirst(RegExp(r'^\s*answer:\s*', caseSensitive: false), '')
    .replaceAll("'", '’')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Says what is wrong with [answer], or null if it may be shown.
///
/// Every number in it must be in [facts] or in [question], give or take
/// sensible rounding: "7 h 20 min" may become "7.3 hours", but not "8 hours".
/// This can't tell whether a right number is used for the right thing, except
/// for "rose from 61 to 58".
///
/// With no facts, for a question such as "What does heart rate variability
/// mean?", there is nothing to check a figure against. So only figures from
/// the question itself may appear.
AnswerProblem? checkAnswer(
  String answer, {
  required String question,
  required List<ExplainFact> facts,
}) {
  final sentences = answer
      .split(RegExp(r'(?<=[.!?])\s+'))
      .where((s) => s.trim().isNotEmpty)
      .toList();
  if (sentences.isEmpty || sentences.length > 7 || answer.length > 900) {
    return AnswerProblem.shape;
  }
  final given = [
    question,
    for (final f in facts) ...[f.label, f.value],
  ].join(' ; ');
  final general = facts.isEmpty;
  if (_medicalClaim(sentences, given.toLowerCase()) ||
      (!general && sentences.any(_claimsCause))) {
    return AnswerProblem.claims;
  }
  final known = findQuantities(given);
  if (!findQuantities(
    answer,
    words: !general,
  ).every((q) => known.any(q.matches))) {
    return AnswerProblem.numbers;
  }
  if (!general && !_vagueAmounts(answer).every(_vagueAmounts(given).contains)) {
    return AnswerProblem.numbers;
  }
  if (sentences.any(_wrongDirection)) return AnswerProblem.numbers;
  return null;
}

final _not = RegExp(
  r'\b(not|never|no|cannot|without|nor)\b|n’t\b',
  caseSensitive: false,
);

/// "Coffee caused it" is turned down. "This doesn’t prove that coffee caused
/// it" is fine.
bool _claimsCause(String sentence) =>
    RegExp(
      r'\b(caus(e|es|ed|ing)|because of|proves?|proven|proof|due to|'
      r'thanks to|made you|makes you)\b',
      caseSensitive: false,
    ).hasMatch(sentence) &&
    !_not.hasMatch(sentence);

bool _medicalClaim(List<String> sentences, String given) {
  final advice = RegExp(
    r'\b(you (should|could|must|can|may want to|need to|might)|try|consider|'
    r'recommend|suggest|start|stop|increase|reduce)\b.{0,40}\b(medicines?|'
    r'medications?|tablets?|pills?|doses?|supplements?|vitamins?|drugs?|'
    r'treatment|melatonin|magnesium)\b',
    caseSensitive: false,
  );
  final illness = RegExp(
    r'\b(sign|signs|symptoms?|you (may |might |could |probably |likely )?'
    r'(have|are suffering from|suffer from))\b.{0,30}\b(condition|disease|'
    r'disorder|illness|infection|apn(o)?ea|insomnia|depression|anxiety|'
    r'diabetes|fever|flu|covid|arrhythmia|sick|ill)\b',
    caseSensitive: false,
  );
  return sentences.any((s) {
    if (advice.hasMatch(s)) return true;
    final m = illness.firstMatch(s);
    return m != null && !given.contains(m[0]!.split(' ').last.toLowerCase());
  });
}

/// Amounts the AI worked out itself, such as "half" or "twice as much". These
/// must be in the facts as the same word.
Set<String> _vagueAmounts(String text) => {
  for (final m in RegExp(
    r'\b(half|halved|twice|thrice|doubled?|tripled?|quarter|thirds?|'
    r'dozens?|hundreds?|thousands?|millions?)\b',
    caseSensitive: false,
  ).allMatches(text))
    m[0]!.toLowerCase(),
};

final _up = RegExp(
  r'\b(rose|risen|rising|increased?|gone up|climbed|grew|up|higher)\b',
);
final _down = RegExp(
  r'\b(fell|fallen|falling|decreased?|dropped|declined|down|lower)\b',
);

/// "Rose from 61 to 58" has the right numbers and the wrong meaning.
bool _wrongDirection(String sentence) {
  final text = _simplify(sentence, words: true);
  final all = _read(text);
  for (var i = 0; i + 1 < all.length; i++) {
    final (a, b) = (all[i], all[i + 1]);
    final before = text.substring(0, a.start).trimRight();
    if (!before.endsWith('from') ||
        !RegExp(r'^( [a-z]+){0,3} to( about| around| roughly)? $')
            .hasMatch(text.substring(a.end, max(a.end, b.start)))) {
      continue;
    }
    if (a.kind != b.kind && a.raw != b.raw) continue;
    final up = before.lastIndexOf(_up), down = before.lastIndexOf(_down);
    if (up == down) continue; // Neither.
    if (up > down ? b.value <= a.value : b.value >= a.value) return true;
  }
  return false;
}

enum QuantityKind { plain, duration, clock, date, percent, volume, distance }

/// A number in a sentence, with what it measures.
class Quantity {
  const Quantity(
    this.kind,
    this.value, {
    required this.start,
    required this.end,
    this.step = 1,
    this.raw,
    this.sign = 0,
    this.ordinal = false,
  });

  final QuantityKind kind;

  /// In minutes, millilitres or metres. Dates count as 100 × month + day.
  final double value;

  /// The size of the last digit: 6 minutes for "7.3 hours".
  final double step;

  /// The number as written, when there is just one.
  final double? raw;

  /// -1 or 1 when a sign is written.
  final int sign;

  /// "25th", which may be a date.
  final bool ordinal;
  final int start, end;

  /// Whether this number in an answer stands for [fact].
  bool matches(Quantity fact) {
    if (sign != 0 && (fact.sign < 0) != (sign < 0)) return false;
    if (kind == fact.kind) {
      return switch (kind) {
        QuantityKind.clock || QuantityKind.date => value == fact.value,
        _ => _rounds(value, step, fact.value),
      };
    }
    if (kind != QuantityKind.plain) return false;
    // "38 fewer minutes" for "38 min", and "the 25th" for "25 December".
    return switch (fact.kind) {
      QuantityKind.date => ordinal && value == fact.value % 100,
      QuantityKind.percent || QuantityKind.clock => false,
      _ => fact.raw != null && _rounds(value, step, fact.raw!),
    };
  }

  /// True if [exact], written with less detail, gives [shown]. A change of
  /// more than 5% is no longer rounding: 1.4 cups is not "1 cup".
  static bool _rounds(double shown, double step, double exact) {
    final off = (shown - exact).abs();
    return off < 1e-6 || off <= step / 2 + 1e-6 && off <= exact.abs() * .05;
  }

  @override
  String toString() => '${kind.name} $value';
}

const _number = r'(\d{1,3}(?:,\d{2,3})+(?:\.\d+)?|\d+(?:\.\d+)?)';
const _months =
    r'\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|'
    r'aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b';

final _hoursAndMinutes = RegExp(
  r'(\d+) ?(?:h|hrs?|hours?)(?:(?: |, ?| and |, and )(\d+) ?(?:m|mins?|'
  r'minutes?)\b|(\d+)m?\b)',
);
final _clockHours = RegExp(r'(\d{1,2}):(\d{2}) ?(?:h|hrs?|hours?)\b');
final _hours = RegExp(_number + r'[ -]?(?:h|hrs?|hours?)\b');
final _minutes = RegExp(_number + r'[ -]?(?:mins?|minutes?)\b');
final _clock = RegExp(r'(\d{1,2}):(\d{2})(?: ?([ap])\.?m\b)?');
final _clockShort = RegExp(r'(\d{1,2}) ?([ap])\.?m\b');
final _twoDates = RegExp(
  r'(\d{1,2})(?:st|nd|rd|th)?( ?(?:-|to|and) ?)(\d{1,2})(?:st|nd|rd|th)? ' +
      _months,
);
final _dayMonth = RegExp(r'(\d{1,2})(?:st|nd|rd|th)?(?: of)? ' + _months);
final _monthDay = RegExp(_months + r' (\d{1,2})(?:st|nd|rd|th)?\b');
final _percent = RegExp(_number + r' ?(?:%|percent\b|per cent\b|percentage\b)');
final _volume = RegExp(
  _number + r' ?(ml|millilit(?:er|re)s?|l|lit(?:er|re)s?)\b',
);
final _distance = RegExp(
  _number + r' ?(km|kilomet(?:er|re)s?|m|met(?:er|re)s?)\b',
);
final _plainNumber = RegExp(_number + r'(k\b|st\b|nd\b|rd\b|th\b)?');

/// Every number in [text], in order. Numbers inside a name, such as the 2 in
/// "VO2 max", don't count. With [words], "eleven" counts too.
List<Quantity> findQuantities(String text, {bool words = true}) =>
    _read(_simplify(text, words: words));

/// Lower case, with plain spaces and hyphens, and digits for number words.
String _simplify(String text, {required bool words}) {
  final t = text
      .toLowerCase()
      .replaceAll(RegExp('[\u00a0\u202f\u2009\\t\\n]'), ' ')
      .replaceAll(RegExp('[−–—]'), '-');
  if (!words) return t;
  int unit(String? w) => w == null ? 0 : _units.indexOf(w);
  return t
      .replaceAllMapped(
        RegExp(
          '\\b(${_tens.join('|')})(?:[- ](${_units.skip(1).take(9).join('|')}))?\\b',
        ),
        (m) => '${(_tens.indexOf(m[1]!) + 2) * 10 + unit(m[2])}',
      )
      // "These two may be linked" and "one of them" count nothing.
      .replaceAllMapped(
        RegExp(
          r'\b(?:the|these|those) two\b(?= (?:may|might|could|are|were|seem)\b|'
          r'[.,;]|$)|\bone\b(?! (?:cup|hour|minute|day|night|week|month|step|'
          r'glass|litre|liter|time|percent|dose|tablet))',
        ),
        (m) => '-' * m[0]!.length,
      )
      .replaceAllMapped(
        RegExp('\\b(${_units.join('|')})\\b'),
        (m) => '${unit(m[1])}',
      );
}

const _units = [
  'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', //
  'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen',
  'sixteen', 'seventeen', 'eighteen', 'nineteen',
];
const _tens = [
  'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', //
  'ninety',
];

final _nextNumber = RegExp('\\d|$_months(?= \\d)');

List<Quantity> _read(String t) {
  final found = <Quantity>[];
  var at = 0;
  while ((at = t.indexOf(_nextNumber, at)) >= 0) {
    if (!RegExp(r'\d').hasMatch(t[at])) {
      final m = _monthDay.matchAsPrefix(t, at);
      if (m == null) {
        at = t.indexOf(RegExp(r'\d'), at); // "December 2026".
      } else {
        found.add(
          Quantity(
            QuantityKind.date,
            _date(m[2]!, m[1]!),
            start: m.start,
            end: m.end,
          ),
        );
        at = m.end;
        continue;
      }
    }
    if (at > 0 && RegExp('[a-z]').hasMatch(t[at - 1])) {
      at = RegExp(r'\d+').matchAsPrefix(t, at)!.end; // VO2, B12.
      continue;
    }
    final here = _readAt(t, at);
    found.addAll(here);
    at = here.last.end;
  }
  return found;
}

double _date(String day, String month) =>
    100.0 * (_monthNames.indexOf(month.substring(0, 3)) + 1) + int.parse(day);

List<Quantity> _readAt(String t, int at) {
  double n(String s) => double.parse(s.replaceAll(',', ''));
  double digit(String s) {
    final dot = s.indexOf('.');
    return dot < 0 ? 1 : pow(10, dot + 1 - s.length).toDouble();
  }

  // From a thousand up, "9,500" may stand for 9,480.
  double roundStep(String s) =>
      !s.contains('.') && n(s) >= 1000 && n(s) % 100 == 0 ? 100 : digit(s);

  Quantity one(
    QuantityKind kind,
    double value,
    Match m, {
    double step = 1,
    double? raw,
    bool ordinal = false,
  }) {
    var sign = 0;
    // "-0.2" has a sign. "7-8" is a range.
    if (at > 0 && (t[at - 1] == '-' || t[at - 1] == '+')) {
      if (at == 1 || RegExp(r'[\s(]').hasMatch(t[at - 2])) {
        sign = t[at - 1] == '-' ? -1 : 1;
      }
    }
    return Quantity(
      kind,
      value,
      start: m.start,
      end: m.end,
      step: step,
      raw: raw,
      sign: sign,
      ordinal: ordinal,
    );
  }

  Quantity measured(QuantityKind kind, Match m, double size) => one(
    kind,
    n(m[1]!) * size,
    m,
    step: (size == 1 ? roundStep(m[1]!) : digit(m[1]!)) * size,
    raw: n(m[1]!),
  );

  Match? m;
  if ((m = _hoursAndMinutes.matchAsPrefix(t, at)) != null) {
    final minutes = int.parse(m![1]!) * 60 + int.parse(m[2] ?? m[3]!);
    return [one(QuantityKind.duration, minutes.toDouble(), m)];
  }
  if ((m = _clockHours.matchAsPrefix(t, at)) != null) {
    final minutes = int.parse(m![1]!) * 60 + int.parse(m[2]!);
    return [one(QuantityKind.duration, minutes.toDouble(), m)];
  }
  if ((m = _hours.matchAsPrefix(t, at)) != null) {
    return [measured(QuantityKind.duration, m!, 60)];
  }
  if ((m = _minutes.matchAsPrefix(t, at)) != null) {
    return [measured(QuantityKind.duration, m!, 1)];
  }
  if ((m = _clock.matchAsPrefix(t, at)) != null) {
    final hour = _hour24(int.parse(m![1]!), m[3]);
    return [one(QuantityKind.clock, hour * 60.0 + int.parse(m[2]!), m)];
  }
  if ((m = _clockShort.matchAsPrefix(t, at)) != null) {
    return [
      one(QuantityKind.clock, _hour24(int.parse(m![1]!), m[2]) * 60.0, m),
    ];
  }
  if ((m = _twoDates.matchAsPrefix(t, at)) != null) {
    return [
      one(QuantityKind.date, _date(m![1]!, m[4]!), m),
      one(QuantityKind.date, _date(m[3]!, m[4]!), m),
    ];
  }
  if ((m = _dayMonth.matchAsPrefix(t, at)) != null) {
    return [one(QuantityKind.date, _date(m![1]!, m[2]!), m)];
  }
  if ((m = _percent.matchAsPrefix(t, at)) != null) {
    return [measured(QuantityKind.percent, m!, 1)];
  }
  if ((m = _volume.matchAsPrefix(t, at)) != null) {
    return [
      measured(QuantityKind.volume, m!, m[2]!.startsWith('m') ? 1 : 1000),
    ];
  }
  if ((m = _distance.matchAsPrefix(t, at)) != null) {
    return [
      measured(QuantityKind.distance, m!, m[2]!.startsWith('k') ? 1000 : 1),
    ];
  }
  m = _plainNumber.matchAsPrefix(t, at)!;
  final size = m[2] == 'k' ? 1000.0 : 1.0;
  return [
    one(
      QuantityKind.plain,
      n(m[1]!) * size,
      m,
      step: size == 1 ? roundStep(m[1]!) : digit(m[1]!) * size,
      raw: n(m[1]!) * size,
      ordinal: m[2] != null && m[2] != 'k',
    ),
  ];
}

const _monthNames = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
  'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

int _hour24(int hour, String? half) => switch (half) {
  'p' => hour % 12 + 12,
  'a' => hour % 12,
  _ => hour,
};
