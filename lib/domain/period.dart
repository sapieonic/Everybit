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
import 'units.dart';

// A week or a month next to the one before
//
// Three rules keep the figures true:
//
// - A day without an entry is not a zero. Averages go by the days that have a
//   value, and say how many those are.
// - Today isn't over. Whatever still grows during the day (everything you log
//   except readings such as your weight, steps, workouts) counts up to yesterday, and today gets a line of its own.
//   The night and the resting heart rate of today are final, so they count.
// - An unfinished period is compared with as many days at the start of the one
//   before. It is called higher or lower only by the test that Trends uses.
//   Otherwise both numbers are shown, and that is all. Totals are shown next
//   to each other only when about as many days could count towards both.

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

  /// "20 to 26 December", "27 Dec to 2 Jan" or "December 2026".
  String dates(LocalDay today) {
    if (kind == PeriodKind.month) {
      return DateFormat('MMMM y').format(first.date);
    }
    final (a, b) = (first.date, last.date);
    // A year only where it is needed, and once: it can't be another one for the
    // first day of a week around New Year.
    final year = b.year == today.date.year || near(today) != null ? '' : ' y';
    final (from, to) = a.month != b.month
        ? ('d MMM', 'd MMM$year')
        : ('d', 'd MMMM$year');
    return '${DateFormat(from).format(a)} to ${DateFormat(to).format(b)}';
  }

  /// "This week" or "Last month", and null for one further back.
  String? near(LocalDay today) {
    if (contains(today)) return 'This ${kind.word}';
    return contains(move(kind, today, -1)) ? 'Last ${kind.word}' : null;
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
         // A deleted one stays with the days on which you used it.
         for (final t in trackers)
           if (t.showOnToday &&
               t.hidden &&
               entries.any(
                 (e) => e.trackerId == t.id && period.contains(e.day),
               ))
             t,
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
      if (!d.asNeeded) (_doses[d.day] ??= []).add(d);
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

  /// Names those days: "Week before", "Last Mon–Thu" or "1 to 25 Nov".
  String _earlierName(int n) {
    final isWeek = period.kind == PeriodKind.week;
    if (isOver && isWeek) return 'Week before';
    final first = _before.first.day.date;
    if (isOver || n >= _before.length) {
      return isWeek ? 'Last week' : DateFormat('MMMM').format(first);
    }
    final last = _before[n - 1].day.date;
    String day(DateTime d, String format) => DateFormat(format).format(d);
    return switch ((isWeek, n == 1)) {
      (true, true) => 'Last ${day(first, 'EEEE')}',
      (true, false) => 'Last ${day(first, 'EEE')}–${day(last, 'EEE')}',
      (false, true) => day(first, 'd MMM'),
      (false, false) => '1 to ${day(last, 'd MMM')}',
    };
  }

  /// How many things you logged on [day], deleted trackers included, as on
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

  late final _sleep = AverageFigure._(
    this,
    const HealthTrend(DayMetric.asleepMinutes),
  );
  late final List<Figure> _healthFigures = [
    _sleep,
    AverageFigure._(this, const HealthTrend(DayMetric.steps)),
    AverageFigure._(this, const HealthTrend(DayMetric.restingHeartRate)),
    WorkoutFigure._(this),
  ];
  late final List<Figure> ofHealth = [
    for (final f in _healthFigures)
      if (f.hasData) f,
  ];

  /// The one of [ofHealth] that is your sleep, if it is there.
  late final Figure? ofSleep = _sleep.hasData ? _sleep : null;

  late final _doseFigure = DoseFigure._(this);

  /// Null when no dose was due.
  late final Figure? ofDoses = _doseFigure.hasData ? _doseFigure : null;

  bool get isEmpty => _things == 0 && ofHealth.isEmpty && ofDoses == null;

  /// What the calendar can be coloured by: all that has a value in this period
  /// or in the one before, so that the choice stays while you look around.
  late final List<Figure> choices = [
    LoggedFigure._(this),
    for (final f in [..._trackerFigures, ..._healthFigures, _doseFigure])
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

  /// What stood out most: the clearest change, else a goal you reached on more
  /// days than before, else the figure that differs most from before, as two
  /// plain numbers, else nothing special. That is your sleep, or how much you
  /// logged. A goal you always reach would be the same news every time.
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
    final changed = _most([
      for (final f in averages)
        if (f.change != null) (f, f._comparison.strength),
    ]);
    if (changed case final f?) {
      final than = ' than ${_daysBefore(f)}';
      return switch (f.metric) {
        HealthTrend(metric: DayMetric.asleepMinutes) =>
          'You slept ${f.change} a night$than',
        HealthTrend(metric: DayMetric.steps) =>
          'Your steps were ${f.change} a day$than',
        HealthTrend() =>
          'Your ${lowerFirst(f.metric.label)} was ${f.change}$than',
        _ => '${f.name} was ${f.change} on an average ${f._day}$than',
      };
    }
    final goal = _most([
      for (final f in averages)
        if (_goalNews(f) case final more?) (f, more),
    ]);
    if (goal case final f?) {
      final (reached, of) = f.goalDays!;
      final g = (name: f.name, atMost: f._isAtMost, reached: reached, of: of);
      final days = g.reached == g.of
          ? 'all ${g.of} days'
          : '${g.reached} of the ${g.of} days';
      return 'You ${g.atMost ? 'stayed within' : 'reached'} your '
          '${lowerFirst(g.name)} goal on $days you logged it';
    }
    final unusual = _most([
      for (final f in averages)
        if (f._isUnusual) (f, f._comparison.unusualness),
    ]);
    if (unusual case final f?) {
      return '${f._sentence}, ${f._thenBrief} ${_daysBefore(f)}';
    }
    if (_sleep._now.count >= 3) {
      return 'You slept ${_sleep.big.$1} a night on average';
    }
    if (_things == 0) {
      return isOver
          ? 'Nothing logged that $word'
          : 'Nothing logged yet this $word';
    }
    return '${countOf(_things, 'thing')} logged on '
        '${countOf(_daysLogged, 'day')}$now';
  }

  /// "the week before", or "in the same days of the week before".
  String _daysBefore(Figure f) {
    final whole = isOver || f._counted.length >= _before.length;
    return '${whole ? '' : 'in the same days of '}the ${period.kind.word} before';
  }

  /// The one with the largest number. Of equal ones the first.
  static AverageFigure? _most(List<(AverageFigure, double)> of) {
    (AverageFigure, double)? most;
    for (final x in of) {
      if (most == null || x.$2 > most.$2) most = x;
    }
    return most?.$1;
  }

  /// How much more often than in the period before you reached the goal of [f],
  /// as a share of the days. Null unless you mostly did, and on at least two
  /// days more. Without days to compare with, any goal is news.
  static double? _goalNews(AverageFigure f) {
    if (f.goalDays case (final reached, final of)?
        when of >= 3 && reached * 2 >= of) {
      final share = reached / of;
      final (was, days) = f._goalDaysIn(f._then);
      if (days == 0) return share;
      final more = share - was / days;
      return reached >= was + 2 && more > 0 ? more : null;
    }
    return null;
  }

  /// Says which days the figures in [shown] cover, while today isn't over.
  String? noteFor(List<Figure> shown) {
    if (!shown.any((f) => f.grows) || isOver) return null;
    if (fullDays.isEmpty) return 'Averages start tomorrow';
    final settled = [
      for (final f in shown)
        if (!f.grows && f._value(days.last) != null) f.name.toLowerCase(),
    ];
    return settled.isEmpty
        ? 'Up to yesterday, as today isn’t over'
        : 'Up to yesterday, except ${settled.join(' and ')}';
  }

  // The best and the hardest day ----------------------------------------------

  /// Names of a rating for which 5 is surely the good end. The icon says
  /// nothing about that, and "Low mood" is the other way round.
  static const _goodNames = {
    'mood',
    'my mood',
    'daily mood',
    'happiness',
    'happy',
    'how i feel',
    'wellbeing',
    'well-being',
  };

  /// The days on which you rated your mood highest and lowest. Null without a
  /// tracker for it, with fewer than three rated days, or when they are all
  /// alike.
  ({MoodDay best, MoodDay hardest})? get moodDays {
    final mood = trackers
        .where(
          (t) =>
              t.type == TrackerType.rating &&
              _goodNames.contains(t.name.trim().toLowerCase()),
        )
        .firstOrNull;
    if (mood == null) return null;
    final rated = [
      for (final d in fullDays)
        if (d.trackers[mood.id]?.average case final v?) (d, v),
    ];
    if (rated.length < 3) return null;
    final values = [for (final (_, v) in rated) v];
    final (low, high) = (values.reduce(min), values.reduce(max));
    if (low == high) return null;
    MoodDay at(double value) => _moodDay(mood, value, [
      for (final (d, v) in rated)
        if (v == value) d,
    ]);
    return (best: at(high), hardest: at(low));
  }

  MoodDay _moodDay(Tracker mood, double value, List<DailySummary> on) {
    final isWeek = period.kind == PeriodKind.week;
    String names(String format) =>
        on.map((d) => DateFormat(format).format(d.day.date)).join(', ');
    final rating = '${mood.name} ${formatNumber(value, 1)}';
    if (on.length > 1) {
      return MoodDay._(
        on.length > 3
            ? '${on.length} days'
            : isWeek
            ? names('EEE')
            : '${names('d')} ${DateFormat('MMM').format(period.first.date)}',
        '$rating each',
      );
    }
    const sleep = HealthTrend(DayMetric.asleepMinutes);
    final slept = sleep.valueOn(on.single);
    return MoodDay._(
      names(isWeek ? 'EEEE' : 'EEEE d'),
      slept == null ? rating : '$rating, slept ${sleep.format(slept)}',
      on.single.day,
    );
  }
}

