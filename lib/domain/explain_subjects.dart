import '../data/database.dart';
import 'day.dart';
import 'explain_words.dart';
import 'health.dart';
import 'statements.dart';

// What a question names ------------------------------------------------------

/// The daily numbers that [question] names, in the order of this list. The
/// longer names come first, so that "deep sleep" isn't taken for "sleep".
Set<DayMetric> metricsNamed(String question) {
  var q = plainWords(question);
  final found = <DayMetric>{};
  for (final (words, metrics) in _metrics) {
    final r = RegExp('\\b($words)\\b');
    if (!r.hasMatch(q)) continue;
    found.addAll(metrics);
    q = q.replaceAll(r, ' ');
  }
  return found;
}

const _metrics = [
  (r'heart ?rate variability|hrv|variability', [DayMetric.variability]),
  (
    r'resting (heart ?(rate|beat)|pulse)|resting|rhr',
    [DayMetric.restingHeartRate],
  ),
  (r'average heart ?rate', [DayMetric.averageHeartRate]),
  (
    r'(heart|hart)( ?(rate|beat)s?)?|pulse|bpm',
    [DayMetric.restingHeartRate, DayMetric.averageHeartRate],
  ),
  (r'deep( sleep)?', [DayMetric.deepMinutes]),
  (r'rem( sleep)?', [DayMetric.remMinutes]),
  (r'light sleep', [DayMetric.lightMinutes]),
  (
    r'(time )?in bed|bedtimes?|(go|going|went|get|got) to bed',
    [DayMetric.inBedMinutes],
  ),
  (r'awake|w[oa]ke( up)?|waking( up)?', [DayMetric.awakeMinutes]),
  (r'sleep|sleeps|sleeping|slept|slep|asleep', [DayMetric.asleepMinutes]),
  (r'active|activity', [DayMetric.steps, DayMetric.exerciseMinutes]),
  (r'steps?|walk(s|ed|ing)?', [DayMetric.steps]),
  (r'distance|kilomet(er|re)s|km|how far', [DayMetric.distance]),
  (r'floors?|stairs|climb(ed)?', [DayMetric.floors]),
  (
    r'exercis(e|es|ed|ing)|workouts?|work(ed)? out|runs?|ran|running|'
        r'jog(ged|ging)?',
    [DayMetric.exerciseMinutes],
  ),
  (r'calories|kcal', [DayMetric.calories]),
  (r'breath(ing|s)?( rate)?|breathe', [DayMetric.breathing]),
  (r'weigh(t|ed)?', [DayMetric.weight]),
  (r'(skin|body|my) temperature', [DayMetric.skinTemperature]),
  (r'vo2( ?max)?|vo2max|cardio fitness|fitness|fitter', [DayMetric.vo2max]),
  (r'body ?fat', [DayMetric.bodyFat]),
];

/// The trackers and tags that [question] names. Those named in full win from
/// those that only share a word.
List<Subject> ownSubjects(
  String question,
  List<Tracker> trackers,
  Iterable<String> tags,
) {
  final names = {for (final t in trackers) t.name.toLowerCase()};
  final found = [
    for (final s in [
      for (final t in trackers) TrackerSubject(t),
      for (final t in tags)
        if (!names.contains(t.toLowerCase())) TagSubject(t),
    ])
      if (howMuchNamed(question, s.name) case final much when much > 0)
        (subject: s, much: much),
  ];
  final whole = found.where((f) => f.much == 1);
  return [for (final f in whole.isEmpty ? found : whole) f.subject];
}

// When -------------------------------------------------------------------------

/// The time that a question asks about.
class AskedTime {
  const AskedTime._(
    this.days,
    this.lengths,
    this.rest, {
    this.isUnknown = false,
    this.isPart = false,
    this.isWeekByWeek = false,
  });

  /// One day or night.
  AskedTime.on(({LocalDay day, bool isNight}) day)
    : this._([day], const {}, '');

