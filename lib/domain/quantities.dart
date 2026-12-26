import 'dart:math';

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
    this.unit,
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

  /// What a plain number counts, such as "days" or "bpm", if it says so. 9 days
  /// are not 9 bpm.
  final String? unit;

  /// -1 or 1 when a sign is written.
  final int sign;

  /// "25th", which may be a date.
  final bool ordinal;
  final int start, end;

  /// Whether this number in an answer stands for [fact].
  bool matches(Quantity fact) {
    if (sign != 0 && (fact.sign < 0) != (sign < 0)) return false;
    if (unit != null && fact.unit != null && unit != fact.unit) return false;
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

// How numbers are written.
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
/// "VO2 max", don't count. "Eleven" does.
List<Quantity> findQuantities(String text) => readQuantities(simplify(text));

/// Lower case, with plain spaces and hyphens, and digits for number words.
String simplify(String text) {
  final t = text
      .toLowerCase()
      .replaceAll(RegExp('[\u00a0\u202f\u2009\\t\\n]'), ' ')
      .replaceAll(RegExp('[−–—]'), '-');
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

/// Every number in text that went through [simplify].
List<Quantity> readQuantities(String t) {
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
    String? unit,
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
      unit: unit,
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
      unit: _unitAfter(t.substring(m.end)),
      ordinal: m[2] != null && m[2] != 'k',
    ),
  ];
}

String? _unitAfter(String rest) {
  // "11 other nights", "3 of 7 days".
  final m = RegExp(
    r'^[ -]?(?:of \d+ |other |more |fewer |full )?(days?|nights?|weeks?|months?|bpm|beats|'
    r'ms|milliseconds?|kcal|calories|kg|kilos?|steps?|floors?|°c|degrees)\b',
  ).firstMatch(rest);
  return switch (m?[1]) {
    null => null,
    'day' || 'days' || 'night' || 'nights' => 'days',
    'week' || 'weeks' => 'weeks',
    'month' || 'months' => 'months',
    'bpm' || 'beats' => 'bpm',
    'ms' || 'millisecond' || 'milliseconds' => 'ms',
    'kcal' || 'calories' => 'kcal',
    'kg' || 'kilo' || 'kilos' => 'kg',
    'step' || 'steps' => 'steps',
    'floor' || 'floors' => 'floors',
    _ => '°c',
  };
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