/// The best or the hardest day of a period, or several that were alike.
class MoodDay {
  const MoodDay._(this.title, this.detail, [this.day]);

  /// "Friday", "Friday 25", "3, 8 Dec" or "5 days".
  final String title;

  /// "Mood 5, slept 8 h 13".
  final String detail;

  /// Null when there are several.
  final LocalDay? day;
}

/// One thing that could be done on a day.
enum Dot {
  done,
  notDone,

  /// Its time hasn't come yet.
  later,
}

/// One day of a [Figure], ready to draw.
class DayMark {
  DayMark(
    this.day, {
    this.value,
    this.height = 0,
    this.step = 0,
    this.dots = const [],
    this.short,
    required this.spoken,
    this.isToday = false,
    this.isFuture = false,
  });
  final LocalDay day;

  /// Null when there is nothing for that day.
  final double? value;

  /// How high its bar is, from 0 to 1.
  final double height;

  /// Which of the four colours of the calendar it gets, from 0 to 3.
  final int step;

  /// One for each thing that could be done that day. Only for a figure of
  /// [FigureShape.dots].
  final List<Dot> dots;

  /// Short enough to stand in a calendar: "7:05", "8.2k", "Yes".
  final String? short;

  /// "7 h 5 min", or "nothing".
  final String spoken;
  final bool isToday;
  final bool isFuture;
}

