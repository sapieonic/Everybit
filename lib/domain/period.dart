import 'dart:math';

import 'package:intl/intl.dart';

import '../data/database.dart';
import '../data/health_store.dart' show DayNumbers;
import 'daily.dart';
import 'day.dart';
import 'doses.dart';
import 'health.dart';
import 'links.dart';
import 'metrics.dart';
import 'noise.dart';
import 'summary.dart';
import 'tracker_type.dart';
import 'trends.dart';

// A week or a month next to the one before
//
// Three rules keep the figures true:
//
// - A day without an entry is not a zero. Averages go by the days that have a
//   value, and say how many those are.
// - Today isn't over. Whatever still grows during the day (everything you log,
//   steps, workouts) counts up to yesterday, and today gets a line of its own.
//   The night and the resting heart rate of today are final, so they count.
// - An unfinished period is compared with as many days at the start of the one
//   before. It is called higher or lower only by the test that Trends uses.
//   Otherwise both numbers are shown, and that is all.

enum PeriodKind {
  week('week'),
  month('month');

  const PeriodKind(this.word);
  final String word;
}

/// A week or a calendar month.
class Period {
  Period._(this.kind, this.first, this.last);

  /// The week that [day] is in. [firstWeekday] is 0 for Sunday to 6 for
  /// Saturday, as in Material.
  factory Period.week(LocalDay day, {required int firstWeekday}) {
    final first = day.addDays(-((day.date.weekday - firstWeekday) % 7));
    return Period._(PeriodKind.week, first, first.addDays(6));
  }

  factory Period.month(LocalDay day) {
    final (y, m) = (day.date.year, day.date.month);
    return Period._(
      PeriodKind.month,
      LocalDay(y, m, 1),
      LocalDay(y, m, _daysIn(y, m)),
    );
  }

  final PeriodKind kind;
  final LocalDay first;
  final LocalDay last;

  int get length => last.daysSince(first) + 1;
  List<LocalDay> get days => [
    for (var i = 0; i < length; i++) first.addDays(i),
  ];
  @override
  bool operator ==(Object other) =>
      other is Period && other.kind == kind && other.first == first;
  @override
  int get hashCode => Object.hash(kind, first);

  bool contains(LocalDay day) =>
      first.compareTo(day) <= 0 && last.compareTo(day) >= 0;

  Period get previous => switch (kind) {
    PeriodKind.week => Period._(kind, first.addDays(-7), first.addDays(-1)),
    PeriodKind.month => Period.month(first.addDays(-1)),
  };

  /// "This week, 20 to 26 Dec", "Last month, November" or "October 2025".
  String title(LocalDay today) {
    final now = today.date.year;
    final String dates;
    if (kind == PeriodKind.month) {
      dates = DateFormat(first.date.year == now ? 'MMMM' : 'MMMM y')
          .format(first.date);
    } else {
      final (a, b) = (first.date, last.date);
      final from = a.year != b.year
          ? 'd MMM y'
          : a.month != b.month
          ? 'd MMM'
          : 'd';
      final to = a.year != b.year || b.year != now ? 'd MMM y' : 'd MMM';
      dates =
          '${DateFormat(from).format(a)} to '
          '${DateFormat(to).format(b)}';
    }
    if (contains(today)) return 'This ${kind.word}, $dates';
    final next = last.addDays(1);
    final isLast = switch (kind) {
      PeriodKind.week => Period._(kind, next, next.addDays(6)),
      PeriodKind.month => Period.month(next),
    }.contains(today);
    return isLast ? 'Last ${kind.word}, $dates' : dates;
  }