  /// A night begins on its [day], and you wake up on the next.
  final List<({LocalDay day, bool isNight})> days;

  /// 7, 14, 28 or 90 days.
  final Set<int> lengths;

  /// The question without the words about time.
  final String rest;

  /// Explain has no sentences for it, such as "in October".
  final bool isUnknown;

  /// About a part of a day, such as "yesterday morning".
  final bool isPart;

  bool get isNone => !isUnknown && days.isEmpty && lengths.isEmpty;

  /// This week next to last week, and not the two of them together.
  final bool isWeekByWeek;

  /// How far back a single day may be.
  static const _farthest = 90;

  /// [question] as it was typed, or in [plainWords]. A word about time that
  /// isn't understood makes the time unknown, so that a question about October
  /// never gets an answer about this week.
  factory AskedTime.of(String question, LocalDay today) {
    final days = <({LocalDay day, bool isNight})>[], lengths = <int>{};
    var isPart = false, isWeekByWeek = false, isUnknown = false;
    // "24/12" is a date, but "1/2 cup" is not.
    var q = plainWords(
      question.replaceAllMapped(
        RegExp(r'\b(\d{1,2})/(\d{1,2})\b(?:/((?:20)?\d\d)\b)?(?! ?(cup|tab))'),
        (m) {
          final month = int.parse(m[2]!), year = m[3];
          return month < 1 || month > 12
              ? 'unknown date'
              : '${m[1]} ${_months[month - 1]} '
                    '${year?.length == 2 ? '20$year' : year ?? ''}';
        },
      ),
    );
    q = q
        .split(' ')
        .map(
          (w) =>
              _short[w] ??
              _long.firstWhere((l) => sameWord(w, l), orElse: () => w),
        )
        .join(' ');
    bool take(String words, void Function(RegExpMatch) use) {
      final all = RegExp('\\b($words)\\b').allMatches(q).toList();
      all.forEach(use);
      for (final m in all) {
        q = q.replaceFirst(m[0]!, ' ');
      }
      return all.isNotEmpty;
    }

    void on(LocalDay day, [String? part]) {
      final ago = today.daysSince(day);
      if (ago < 0 || ago > _farthest) isUnknown = true;
      if (part != null && part != 'night') isPart = true;
      days.add((day: day, isNight: part == 'night' || part == 'evening'));
    }

    void ago(int n, [String? part]) => on(today.addDays(-n), part);

    // Stretches that no sentence is about, before their words are taken apart.
    if (_ranges.hasMatch(q)) {
      return AskedTime._(const [], const {}, q, isUnknown: true);
    }

    take(r'(this|my) week (and|to|with|vs|versus|than|or|against|from) (the )?'
        r'(last|previous|past)( week)?|(last|previous) week (and|to|with|vs|'
        r'versus|than|or|against) this( week)?|this week .{1,30}(than|to|with|'
        r'vs|versus|as|against) (the )?(last|previous) week|(than|to|with|vs|'
        r'versus|against|since) (the )?(last week|(the )?week before)', (_) {
      lengths.add(14);
      isWeekByWeek = true;
    });
    take(r'(the )?night before (last|yesterday)', (_) => ago(2, 'night'));
    take(
      r'(the )?day before (yesterday|last)( (morning|afternoon|evening|night))?',
      (m) => ago(2, m[5]),
    );
    take(
      r'yesterday( (morning|afternoon|evening|night))?',
      (m) => ago(1, m[3]),
    );
    take(r'last (night|evening)|overnight', (_) => ago(1, 'night'));
    take(r'(this|earlier|so far)? ?today( (morning|afternoon|evening))?|'
        r'this (morning|afternoon|evening)|(my|the) day(?= ?$)|'
        r'(?<=about )my day', (m) {
      final part = m[4] ?? m[5] ?? (m[2] == 'earlier' ? m[2] : null);
      ago(0, part == null ? null : 'morning');
    });
    take('(\\d{1,2}|${_numbers.skip(1).join('|')}|a) (days?|nights?) ago', (m) {
      final n = int.tryParse(m[2]!) ?? _numbers.indexOf(m[2]!);
      ago(n < 1 ? 1 : n, m[3]!.startsWith('night') ? 'night' : null);
    });

    // Dates. Without a year, the last time it was that day.
    void date(int d, int month, int? year) {
      var day = LocalDay(year ?? today.date.year, month, d);
      if (year == null && day.compareTo(today) > 0) {
        day = LocalDay(today.date.year - 1, month, d);
      }
      day.date.day == d ? on(day) : isUnknown = true; // 31 November.
    }

    const month =
        '(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)(?:uary|ruary|ch|il|e|'
        'y|ust|t|tember|ober|ember)?';
    take(
      '(on )?(the )?(\\d{1,2})(st|nd|rd|th)? (of )?$month( (20\\d\\d))?',
      (m) => date(
        int.parse(m[4]!),
        _months.indexOf(m[7]!) + 1,
        int.tryParse(m[9] ?? ''),
      ),
    );
    take(
      '(on )?$month (the )?(\\d{1,2})(st|nd|rd|th)?( (20\\d\\d))?',
      (m) => date(
        int.parse(m[5]!),
        _months.indexOf(m[3]!) + 1,
        int.tryParse(m[8] ?? ''),
      ),
    );
    take(r'(on )?the (\d{1,2})(st|nd|rd|th)(?! \w)', (m) {
      final d = int.parse(m[3]!), now = today.date;
      date(d, d > now.day ? (now.month + 10) % 12 + 1 : now.month, null);
    });

    // Before the single weekdays, as "Monday last week" is one day.
    const week = '(mon|tues?|wed|wednes|thu|thurs?|fri|sat|satur|sun)(day)?';
    const part = '( (morning|afternoon|evening|night))?';
    int number(String name) => _weekdays.indexWhere(name.startsWith) + 1;
    void lastWeek(String name) => ago(today.date.weekday + 7 - number(name));
    take('(on )?$week (of )?last week', (m) => lastWeek(m[3]!));
    take('last week( on)? $week', (m) => lastWeek(m[3]!));
    take(
      // Not "I sat down", "the sun" or "I wed".
      '((?:last|this|on) )?(?<!\\b(?:i|we|he|she|the|in|and i|much) )$week$part',
      (m) {
        final since = (today.date.weekday - number(m[3]!)) % 7;
        if (m[2] == 'this ' && number(m[3]!) > today.date.weekday) {
          isUnknown = true; // Still to come.
        }
        ago(since == 0 && m[2] != 'this ' ? 7 : since, m[6]);
      },
    );

    take(r'((in |over |for )?(the )?(last|past|previous) |in )?(7|seven|14|'
        r'fourteen|28|twenty eight|90|ninety) (days|nights)|(last|past|previous) '
        r'(1|one|2|two|4|four) weeks?|(last|past|this|previous) fortnight|'
        r'(last|past|previous) (3|three) months', (m) {
      bool has(String words) => RegExp('\\b($words)\\b').hasMatch(m[0]!);
      lengths.add(
        has('7|seven|1|one')
            ? 7
            : has('14|fourteen|2|two|fortnight')
            ? 14
            : has('28|eight|4|four')
            ? 28
            : 90,
      );
    });
    take(
      r'(so far )?(this|last|past|the|my|a|per|each|every|a normal|a usual)'
      r'( past)? week(?! (before|after|ago))|(?<=^\w+ )(?<!next )week$|lately|recently|'
      r'nowadays|these days|(last|past) (few|couple of|couple) (days|nights)',
      (_) => lengths.add(7),
    );
    // "Did I sleep less than usual last night?" needs the usual as well.
    if (days.isNotEmpty && _usual.hasMatch(q)) lengths.add(7);
    // The night after a habit is what a link is about.
    take('the (next|following) (day|night|morning)', (_) {});
    q = q.replaceAll(RegExp(' +'), ' ').trim();
    return AskedTime._(
      days,
      lengths,
      q,
      isPart: isPart,
      isWeekByWeek: isWeekByWeek,
      isUnknown: isUnknown || _unknown.any((r) => r.hasMatch(q)),
    );
  }

