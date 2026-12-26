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
  const AskedTime._(this.days, this.lengths, {this.isUnknown = false});

  /// A night begins on its [day], and you wake up on the next.
  final List<({LocalDay day, bool isNight})> days;

  /// 7 for the week, or 28 or 90 days.
  final Set<int> lengths;

  /// Explain has no sentences for it, such as "in October".
  final bool isUnknown;

  bool get isNone => !isUnknown && days.isEmpty && lengths.isEmpty;

  /// [q] in [plainWords]. Whatever isn't understood is unknown, so that a
  /// question about October never gets an answer about this week.
  factory AskedTime.of(String q, LocalDay today) {
    final days = <({LocalDay day, bool isNight})>[], lengths = <int>{};
    q = q
        .split(' ')
        .map((w) => _long.firstWhere((l) => sameWord(w, l), orElse: () => w))
        .join(' ');
    bool take(String words, void Function(Match) use) {
      final all = RegExp('\\b($words)\\b').allMatches(q).toList();
      all.forEach(use);
      for (final m in all) {
        q = q.replaceFirst(m[0]!, ' ');
      }
      return all.isNotEmpty;
    }

    void day(int ago, {bool night = false}) =>
        days.add((day: today.addDays(-ago), isNight: night));

    take(r'(the )?night before last', (_) => day(2, night: true));
    take(r'(the )?day before yesterday', (_) => day(2));
    take(
      r"(last|yesterday|yesterday's) (night|evening)|overnight",
      (_) => day(1, night: true),
    );
    take(r"yesterday('s)?", (_) => day(1));
    take(r"(so far )?today('s)?|this morning", (_) => day(0));
    take(r'(\d{1,2}|a|one|two|three|four|five|six) (days?|nights?) ago', (m) {
      final n = int.tryParse(m[2]!) ?? _words.indexOf(m[2]!);
      day(n < 1 ? 1 : n, night: m[3]!.startsWith('night'));
    });
    take(
      r'(last|past|previous)?( )?(7|seven|28|twenty eight|90|ninety) days|'
      r'(last|past|previous) (4|four) weeks|(last|past|previous) (3|three) '
      r'months',
      (m) => lengths.add(
        RegExp(r'\b(7|seven)\b').hasMatch(m[0]!)
            ? 7
            : RegExp(r'28|eight|weeks').hasMatch(m[0]!)
            ? 28
            : 90,
      ),
    );
    // Before the weekdays, for "Monday to Friday" and "on Mondays".
    if (_unknown.any((r) => r.hasMatch(q))) {
      return const AskedTime._([], {}, isUnknown: true);
    }
    take(
      '(last |this |on )?(mon|tues|wednes|thurs|fri|satur|sun)day( night)?',
      (m) {
        final wanted = _weekdays.indexOf(m[3]!) + 1;
        final ago = (today.date.weekday - wanted) % 7;
        day(ago == 0 ? 7 : ago, night: m[4] != null);
      },
    );
    take(
      r'(this|last|past|the|my|a normal|a usual)( past)? week|lately|recently|'
      r'these days|(last|past) (few|couple of) days',
      (_) => lengths.add(7),
    );
    return AskedTime._(days, lengths);
  }

  static const _words = ['', 'one', 'two', 'three', 'four', 'five', 'six'];
  static const _weekdays = [
    'mon', 'tues', 'wednes', 'thurs', 'fri', 'satur', 'sun', //
  ];

  /// Words to recognise with a typing mistake in them.
  static const _long = [
    'yesterday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', //
    'saturday', 'sunday', 'january', 'february', 'august', 'september',
    'october', 'november', 'december',
  ];

  static final _unknown = [
    for (final words in [
      'jan(uary)?|feb(ruary)?|april|apr|june|jun|july|jul|aug(ust)?|'
          'sept?(ember)?|oct(ober)?|nov(ember)?|dec(ember)?',
      '(in|last|this|since|until|till|of|during|early|late|mid) (may|march)|'
          r'(may|march) \d+|\d+ (may|march)',
      'months?|years?|quarters?|decades?|seasons?|(19|20)\\d\\d',
      '(in|last|this|during|over) (the )?(spring|summer|autumn|winter|fall)',
      'weekends?|weekdays?|(mon|tues|wednes|thurs|fri|satur|sun)days',
      '(mon|tues|wednes|thurs|fri|satur|sun)day (to|until|till|through)',
      r'between \w+ and|on \d{1,2} \d{1,2}',
      r'\d+(st|nd|rd|th)|\d+ (days|nights|weeks)',
      '(two|three|four|five|six|ten|few|couple of|several) (nights|weeks)|'
          '(two|three|four|five|six|ten) days',
      '(week|weeks) (before|ago)|week before last|ago|since|until|ever|'
          'all time|always|whole time|before (this|last)',
      'tomorrow|next (week|night|day)|tonight|this (evening|afternoon)',
      'christmas|new year|diwali|easter|holidays?|vacation|birthday',
    ])
      RegExp('\\b($words)\\b'),
  ];
}