  static int _daysIn(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;

  /// The same day [by] weeks or months further. From 31 January, a month on is
  /// the last day of February.
  static LocalDay move(PeriodKind kind, LocalDay day, int by) {
    if (kind == PeriodKind.week) return day.addDays(7 * by);
    final d = day.date;
    final first = DateTime.utc(d.year, d.month + by);
    return LocalDay(
      first.year,
      first.month,
      min(d.day, _daysIn(first.year, first.month)),
    );
  }
}

/// The day a week starts on in a country, 0 for Sunday to 6 for Saturday, by
/// the tables of Unicode that Android uses too. Without a known country it is
/// Sunday, as in Material.
int firstWeekdayIn(String? country) {
  bool among(String countries) => countries.split(' ').contains(country);
  if (country == null || country.isEmpty) return DateTime.sunday % 7;
  if (country == 'MV') return DateTime.friday;
  if (among('AE AF BH DJ DZ EG IQ IR JO KW LY OM QA SD SY')) {
    return DateTime.saturday;
  }
  return among(
        'AG AS BD BR BS BT BW BZ CA CO DM DO ET GT GU HK HN ID IL IN JM JP KE '
        'KH KR LA MH MM MO MT MX MZ NI NP PA PE PH PK PR PT PY SA SG SV TH TT '
        'TW UM US VE VI WS YE ZA ZW',
      )
      ? DateTime.sunday % 7
      : DateTime.monday;
}

/// Everything known about a period and the one before it.
class PeriodSummary {
  /// [entries], [health] and [doses] have to reach from the first day of the
  /// period before to the last day, or to [today]. More does no harm.
  PeriodSummary({
    required this.period,
    required this.today,
    required List<Tracker> trackers,
    required List<Entry> entries,
    required Map<LocalDay, DayNumbers> health,
    List<DueDose> doses = const [],
  }) : trackers = [
         for (final t in trackers)
           if (t.showOnToday && !t.hidden) t,
       ],
       _all = summarizeDays(
         from: period.previous.first,
         // A Fitbit day begins at midnight, so until 04:00 there can be
         // numbers for tomorrow already.
         to: period.contains(today) ? today : period.last,
         trackers: trackers,
         entries: entries,
         health: health,
       ) {
    for (final d in doses) {
      (_doses[d.day] ??= []).add(d);
    }
  }

  final Period period;
  final LocalDay today;

  /// The ones that Today shows.
  final List<Tracker> trackers;
  final List<DailySummary> _all;
  final _doses = <LocalDay, List<DueDose>>{};

  bool get isOver => !period.contains(today);
  late final int _split = period.first.daysSince(_all.first.day);

  /// The days of the period up to today, oldest first.
  late final List<DailySummary> days = _all.sublist(_split);
  late final List<DailySummary> _before = _all.sublist(0, _split);

  /// Those that are over, and so can be counted and compared.
  late final List<DailySummary> fullDays = isOver
      ? days
      : days.sublist(0, days.length - 1);

  /// Null once the period is over.
  DailySummary? get _today => isOver ? null : days.last;

  /// As many days of the period before as [n], or all of it when this one is
  /// over.
  List<DailySummary> _earlier(int n) =>
      isOver ? _before : _before.take(n).toList();

  /// Names those days: "First 3 days of the week before".
  String _earlierName(int n) {
    final before = '${period.kind.word} before';
    if (isOver || n >= _before.length) return _capital(before);
    return n == 1 ? 'First day of the $before' : 'First $n days of the $before';
  }

  /// How many things you logged on [day], hidden trackers included, as on
  /// Today.
  int loggedOn(LocalDay day) {
    final i = day.daysSince(period.first);
    return i < 0 || i >= days.length ? 0 : _logged(days[i]);
  }

  static int _logged(DailySummary d) =>
      d.trackers.values.fold(0, (sum, s) => sum + s.count);
  late final int _things = days.fold(0, (sum, d) => sum + _logged(d));
  late final int _daysLogged = days.where((d) => d.loggedAnything).length;

  // What there is to show ----------------------------------------------------

  late final List<Figure> _trackerFigures = [
    for (final t in trackers)
      switch (t.type) {
        TrackerType.amount ||
        TrackerType.rating => AverageFigure._(this, TrackerTrend(t)),
        TrackerType.yesNo => YesFigure._(this, t),
        TrackerType.words => WordsFigure._(this, t),
      },
  ];