  static const _numbers = [
    '', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', //
    'nine', 'ten',
  ];
  static const _weekdays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
  static const _months = [
    'jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', //
    'nov', 'dec',
  ];

  /// Ways to write a word in a hurry.
  static const _short = {
    'nite': 'night', 'nyt': 'night', 'tonite': 'tonight', //
    'yday': 'yesterday', 'yest': 'yesterday', 'ystrday': 'yesterday',
    "yesterday's": 'yesterday', '2day': 'today', "today's": 'today',
    'wk': 'week', 'weds': 'wed', 'thur': 'thurs',
  };

  /// Words to recognise with a typing mistake in them.
  static const _long = [
    'yesterday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', //
    'saturday', 'sunday', 'january', 'february', 'august', 'september',
    'october', 'november', 'december', 'fortnight',
  ];

  static final _ranges = RegExp(
    r'\b(between|from) (the )?(\d+(st|nd|rd|th)?\b(?! ?(am|pm|a m|p m|\d))|mon|'
    r'tue|wed|thu|fri|sat|sun|jan|feb|march|apr|may|jun|jul|aug|sep|oct|nov|'
    r'dec)|\b(mon|tues|wednes|thurs|fri|satur|sun)day (to|through)\b|'
    r'\b(until|till|since(?! last week))\b',
  );