/// How a figure is drawn day by day in a week.
enum FigureShape {
  /// How much it was.
  bars,

  /// Done or not.
  dots,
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
  FigureShape get shape => FigureShape.bars;

  /// True when today isn't complete yet. This figure then leaves it out.
  bool get grows => true;

  double? _value(DailySummary d);
  String _say(DailySummary d);
  String? _shortOf(DailySummary d);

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
  late final (String, String?) big = switch (_todaySoFar) {
    final d? when !_hasFullDay => _bigToday(d),
    _ => _big,
  };
  (String, String?) get _big;
  (String, String?) _bigToday(DailySummary d) => (capital(_say(d)), 'today');

  /// Whether a day that counts has a value, and not only today.
  late final bool _hasFullDay = _counted.any((d) => _value(d) != null);

  /// What the calendar shows, in a few words.
  String get title => hasData
      ? [big.$1, ?big.$2].join(' ')
      : 'Nothing ${_of.isOver ? 'that' : 'yet this'} ${_of.period.kind.word}';

  /// What else is worth saying, each in a few words: on how many days it was,
  /// how today goes, and how it was before.
  late final List<String> lines = [
    if (_hasFullDay) ?_days,
    ?_more,
    if (_todaySoFar case final d?) ..._today(d),
    if (_then.any((d) => _value(d) != null))
      if (_before case final before?) '$_thenName: $before',
  ];
  String? get _days;