  /// One for each shown tracker with an entry in this period.
  late final List<Figure> ofTrackers = [
    for (final f in _trackerFigures)
      if (f.hasData) f,
  ];

  /// The shown trackers without one.
  late final List<Tracker> silent = [
    for (final f in _trackerFigures)
      if (!f.hasData) f.tracker!,
  ];

  late final List<Figure> _healthFigures = [
    AverageFigure._(this, const HealthTrend(DayMetric.asleepMinutes)),
    AverageFigure._(this, const HealthTrend(DayMetric.steps)),
    AverageFigure._(this, const HealthTrend(DayMetric.restingHeartRate)),
    WorkoutFigure._(this),
  ];
  late final List<Figure> ofHealth = [
    for (final f in _healthFigures)
      if (f.hasData) f,
  ];

  late final _doseFigure = DoseFigure._(this);

  /// Null when no dose was due.
  late final Figure? ofDoses = _doseFigure.hasData ? _doseFigure : null;

  bool get isEmpty => _things == 0 && ofHealth.isEmpty && ofDoses == null;

  /// What the calendar can be coloured by: all that has a value in this period
  /// or in the one before, so that the choice stays while you look around.
  late final List<Figure> choices = [
    LoggedFigure._(this),
    for (final f in [..._healthFigures, _doseFigure, ..._trackerFigures])
      if (f.hasData || _before.any((d) => f._value(d) != null)) f,
  ];

  /// The one you chose, or else the night, or else what you logged.
  Figure choose(String? id) {
    Figure? find(String id) => choices.where((f) => f.id == id).firstOrNull;
    return (id == null ? null : find(id)) ??
        find(const HealthTrend(DayMetric.asleepMinutes).id) ??
        choices.first;
  }

  // The sentence on top --------------------------------------------------------

  /// The most useful true thing: a clear change, else a goal you mostly
  /// reached, else your sleep, else how much you logged.
  late final String headline = _headline();

  String _headline() {
    final now = isOver ? '' : ' so far';
    final word = period.kind.word;
    if (isEmpty) {
      return isOver
          ? 'Nothing recorded that $word'
          : 'Nothing logged yet this $word';
    }
    final averages = [
      ...ofHealth,
      ...ofTrackers,
    ].whereType<AverageFigure>().toList();
    for (final f in averages) {
      if (f.change case final change?) {
        final whole = isOver || f._counted.length >= _before.length;
        final than =
            ' than ${whole ? '' : 'in the same days of '}the $word before';
        return switch (f.metric) {
          HealthTrend(metric: DayMetric.asleepMinutes) =>
            'You slept $change a night$than',
          HealthTrend(metric: DayMetric.steps) =>
            'Your steps were $change a day$than',
          HealthTrend() => 'Your ${lowerFirst(f.name)} was $change$than',
          _ => '${f.name} was $change on an average day$than',
        };
      }
    }
    final goals = [
      for (final f in averages)
        if (f.goalDays case (final reached, final of)?
            when of >= 3 && reached * 2 >= of)
          (name: f.name, atMost: f._isAtMost, reached: reached, of: of),
    ]..sort((a, b) => (b.reached * a.of).compareTo(a.reached * b.of));
    if (goals.firstOrNull case final g?) {
      final days = g.reached == g.of
          ? 'all ${g.of} days'
          : '${g.reached} of the ${g.of} days';
      return 'You ${g.atMost ? 'stayed within' : 'reached'} your '
          '${lowerFirst(g.name)} goal on $days you logged it';
    }
    final sleep = _healthFigures.first as AverageFigure;
    if (sleep._now.count >= 3) {
      return 'You slept ${sleep.big.$1} a night on average';
    }
    if (_things == 0) {
      return isOver
          ? 'Nothing logged that $word'
          : 'Nothing logged yet this $word';
    }
    return '${_count(_things, 'thing')} logged on '
        '${_count(_daysLogged, 'day')}$now';
  }