  static final _usual = RegExp(r'\b(usual|usually|normal|average)\b');

  /// Other words about time. What is left of a question may have none of them.
  static final _unknown = [
    for (final words in [
      // Months and longer.
      'january|february|august|september|october|november|december|jan|feb|'
          'april|apr|june|jun|july|jul|aug|sept?|oct|nov|dec|'
          '(in|last|this|of|during|early|late|mid|all) (may|march|mar)',
      'months?|monthly|years?|yearly|quarters?|decades?|seasons?|'
          r'(19|20)\d\d|semester|centur(y|ies)',
      '(in|last|this|during|over|all) (the )?(spring|summer|autumn|winter|'
          'fall|monsoon)',
      // Kinds of days.
      'weekends?|weekdays?|(work|working|office)( |)days?|'
          '(mon|tues|wednes|thurs|fri|satur|sun)days?',
      'christmas|xmas|boxing day|new year|diwali|holi|eid|navratri|dussehra|'
          'pongal|onam|easter|ramadan|ramzan|thanksgiving|halloween|'
          'valentine\\w*|holidays?|vacation|birthday|anniversary',
      // Counted in another way than the sentences do.
      'fortnights?|weeks|week (before|after|ago|\\w+day)|'
          '(first|second|third|last|other|next|that|those|some|same|one) '
          '(week|night|day|month|evening|morning)s?',
      r'\d+(st|nd|rd|th)|\d+ (days|nights)|on \d{1,2} \d{1,2}|unknown date',
      '(two|three|four|five|six|eight|nine|ten|few|couple of|several) '
          '(nights|days)',
      r'(last|past|previous|next)( \w+){0,2} (hours?|hrs?|minutes?|mins?)',
      // Before, after and to come.
      '(days?|nights?|evening|morning) (before|earlier)\$|ago|ever|all time|'
          'always|whole time|before (this|last)|a while|in the past|'
          'back (then|when)|used to|previously|earlier (in|this)|'
          'during (?!(the night|my sleep|sleep)\\b)\\w+',
      'tomorrow|next|tonight|later (today|this)|upcoming|coming',
    ])
      RegExp('\\b($words)(?!\\w)'),
  ];
}