  /// Something that only some figures have to add.
  String? get _more => null;

  /// Nothing when today is the number of the card already.
  List<String> _today(DailySummary d) => [
    if (_hasFullDay) 'Today so far: ${_say(d)}',
  ];

  /// The same figure for the days before, or null when they can't be compared.
  String? get _before;

  /// On how many of these days there is a value.
  int _answers(List<DailySummary> of) =>
      of.where((d) => _value(d) != null).length;

  /// Whether about the same share of days counts now and before, as [count] has
  /// it. Else a total of one says nothing next to that of the other.
  bool _isFair(int Function(List<DailySummary>) count) =>
      (count(_counted) / _counted.length - count(_then) / _then.length).abs() <=
      YesNoComparison.sameShare;

  late final _allDays = [for (final d in _of.days) ?_value(d)];

  /// The lowest and the highest value that the calendar tells apart.
  late final (double, double) range = _range();
  (double, double) _range() =>
      _allDays.isEmpty ? (0, 0) : (_allDays.reduce(min), _allDays.reduce(max));

  /// Where a bar begins, and where it is full.
  late final (double, double) _scale = _scaleOf();
  (double, double) _scaleOf() => (0, range.$2);

  /// One for each day of the period, those still to come included.
  late final List<DayMark> marks = [
    for (final (i, day) in _of.period.days.indexed)
      if (i < _of.days.length)
        _mark(_of.days[i])
      else
        DayMark(day, spoken: 'not yet', isFuture: true),
  ];

  DayMark _mark(DailySummary d) {
    final isToday = d.day == _of.today;
    final v = _value(d);
    if (v == null) return DayMark(d.day, spoken: 'nothing', isToday: isToday);
    final (from, to) = _scale;
    return DayMark(
      d.day,
      value: v,
      height: to <= from ? 0 : ((v - from) / (to - from)).clamp(0, 1),
      step: _step(v),
      dots: _dots(d),
      short: _shortOf(d),
      spoken: _say(d),
      isToday: isToday,
    );
  }

  List<Dot> _dots(DailySummary d) => const [];

  int _step(double v) {
    final (low, high) = range;
    return high - low < 1e-9 ? 3 : _part(v, low, high, 4);
  }

  /// In which of [parts] equal parts from [low] to [high] a value is.
  static int _part(double v, double low, double high, int parts) =>
      // The margin is for rounding inside the computer.
      ((v - low) / (high - low) * parts + 1e-9).floor().clamp(0, parts - 1);

  /// The lowest and the highest day in words, for the key of the calendar. Null
  /// when they are alike, or when the days are only done or not.
  (String, String)? get ends {
    if (shape == FigureShape.dots || _allDays.isEmpty) return null;
    String day(double value) =>
        _say(_of.days.firstWhere((d) => _value(d) == value));
    final (a, b) = (day(_allDays.reduce(min)), day(_allDays.reduce(max)));
    return a == b ? null : (a, b);
  }
}

/// Something with an average: an amount, a rating, sleep, steps or pulse.
class AverageFigure extends Figure {
  AverageFigure._(super._of, this.metric);
  final TrendMetric metric;

  @override
  String get id => metric.id;
  @override
  String get name => switch (health) {
    DayMetric.asleepMinutes => 'Sleep',
    DayMetric.restingHeartRate => 'Resting heart',
    _ => metric.label,
  };
  @override
  Tracker? get tracker => switch (metric) {
    TrackerTrend(:final tracker) => tracker,
    _ => null,
  };
  DayMetric? get health => switch (metric) {
    HealthTrend(:final metric) => metric,
    _ => null,
  };
  bool get _isRating => tracker?.type == TrackerType.rating;
  bool get _isAmount => tracker?.type == TrackerType.amount;
  bool get _isAtMost => tracker?.goalKind == GoalKind.atMost;

  @override
  bool get grows => metric.growsDuringDay;