  /// Says which days the figures cover, while the period isn't over.
  String? get note {
    if (isOver || isEmpty) return null;
    if (fullDays.isEmpty) {
      return 'This ${period.kind.word} begins today. Averages and comparisons '
          'start tomorrow.';
    }
    final today = [
      for (final f in ofHealth)
        if (!f.grows && f._value(days.last) != null)
          f.id == const HealthTrend(DayMetric.asleepMinutes).id
              ? 'last night’s sleep'
              : 'today’s ${lowerFirst(f.name)}',
    ];
    return 'Today isn’t over, so these figures go up to yesterday.'
        '${today.isEmpty ? '' : ' ${_capital(today.join(' and '))} '
                  '${today.length == 1 ? 'is' : 'are'} in already.'}';
  }
}

/// One day of a [Figure], ready to draw.
class DayMark {
  DayMark(
    this.day, {
    required this.value,
    required this.level,
    required this.short,
    required this.spoken,
    required this.isToday,
    required this.isFuture,
  });
  final LocalDay day;

  /// Null when there is nothing for that day.
  final double? value;

  /// From 0 to 1, how high it is among the days shown.
  final double level;

  /// Short enough to stand in a calendar: "7:05", "8.2k", "Yes".
  final String? short;

  /// "7 h 5 min", or "nothing".
  final String spoken;
  final bool isToday;
  final bool isFuture;
}

/// How a figure is best drawn day by day.
enum FigureShape {
  /// Something that adds up, from 0.
  bars,

  /// Something that goes up and down.
  line,

  /// Done or not.
  ticks,
}

/// One tracker, one Fitbit number or your medicines over a period: what a card
/// says about it, and its days.
sealed class Figure {
  Figure(this._of);
  final PeriodSummary _of;

  /// Remembers a choice. Stored, so never change how it is made.
  String get id;
  String get name;
  Tracker? get tracker => null;
  FigureShape get shape;

  /// True when today isn't complete yet. It is then left out of every figure.
  bool get grows => true;

  double? _value(DailySummary d);
  String _say(DailySummary d);
  String _shortOf(DailySummary d, double most);

  late final bool hasData = _of.days.any((d) => _value(d) != null);

  /// The days that count.
  late final List<DailySummary> _counted = grows ? _of.fullDays : _of.days;
  late final List<DailySummary> _then = _of._earlier(_counted.length);
  late final String _thenName = _of._earlierName(_counted.length);

  DailySummary? get _todaySoFar => switch (_of._today) {
    final d? when grows && _value(d) != null => d,
    _ => null,
  };

  /// The figure itself, and what follows it in smaller text.
  late final (String, String?) big =
      _counted.every((d) => _value(d) == null) && _todaySoFar != null
      ? (_say(_todaySoFar!), 'so far today')
      : _big;
  (String, String?) get _big;

  /// Everything else worth saying, one sentence each.
  late final List<String> lines = [
    if (_counted.any((d) => _value(d) != null)) ...[
      ..._lines,
      if (_todaySoFar case final d?) 'Today so far: ${_say(d)}.',
    ],
    if (_then.any((d) => _value(d) != null)) ?_comparison,
  ];
  Iterable<String> get _lines;
  String? get _comparison;

  late final _allDays = [for (final d in _of.days) ?_value(d)];

  /// Where [DayMark.level] is 0 and 1.
  late final (double, double) range = _range();
  (double, double) _range() =>
      _allDays.isEmpty ? (0, 0) : (_allDays.reduce(min), _allDays.reduce(max));

  /// One for each day of the period, those still to come included.
  late final List<DayMark> marks = [
    for (final (i, day) in _of.period.days.indexed)
      if (i < _of.days.length)
        _mark(_of.days[i])
      else
        DayMark(
          day,
          value: null,
          level: 0,
          short: null,
          spoken: 'not yet',
          isToday: false,
          isFuture: true,
        ),
  ];