  /// The goal, where one is set.
  double? get goal => _isAmount ? tracker!.goalValue : null;

  /// How high the line of the goal is in the chart, from 0 to 1.
  double? get goalHeight => goal == null ? null : goal! / _scale.$2;

  @override
  double? _value(DailySummary d) => metric.valueOn(d);
  @override
  String _say(DailySummary d) {
    final value = metric.format(_value(d)!);
    return health == DayMetric.steps
        ? '$value ${value == '1' ? 'step' : 'steps'}'
        : value;
  }

  @override
  String _shortOf(DailySummary d) {
    final v = _value(d)!;
    if (health == DayMetric.asleepMinutes) return shortMinutes(v);
    if (_isRating) return formatNumber(v, 1);
    return shortNumber(inLitres(tracker?.unit, range.$2) ? v / 1000 : v);
  }

  @override
  (double, double) _range() => _isRating ? (1, 5) : super._range();
  @override
  (double, double) _scaleOf() {
    if (_isRating) return (0, 5);
    final (low, high) = range;
    // A pulse of 60 and one of 63 would look the same from 0. The lowest day
    // still keeps a bar.
    return switch (health) {
      DayMetric.restingHeartRate => (min(50, low - 5), high),
      DayMetric.asleepMinutes when _of.period.kind == PeriodKind.month => (
        min(240, max(0, low - 30)),
        high,
      ),
      _ => (0, max(high, goal ?? 0)),
    };
  }

  bool _isMet(double v) => !_isAtMost && goal != null && goal! - v < 1e-6;

  /// The strongest colour is for a goal you reached, and the others share what
  /// is below it. Without one, or with a limit, it goes by the amount alone.
  @override
  int _step(double v) => goal == null || _isAtMost
      ? super._step(v)
      : _isMet(v)
      ? 3
      : Figure._part(v, range.$1, goal!, 3);

  @override
  (String, String)? get ends {
    if (_isRating) return (metric.format(1), metric.format(5));
    if (goal == null || _isAtMost || _allDays.isEmpty) return super.ends;
    // With every day in the same colour there is nothing to explain.
    return _isMet(range.$1)
        ? null
        : (
            metric.format(range.$1),
            '${formatAmount(goal!, tracker!.unit)} or more',
          );
  }

  /// Compares days as Trends does. The index says how far apart they are.
  late final _comparison = Comparison(
    [
      for (final (i, d) in _then.indexed)
        if (_value(d) case final v?) (day: i, value: v),
    ],
    [
      for (final (i, d) in _counted.indexed)
        if (_value(d) case final v?) (day: _of._split + i, value: v),
    ],
  );
  Group get _now => _comparison.after;

  /// Whether the headline may show both averages side by side, without calling
  /// it a change.
  bool get _isUnusual {
    if (!_comparison.isUnusual(atLeast: 3)) return false;
    // Two cups on each of five days are not two cups on each of two.
    if (_isAmount && !_isFair(_answers)) return false;
    final (a, b) = (_comparison.before.average!, _now.average!);
    // A pulse of 60 and one of 61 look the same to anyone.
    if (health == DayMetric.restingHeartRate) {
      return (a.round() - b.round()).abs() > 1;
    }
    return metric.describeChange(a, b) != null;
  }

  /// "13,300 steps a day", "Coffee: 2.4 cups a day".
  String get _sentence {
    final (big, small) = _big;
    return switch (health) {
      DayMetric.steps => '$big steps $small',
      DayMetric.asleepMinutes => '$big of sleep $small',
      _ => ['${metric.label}: $big', ?small].join(' '),
    };
  }

  /// The average before, as short as it can be beside the one of now.
  String get _thenBrief => _brief(_comparison.before.average!, _now.average);

  /// "38 min longer", or null unless it is a clear change.
  late final String? change = () {
    final (a, b) = (_comparison.before.average, _now.average);
    if (a == null || b == null) return null;
    return _comparison.isClear(atLeast: Trend.needed)
        ? metric.describeChange(a, b)
        : null;
  }();

  @override
  (String, String?) get _big {
    final average = _now.average;
    if (average == null) return ('–', null);
    final beside = _comparison.before.average;
    return switch (health) {
      DayMetric.asleepMinutes => (_brief(average, beside), 'a night'),
      DayMetric.restingHeartRate => (metric.format(average, beside), null),
      _ when _isRating => (_brief(average, beside), 'of 5'),
      _ when _isAmount && showsLatest(tracker!) => (
        metric.format(average, beside),
        'on average',
      ),
      _ => (metric.format(average, beside), 'a $_day'),
    };
  }

  /// A day without an entry isn't in the average of an amount.
  String get _day => _isAmount && !_isComplete ? 'logged day' : 'day';

  /// As short as it can be below the same number with its unit.
  String _brief(double v, double? beside) {
    final full = metric.format(v, beside);
    return isMl(tracker?.unit) || health == DayMetric.asleepMinutes
        ? full
        : full.split(' ').first;
  }

  /// On how many of the days you logged it you kept to the goal.
  late final (int, int)? goalDays = goal == null || _now.count == 0
      ? null
      : _goalDaysIn(_counted);

  /// How many of these [days] met the goal, of those with an entry.
  (int, int) _goalDaysIn(List<DailySummary> days) {
    final logged = [for (final d in days) ?d.trackers[tracker!.id]];
    return (
      logged.where((s) => (s.stillToGo ?? s.overBy) == 0).length,
      logged.length,
    );
  }

  /// How many days could have a value.
  late final int _possible = tracker == null
      ? _counted.length
      : _of._known(tracker!, _counted);
  bool get _isComplete => _now.count == _possible;

  @override
  String get title {
    if (goalDays case (final n, final of)?) {
      return 'Goal $_met on $n of ${countOf(of, _day)}';
    }
    return _now.count > 0 && (_isRating || health == DayMetric.restingHeartRate)
        ? '${super.title} on average'
        : super.title;
  }

  String get _met => _isAtMost ? 'kept' : 'met';

  @override
  String? get _days {
    // The goal has a line of its own.
    if (goal != null) return null;
    if (tracker case final t?) {
      return _isAmount && _isComplete && isCounted(t.unit)
          ? '${metric.format(_now.values.fold(0.0, (a, b) => a + b))} in all'
          : _onDays(_now.count, _possible, _counted.length, t);
    }
    final thing = health == DayMetric.asleepMinutes ? 'night' : 'day';
    return _isComplete
        ? null
        : 'On ${_now.count} of ${countOf(_possible, thing)}';
  }

  @override
  String? get _more {
    if (goal == null) return null;
    // Short enough for two lines in half the width.
    final days = switch (goalDays) {
      (final n, final of) =>
        ', $_met $n of ${_isComplete ? countOf(of, 'day') : '$of logged'}',
      null => '',
    };
    return 'Goal: at ${_isAtMost ? 'most' : 'least'} '
        '${formatAmount(goal!, tracker!.unit)}$days';
  }

  @override
  String get _before {
    // Two cups on each of five days are not two cups on each of two.
    final days = _isAmount && _now.count > 0 && !_isFair(_answers)
        ? ' on ${countOf(_comparison.before.count, 'day')}'
        : '';
    return '$_thenBrief$days'
        '${change == null ? '' : ', a clear change'}';
  }
}

/// A tracker without an average.
sealed class _TrackerFigure extends Figure {
  _TrackerFigure(super._of, this.tracker);
  @override
  final Tracker tracker;
  @override
  String get id => TrackerTrend(tracker).id;
  @override
  String get name => nameInHistory(tracker);

  /// How many of these days you had the tracker on.
  int _knownIn(List<DailySummary> days) => _of._known(tracker, days);
  late final int _known = _knownIn(_counted);
}

/// A yes/no tracker: the days it was yes.
class YesFigure extends _TrackerFigure {
  YesFigure._(super._of, super.tracker);
  @override
  FigureShape get shape => FigureShape.dots;

  @override
  double? _value(DailySummary d) => TrackerTrend(tracker).valueOn(d);
  @override
  String _say(DailySummary d) => _value(d) == 1 ? 'yes' : 'no';
  @override
  String _shortOf(DailySummary d) => _value(d) == 1 ? 'Yes' : 'No';
  @override
  List<Dot> _dots(DailySummary d) => [_value(d) == 1 ? Dot.done : Dot.notDone];
  @override
  (double, double) _range() => (0, 1);