  DayMark _mark(DailySummary d) {
    final v = _value(d);
    final (low, high) = range;
    return DayMark(
      d.day,
      value: v,
      level: v == null ? 0 : levelOf(v),
      short: v == null ? null : _shortOf(d, high),
      spoken: v == null ? 'nothing' : _say(d),
      isToday: d.day == _of.today,
      isFuture: false,
    );
  }

  double levelOf(double v) {
    final (low, high) = range;
    return high - low < 1e-9 ? 1 : ((v - low) / (high - low)).clamp(0, 1);
  }

  /// The lowest and the highest day in words, for the key of the calendar. Null
  /// when they are alike, or when the days are only done or not.
  (String, String)? get ends {
    if (shape == FigureShape.ticks || _allDays.isEmpty) return null;
    DailySummary? low, high;
    for (final d in _of.days) {
      final v = _value(d);
      if (v == null) continue;
      if (low == null || v < _value(low)!) low = d;
      if (high == null || v > _value(high)!) high = d;
    }
    final (a, b) = (_say(low!), _say(high!));
    return a == b ? null : (a, b);
  }

  /// "Tue" in a week, "3 Dec" in a month.
  String _nameOf(LocalDay day) =>
      DateFormat(_of.period.kind == PeriodKind.week ? 'EEE' : 'd MMM')
          .format(day.date);

  /// Up to four days by name.
  String _namesOf(List<DailySummary> days) =>
      days.length > 4 ? '' : ': ${days.map((d) => _nameOf(d.day)).join(', ')}';
}

/// Something with an average: an amount, a rating, sleep, steps or pulse.
class AverageFigure extends Figure {
  AverageFigure._(super._of, this.metric);
  final TrendMetric metric;

  @override
  String get id => metric.id;
  @override
  String get name => metric.label;
  @override
  Tracker? get tracker => switch (metric) {
    TrackerTrend(:final tracker) => tracker,
    _ => null,
  };
  DayMetric? get _health => switch (metric) {
    HealthTrend(:final metric) => metric,
    _ => null,
  };
  bool get _isRating => tracker?.type == TrackerType.rating;
  bool get _isAmount => tracker?.type == TrackerType.amount;
  bool get _isAtMost => tracker?.goalKind == GoalKind.atMost;

  @override
  FigureShape get shape => _isRating || _health == DayMetric.restingHeartRate
      ? FigureShape.line
      : FigureShape.bars;
  @override
  bool get grows => metric.growsDuringDay;

  /// The goal, where one is set.
  double? get goal => _isAmount ? tracker!.goalValue : null;

  @override
  double? _value(DailySummary d) => metric.valueOn(d);
  @override
  String _say(DailySummary d) {
    final value = metric.format(_value(d)!);
    return _health == DayMetric.steps
        ? '$value ${value == '1' ? 'step' : 'steps'}'
        : value;
  }

  @override
  String _shortOf(DailySummary d, double most) {
    final v = _value(d)!;
    if (_health == DayMetric.asleepMinutes) return shortMinutes(v);
    if (_isRating) return formatNumber(v, 1);
    final litres =
        _isAmount &&
        tracker!.unit?.trim().toLowerCase() == 'ml' &&
        most >= 1000;
    return shortNumber(litres ? v / 1000 : v);
  }

  @override
  (double, double) _range() => _isRating ? (1, 5) : super._range();
  @override
  (String, String)? get ends =>
      _isRating ? (metric.format(1), metric.format(5)) : super.ends;

  /// Compares days as Trends does. The index says how far apart they are.
  late final _comparison2 = Comparison(
    [
      for (final (i, d) in _then.indexed)
        if (_value(d) case final v?) (day: i, value: v),
    ],
    [
      for (final (i, d) in _counted.indexed)
        if (_value(d) case final v?) (day: _of._split + i, value: v),
    ],
  );
  Group get _now => _comparison2.after;

  /// "38 min longer", or null unless it is a clear change.
  late final String? change = () {
    final (a, b) = (_comparison2.before.average, _now.average);
    if (a == null || b == null) return null;
    return _comparison2.isClear(atLeast: Trend.needed)
        ? metric.describeChange(a, b)
        : null;
  }();