  /// A row of full bars would look like a lot of something.
  @override
  (double, double) _scaleOf() => (0, 2);

  List<DailySummary> _yes(List<DailySummary> of) => [
    for (final d in of)
      if (_value(d) == 1) d,
  ];

  @override
  (String, String?) get _big =>
      (countOf(_yes(_counted).length, 'day'), 'of $_known');

  @override
  String? get _days {
    final answers = _answers(_counted);
    if (answers < _known) return 'Answered $answers of $_known';
    final yes = _yes(_counted);
    return _of.period.kind == PeriodKind.week &&
            yes.isNotEmpty &&
            yes.length <= 4
        ? yes.map((d) => DateFormat('EEE').format(d.day.date)).join(', ')
        : null;
  }

  /// Someone who logs a no now and then may have forgotten the other days, so
  /// then the answers have to be about as many too. As in Trends.
  @override
  String? get _before {
    final saysNo = [..._counted, ..._then].any((d) => _value(d) == 0);
    return _isFair(_knownIn) && (!saysNo || _isFair(_answers))
        ? countOf(_yes(_then).length, 'day')
        : null;
  }
}

/// A tracker of words: how many you logged, and what you tagged them with.
class WordsFigure extends _TrackerFigure {
  WordsFigure._(super._of, super.tracker);

  @override
  double? _value(DailySummary d) => d.trackers[tracker.id]?.count.toDouble();
  @override
  String _say(DailySummary d) => '${_value(d)!.round()} logged';
  @override
  String _shortOf(DailySummary d) => shortNumber(_value(d)!);

  int _sum(List<DailySummary> of) =>
      of.fold(0, (sum, d) => sum + (_value(d) ?? 0).round());

  @override
  (String, String?) get _big => ('${_sum(_counted)}', 'logged');
  @override
  String get _days =>
      _onDays(_answers(_counted), _known, _counted.length, tracker);
  @override
  String? get _before => _isFair(_knownIn) ? '${_sum(_then)}' : null;