  @override
  (String, String?) get _big {
    final average = _now.average;
    if (average == null) return ('–', null);
    return (
      metric.format(average, _comparison2.before.average),
      switch (_health) {
        DayMetric.asleepMinutes => 'a night',
        DayMetric.steps => 'a day',
        _ =>
          _isAmount && _now.count < _counted.length
              ? 'a logged day'
              : _isAmount
              ? 'a day'
              : 'on average',
      },
    );
  }

  /// On how many of the days you logged it you kept to the goal.
  late final (int, int)? goalDays = goal == null || _now.count == 0
      ? null
      : (
          _counted.where((d) {
            final s = d.trackers[tracker!.id];
            return s != null && (s.stillToGo ?? s.overBy) == 0;
          }).length,
          _now.count,
        );

  @override
  Iterable<String> get _lines sync* {
    if (tracker case final t?) {
      yield '${_loggedOn(_of, t, _now.count, _counted)}.';
      if (goalDays case (final n, final of)?) {
        yield 'Goal of at ${_isAtMost ? 'most' : 'least'} '
            '${formatAmount(goal!, t.unit)}: ${_isAtMost ? 'kept' : 'reached'} '
            'on $n of ${_count(of, 'logged day')}.';
      }
    } else {
      final thing = _health == DayMetric.asleepMinutes ? 'night' : 'day';
      yield 'Recorded on ${_now.count} of ${_count(_counted.length, thing)}.';
    }
    // The chart of a week shows each number already.
    if (_of.period.kind == PeriodKind.week || _now.count < 2) return;
    final (low, high) = _ends();
    final (a, b) = (metric.format(_value(low)!), metric.format(_value(high)!));
    if (a == b) return;
    yield 'From $a on ${_nameOf(low.day)} to $b on ${_nameOf(high.day)}.';
  }

  (DailySummary, DailySummary) _ends() {
    final known = _counted.where((d) => _value(d) != null).toList();
    DailySummary pick(bool Function(double, double) better) =>
        known.reduce((a, b) => better(_value(b)!, _value(a)!) ? b : a);
    return (pick((x, y) => x < y), pick((x, y) => x > y));
  }

  @override
  String? get _comparison {
    final then = _comparison2.before;
    final average = metric.format(then.average!, _now.average);
    final logged = tracker == null
        ? ''
        : ', logged on ${_part(then.count, _of._known(tracker!, _then))}';
    return '$_thenName: $average$logged.'
        '${change == null ? '' : ' That is $change now, a bigger gap than '
                  'your usual ups and downs.'}';
  }
}

/// A yes/no tracker: the days it was yes.
class YesFigure extends Figure {
  YesFigure._(super._of, this.tracker);
  @override
  final Tracker tracker;
  @override
  String get id => 'tracker:${tracker.id}';
  @override
  String get name => tracker.name;
  @override
  FigureShape get shape => FigureShape.ticks;

  @override
  double? _value(DailySummary d) => TrackerTrend(tracker).valueOn(d);
  @override
  String _say(DailySummary d) => _value(d) == 1 ? 'yes' : 'no';
  @override
  String _shortOf(DailySummary d, double most) => _value(d) == 1 ? 'Yes' : 'No';
  @override
  (double, double) _range() => (0, 1);

  int _yes(List<DailySummary> of) => of.where((d) => _value(d) == 1).length;
  int _answers(List<DailySummary> of) =>
      of.where((d) => _value(d) != null).length;

  @override
  (String, String?) get _big => (_count(_yes(_counted), 'day'), 'with a yes');
  @override
  Iterable<String> get _lines => [
    '${_loggedOn(_of, tracker, _answers(_counted), _counted)}.',
  ];
  @override
  String get _comparison =>
      '$_thenName: yes on ${_yes(_then)}, logged on '
      '${_part(_answers(_then), _of._known(tracker, _then))}.';
}