  /// The two tags used most. One that you used only once isn't there often, so
  /// it is named only when that goes for all of them.
  @override
  String? get _more {
    final counts = <String, int>{};
    for (final d in _counted) {
      for (final e in d.trackers[tracker.id]?.entries ?? const <Entry>[]) {
        for (final tag in e.tags.toSet()) {
          counts[tag] = (counts[tag] ?? 0) + 1;
        }
      }
    }
    final tags = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : a.compareTo(b);
      });
    final often = tags.where((t) => counts[t]! > 1).take(2);
    if (often.isNotEmpty) return 'Often: ${often.join(', ')}';
    return tags.isEmpty || tags.length > 2 ? null : 'Tags: ${tags.join(', ')}';
  }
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
  double? _value(DailySummary d) => _metric.valueOn(d);
  @override
  String _say(DailySummary d) => _metric.format(_value(d)!);
  @override
  String _shortOf(DailySummary d) => shortMinutes(_value(d)!);

  String _sum(List<DailySummary> of) =>
      _metric.format(of.fold(0.0, (sum, d) => sum + (_value(d) ?? 0)));
  int _worn(List<DailySummary> of) => of.where((d) => wasWorn(d.health)).length;

  @override
  (String, String?) get _big => (_sum(_counted), 'in all');
  @override
  String get _days {
    final (on, worn) = (_answers(_counted), _worn(_counted));
    return 'On $on of ${countOf(worn, 'day')}'
        '${worn < _counted.length ? ' worn' : ''}';
  }

  @override
  String? get _before => _isFair(_worn) ? _sum(_then) : null;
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

  /// With more doses a day than this, dots would be too small to count.
  static const _mostDots = 4;
  @override
  late final FigureShape shape =
      _of.days.every((d) => _due(d).length <= _mostDots)
      ? FigureShape.dots
      : FigureShape.bars;

  List<DueDose> _due(DailySummary d) => _of._doses[d.day] ?? const [];
  DoseCount _doses(Iterable<DailySummary> days) => DoseCount(days.expand(_due));

  /// How many doses of today still have time.
  int _later(DailySummary d) => _due(d).length - _doses([d]).total;

  @override
  double? _value(DailySummary d) {
    if (_due(d).isEmpty) return null;
    final c = _doses([d]);
    return c.total == 0 ? 0 : c.taken / c.total;
  }

  @override
  String _say(DailySummary d) {
    final (c, later) = (_doses([d]), _later(d));
    if (c.total == 0) return '$later due';
    return '${_taken(c)} taken${later == 0 ? '' : ', $later more due'}';
  }

  @override
  String? _shortOf(DailySummary d) {
    final c = _doses([d]);
    return c.total == 0 ? null : '${c.taken}/${c.total}';
  }

  @override
  List<Dot> _dots(DailySummary d) => [
    for (final dose in _due(d))
      switch (dose.state) {
        DoseState.taken => Dot.done,
        DoseState.upcoming => Dot.later,
        _ => Dot.notDone,
      },
  ];
  @override
  (double, double) _range() => (0, 1);
  @override
  (String, String)? get ends => null;

  String _taken(DoseCount c) => '${c.taken} of ${c.total}';

  @override
  (String, String?) get _big => (_taken(_doses(_counted)), 'taken');
  @override
  (String, String?) _bigToday(DailySummary d) {
    final c = _doses([d]);
    return c.total == 0
        ? ('${_later(d)}', 'due today')
        : (_taken(c), 'taken today');
  }

  @override
  List<String> _today(DailySummary d) {
    final (c, later) = (_doses([d]), _later(d));
    return [
      if (_hasFullDay && c.total > 0) 'Today so far: ${_taken(c)} taken',
      if (later > 0 && (_hasFullDay || c.total > 0))
        '$later ${c.total > 0 ? 'more ' : ''}due today',
    ];
  }

  @override
  String? get _days {
    final rest = [
      ?_kind('not marked', (c) => c.unanswered),
      ?_kind('skipped', (c) => c.skipped),
    ];
    return rest.isEmpty ? null : rest.join(', ');
  }

  /// "1 skipped on Fri". Only the wide card of a week has room for the days,
  /// and only for two of them.
  String? _kind(String name, int Function(DoseCount) of) {
    final days = _counted.where((d) => of(_doses([d])) > 0);
    if (days.isEmpty) return null;
    final names = _of.period.kind == PeriodKind.week && days.length <= 2
        ? days.map((d) => DateFormat('EEE').format(d.day.date)).join(' and ')
        : null;
    return '${of(_doses(_counted))} $name${names == null ? '' : ' on $names'}';
  }

  @override
  String get _before => _taken(_doses(_then));
}

/// Everything you logged, for the calendar.
class LoggedFigure extends Figure {
  LoggedFigure._(super._of);
  @override
  String get id => 'logged';
  @override
  String get name => 'Everything you logged';
  @override
  double? _value(DailySummary d) =>
      d.loggedAnything ? PeriodSummary._logged(d).toDouble() : null;
  @override
  String _say(DailySummary d) =>
      '${countOf(PeriodSummary._logged(d), 'thing')} logged';
  @override
  String _shortOf(DailySummary d) => shortNumber(_value(d)!);
  @override
  (String, String?) get _big => (
    '${_of._things}',
    '${_of._things == 1 ? 'thing' : 'things'} logged on '
        '${countOf(_of._daysLogged, 'day')}',
  );
  @override
  String? get _days => null;
  @override
  String? get _before => null;
}

extension on PeriodSummary {
  /// How many of [days] you had the tracker on.
  int _known(Tracker t, List<DailySummary> days) {
    final known = knownDays(Habit.logged(t.id), _all, [t]);
    return days.where((d) => known(d.day)).length;
  }
}

/// "On 4 of 7 days". The days before you had a tracker aren't among the
/// [known] ones, and then it says why there are fewer than [all]. Neither are
/// those after you deleted it, which its name says already.
String _onDays(int n, int known, int all, Tracker t) =>
    'On $n of ${countOf(known, 'day')}'
    '${known < all && !t.hidden ? ' since you added it' : ''}';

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