/// A tracker of words: how many, and what you tagged them with.
class WordsFigure extends Figure {
  WordsFigure._(super._of, this.tracker);
  @override
  final Tracker tracker;
  @override
  String get id => 'tracker:${tracker.id}';
  @override
  String get name => tracker.name;
  @override
  FigureShape get shape => FigureShape.bars;

  @override
  double? _value(DailySummary d) => d.trackers[tracker.id]?.count.toDouble();
  @override
  String _say(DailySummary d) => '${_value(d)!.round()} logged';
  @override
  String _shortOf(DailySummary d, double most) => shortNumber(_value(d)!);

  int _sum(List<DailySummary> of) =>
      of.fold(0, (sum, d) => sum + (_value(d) ?? 0).round());
  int _on(List<DailySummary> of) => of.where((d) => _value(d) != null).length;

  /// The tags used most, with how often. One that you used only once is left
  /// out, unless that goes for all of them.
  late final List<(String, int)> tags = () {
    final counts = <String, int>{};
    for (final d in _counted) {
      for (final e in d.trackers[tracker.id]?.entries ?? const <Entry>[]) {
        for (final tag in e.tags.toSet()) {
          counts[tag] = (counts[tag] ?? 0) + 1;
        }
      }
    }
    final all = [for (final e in counts.entries) (e.key, e.value)]
      ..sort((a, b) => b.$2 != a.$2 ? b.$2 - a.$2 : a.$1.compareTo(b.$1));
    final often = all.where((t) => t.$2 > 1).take(3).toList();
    return often.isNotEmpty || all.length > 3 ? often : all;
  }();

  @override
  (String, String?) get _big => ('${_sum(_counted)}', 'logged');
  @override
  Iterable<String> get _lines => [
    '${_loggedOn(_of, tracker, _on(_counted), _counted)}.',
    if (tags.isNotEmpty)
      '${tags.any((t) => t.$2 > 1) ? 'Most used tags' : 'Tags'}: '
          '${tags.map((t) => t.$2 > 1 ? '${t.$1} (${t.$2})' : t.$1).join(', ')}'
          '.',
  ];
  @override
  String get _comparison =>
      '$_thenName: ${_sum(_then)}, on '
      '${_part(_on(_then), _of._known(tracker, _then))}.';
}

/// The days with a workout. The Fitbit has no number for a day without one.
class WorkoutFigure extends Figure {
  WorkoutFigure._(super._of);
  static const _metric = HealthTrend(DayMetric.exerciseMinutes);
  @override
  String get id => _metric.id;
  @override
  String get name => _metric.label;
  @override
  FigureShape get shape => FigureShape.bars;

  @override
  double? _value(DailySummary d) => _metric.valueOn(d);
  @override
  String _say(DailySummary d) => _metric.format(_value(d)!);
  @override
  String _shortOf(DailySummary d, double most) => shortMinutes(_value(d)!);

  String _sum(List<DailySummary> of) =>
      _metric.format(of.fold(0.0, (sum, d) => sum + (_value(d) ?? 0)));
  int _on(List<DailySummary> of) => of.where((d) => _value(d) != null).length;

  @override
  (String, String?) get _big => (_sum(_counted), 'in all');
  @override
  Iterable<String> get _lines {
    final worn = _counted.where((d) => wasWorn(d.health)).length;
    return [
      'Workouts on ${_count(_on(_counted), 'day')}.'
          '${worn == _counted.length ? '' : ' Your Fitbit has readings for '
                    '${_part(worn, _counted.length)}.'}',
    ];
  }

  @override
  String get _comparison =>
      '$_thenName: ${_sum(_then)}, on ${_count(_on(_then), 'day')}.';
}

/// Your medicines: doses taken, out of those that were due.
///
/// A dose without an answer is "not marked", never "missed": it may have been
/// taken. Today's open doses still have time, so they aren't in here.
class DoseFigure extends Figure {
  DoseFigure._(super._of);
  @override
  String get id => 'medicines';
  @override
  String get name => 'Medicines';
  @override
  FigureShape get shape => FigureShape.ticks;

  DoseCount _doses(Iterable<DailySummary> days) =>
      DoseCount(days.expand((d) => _of._doses[d.day] ?? const []));

  @override
  double? _value(DailySummary d) {
    final all = _of._doses[d.day] ?? const [];
    return all.isEmpty ? null : _doses([d]).taken / all.length;
  }

  @override
  String _say(DailySummary d) =>
      '${_doses([d]).taken} of ${_of._doses[d.day]!.length} taken';
  @override
  String _shortOf(DailySummary d, double most) =>
      '${_doses([d]).taken}/${_of._doses[d.day]!.length}';
  @override
  (double, double) _range() => (0, 1);

  @override
  (String, String?) get _big {
    final c = _doses(_counted);
    return ('${c.taken} of ${c.total}', 'taken');
  }

  @override
  Iterable<String> get _lines {
    List<DailySummary> days(int Function(DoseCount) of) => [
      for (final d in _counted)
        if (of(_doses([d])) > 0) d,
    ];
    final c = _doses(_counted);
    final (open, skipped) = (days((c) => c.unanswered), days((c) => c.skipped));
    return [
      if (c.taken == c.total) 'Every dose that was due is marked as taken.',
      if (open.isNotEmpty)
        '${c.unanswered} not marked, on '
            '${_count(open.length, 'day')}${_namesOf(open)}.',
      if (skipped.isNotEmpty)
        '${c.skipped} skipped, on '
            '${_count(skipped.length, 'day')}${_namesOf(skipped)}.',
    ];
  }

  @override
  String get _comparison {
    final c = _doses(_then);
    return '$_thenName: ${c.taken} of ${c.total} taken.';
  }
}

/// Everything you logged, for the calendar.
class LoggedFigure extends Figure {
  LoggedFigure._(super._of);
  @override
  String get id => 'logged';
  @override
  String get name => 'Everything you logged';
  @override
  FigureShape get shape => FigureShape.bars;

  @override
  double? _value(DailySummary d) =>
      d.loggedAnything ? PeriodSummary._logged(d).toDouble() : null;
  @override
  String _say(DailySummary d) =>
      '${_count(PeriodSummary._logged(d), 'thing')} logged';
  @override
  String _shortOf(DailySummary d, double most) => shortNumber(_value(d)!);
  @override
  (String, String?) get _big => ('${_of._things}', 'logged');
  @override
  Iterable<String> get _lines => const [];
  @override
  String? get _comparison => null;
}

extension on PeriodSummary {
  /// How many of [days] you had the tracker on.
  int _known(Tracker t, List<DailySummary> days) {
    final known = knownDays(Habit.logged(t.id), _all, [t]);
    return days.where((d) => known(d.day)).length;
  }
}

/// "Logged on 4 of 7 days". Days before you had the tracker aren't counted.
String _loggedOn(
  PeriodSummary of,
  Tracker t,
  int logged,
  List<DailySummary> days,
) {
  final known = of._known(t, days);
  return 'Logged on ${_part(logged, known)}'
      '${known < days.length ? ' since you added it' : ''}';
}

String _part(int n, int of) => '$n of ${_count(of, 'day')}';

/// "7:05" for 7 hours and 5 minutes.
String shortMinutes(double minutes) {
  final m = minutes.round();
  return '${m ~/ 60}:${'${m % 60}'.padLeft(2, '0')}';
}

/// At most four characters wide or so: "8.2k", "250", "1.75".
String shortNumber(double v) => switch (v.abs()) {
  >= 999500 => '${formatNumber(v / 1e6, 1)}M',
  >= 9950 => '${formatNumber((v / 1000).roundToDouble())}k',
  >= 999.5 => '${formatNumber(v / 1000, 1)}k',
  >= 99.5 => formatNumber(v.roundToDouble()),
  >= 9.95 => formatNumber(v, 1),
  _ => formatNumber(v),
};

String _capital(String s) => s[0].toUpperCase() + s.substring(1);
String _count(int n, String thing) => n == 1 ? '1 $thing' : '$n ${thing}s';
