import 'dart:convert';
import 'dart:math';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'health.dart';
import 'metrics.dart';
import 'noise.dart';
import 'summary.dart';
import 'tracker_type.dart';

// Which night belongs to which day?
//
// A habit on day D is compared with the night you wake up from on D+1, and
// with that morning's heart numbers. The two clocks fit together:
//
// * Day D runs from 04:00 on D to 04:00 on D+1. A coffee at 00:30 on D+1 still
//   counts towards D, and it comes before the sleep you wake from on D+1.
// * The night you wake up from on D itself was over before most of D began. It
//   can't be an effect of what you did on D, so it is never used for D.
// * The current day has no such night yet, so the last habit day is yesterday.
//
// With night shifts this can skip a sleep: after a drink at 05:30, the sleep
// from 08:00 to 15:00 ends on D itself. A daily summary knows only the day you
// woke up, so the screen states the rule in place of guessing.
//
// Which nights are compared with which?
//
// Many habits start at some point, or belong to weekends. Your numbers also
// drift over months and differ at weekends, without any help from the habit.
// So a night is only compared with nights from the same two weeks, and weekday
// nights only with weekday nights. Each such set gives one gap. Together they
// are averaged, and a set counts for more when it has more nights on both
// sides. A set with nights on one side only says nothing, and is left out.

/// What to look for in a day. The [code] is stored in the database and in
/// backups, so never change an existing one.
enum HabitKind {
  /// Logged at all: an amount or words.
  logged('logged'),

  /// A yes/no tracker answered with yes.
  yes('yes'),

  /// An amount that reached a number over the day.
  atLeast('at_least'),

  /// A rating tracker whose average that day reached a number.
  rated('rated'),

  /// Logged at or after a time of day.
  after('after'),

  /// Any entry with a tag.
  tag('tag');

  const HabitKind(this.code);
  final String code;
}

/// Writes a time, given in minutes after midnight.
typedef ClockFormat = String Function(int minuteOfClock);

String clock24(int m) =>
    '${'${m ~/ 60}'.padLeft(2, '0')}:${'${m % 60}'.padLeft(2, '0')}';

/// Something you do on some days and not on others.
class Habit {
  const Habit.logged(String this.trackerId)
    : kind = HabitKind.logged,
      number = null,
      tag = null;
  const Habit.yes(String this.trackerId)
    : kind = HabitKind.yes,
      number = null,
      tag = null;
  const Habit.atLeast(String this.trackerId, double this.number)
    : kind = HabitKind.atLeast,
      tag = null;

  const Habit.rated(String this.trackerId, double this.number)
    : kind = HabitKind.rated,
      tag = null;

  /// [clockMinute] is minutes after midnight, as on the clock: 15:00 is 900.
  Habit.after(String this.trackerId, int clockMinute)
    : kind = HabitKind.after,
      number = clockMinute.toDouble(),
      tag = null;
  const Habit.tag(String this.tag)
    : kind = HabitKind.tag,
      number = null,
      trackerId = null;

  final HabitKind kind;
  final String? trackerId;

  /// The amount, or the minutes after midnight.
  final double? number;
  final String? tag;

  /// True or false when the day tells, or null when it doesn't.
  ///
  /// "Not logged" is not "no". A yes/no or rating tracker needs an answer, but
  /// see [neverSaysNo]. For the others, a day counts as "without" only if you
  /// logged something else that day, so that a day without the app is never
  /// taken for a good day.
  bool? happenedOn(DailySummary day) {
    final s = day.trackers[trackerId];
    final silent = day.loggedAnything ? false : null;
    return switch (kind) {
      HabitKind.yes => s?.anyYes,
      HabitKind.logged => s == null ? silent : true,
      HabitKind.atLeast => s == null ? silent : s.total >= number! - _margin,
      HabitKind.rated => s == null ? null : s.average! >= number! - _margin,
      HabitKind.after => s == null ? silent : s.entries.any(_isLate),
      HabitKind.tag => day.tags.contains(tag) ? true : silent,
    };
  }

  // A tiny margin, because 0.1 + 0.2 is not quite 0.3 to a computer.
  static const _margin = 1e-6;

  /// Compares along the 04:00 day, so that 00:30 counts as after 15:00.
  bool _isLate(Entry e) =>
      minuteOfDay(e) >= (number! - dayStartHour * 60) % (24 * 60);

  Map<String, Object?> toJson() => {
    'kind': kind.code,
    'tracker': trackerId,
    'number': number,
    'tag': tag,
  };

  /// Null when the text makes no sense, or its tracker is gone or can't be
  /// used this way.
  static Habit? parse(Object? json, List<Tracker> trackers) {
    if (json is! Map) return null;
    final tracker = trackers.where((t) => t.id == json['tracker']).firstOrNull;
    final (number, tag, type) = (json['number'], json['tag'], tracker?.type);
    final kind = HabitKind.values
        .where((k) => k.code == json['kind'])
        .firstOrNull;
    if (kind == HabitKind.tag) {
      return tag is String && tag.isNotEmpty ? Habit.tag(tag) : null;
    }
    if (kind == null || type == null || !kindsFor(type).contains(kind)) {
      return null;
    }
    final amount = number is num && number.isFinite ? number.toDouble() : null;
    return switch (kind) {
      HabitKind.logged => Habit.logged(tracker!.id),
      HabitKind.yes => Habit.yes(tracker!.id),
      HabitKind.atLeast when amount != null && amount > 0 => Habit.atLeast(
        tracker!.id,
        amount,
      ),
      HabitKind.rated when amount != null && amount > 1 && amount <= 5 =>
        Habit.rated(tracker!.id, amount),
      HabitKind.after when amount != null && amount >= 0 && amount < 24 * 60 =>
        Habit.after(tracker!.id, amount.toInt()),
      _ => null,
    };
  }

  /// What can be asked about a kind of tracker, the usual question first.
  static List<HabitKind> kindsFor(TrackerType type) => switch (type) {
    TrackerType.amount => const [
      HabitKind.logged,
      HabitKind.atLeast,
      HabitKind.after,
    ],
    TrackerType.words => const [HabitKind.logged, HabitKind.after],
    TrackerType.yesNo => const [HabitKind.yes],
    TrackerType.rating => const [HabitKind.rated],
  };

  /// Names for the days with and the days without it.
  (String, String) names(List<Tracker> trackers, ClockFormat clock) {
    final t = trackers.where((t) => t.id == trackerId).firstOrNull;
    final name = t?.name ?? '';
    final amount = formatAmount(number ?? 0, t?.unit);
    return switch (kind) {
      HabitKind.logged => (name, 'No ${lowerFirst(name)}'),
      HabitKind.yes => ('$name: yes', '$name: no'),
      HabitKind.atLeast ||
      HabitKind.rated => ('$name, $amount or more', '$name, under $amount'),
      HabitKind.after => (
        '$name after ${clock(number!.toInt())}',
        'No ${lowerFirst(name)} after ${clock(number!.toInt())}',
      ),
      HabitKind.tag => ('Tagged “$tag”', 'Not tagged “$tag”'),
    };
  }
}

/// The numbers a habit can be compared with: the night after it, and the
/// morning's heart numbers. Totals that grow during the next day are left out,
/// as they say more about that day than about the night.
const linkOutcomes = [
  DayMetric.asleepMinutes,
  DayMetric.deepMinutes,
  DayMetric.remMinutes,
  DayMetric.awakeMinutes,
  DayMetric.restingHeartRate,
  DayMetric.variability,
  DayMetric.breathing,
];

enum LinkState {
  tooEarly,

  /// The days with and without it are too different in other ways.
  notComparable,
  noClearGap,
  clear,
}

/// The days with a habit, or those without it.
class LinkSide {
  LinkSide._(this.name, this.values, this.count, this.average);

  final String name;

  /// The number after each of these days, in order.
  final List<double> values;

  /// How many of them are in the [average]. As soon as there are enough days
  /// to compare, only those with a match on the other side are.
  final int count;

  /// Null when there is no fair number to show.
  final double? average;
}

typedef _Night = ({int day, double value, bool happened, bool weekend});

/// Nights after days with a habit, next to nights after days without it.
class LinkResult {
  LinkResult._(
    this.habit,
    this.outcome,
    this.withHabit,
    this.withoutHabit,
    this.state, {
    required this.silenceIsNo,
    this._whyNot,
  });

  factory LinkResult._of(
    Habit habit,
    (String, String) names,
    DayMetric outcome,
    List<_Night> nights, {
    required bool silenceIsNo,
  }) {
    List<double> values(bool happened) => [
      for (final n in nights)
        if (n.happened == happened) n.value,
    ];
    final (yes, no) = (Group(values(true)), Group(values(false)));
    LinkResult result(LinkState state, _Matched? m) => LinkResult._(
      habit,
      outcome,
      LinkSide._(
        names.$1,
        yes.values,
        m?.countWith ?? yes.count,
        m == null ? yes.average : m.averageWith,
      ),
      LinkSide._(
        names.$2,
        no.values,
        m?.countWithout ?? no.count,
        m == null ? no.average : m.averageWithout,
      ),
      state,
      silenceIsNo: silenceIsNo,
    );
    if (yes.count < needed || no.count < needed) {
      return result(LinkState.tooEarly, null);
    }
    final matched = _Matched(nights, (n) => (_stretch(n), n.weekend));
    if (matched.strength < _strengthNeeded) {
      return LinkResult._(
        habit,
        outcome,
        LinkSide._(names.$1, yes.values, yes.count, null),
        LinkSide._(names.$2, no.values, no.count, null),
        LinkState.notComparable,
        silenceIsNo: silenceIsNo,
        whyNot: _explainMismatch(nights),
      );
    }
    final gap = shownGap(outcome, matched.averageWithout, matched.averageWith);
    return result(
      gap != 0 && matched.gap.isBeyond(errorsNeeded)
          ? LinkState.clear
          : LinkState.noClearGap,
      matched,
    );
  }

  /// Days each side needs before the app says anything about a gap.
  static const needed = 10;

  /// How far back it looks.
  static const nights = 90;

  /// How long a stretch is, inside which nights are compared.
  static const stretch = 14;

  /// How many times its expected error a gap must be. A little less than for
  /// trends, because matching the nights already takes away what misleads
  /// most. In made-up days without any link, one to three in a hundred
  /// comparisons still show one (test/false_claims_test.dart).
  static const errorsNeeded = 2.5;

  /// Eight matched nights on each side, or more of one and fewer of the other.
  static const _strengthNeeded = 4.0;

  static int _stretch(_Night n) => (nights - 1 - n.day) ~/ stretch;

  static String _explainMismatch(List<_Night> nights) {
    if (_Matched(nights, (n) => n.weekend).strength >= _strengthNeeded) {
      return 'The days with it and the days without it are mostly in '
          'different weeks. So this can’t tell the habit from anything else '
          'that changed over that time.';
    }
    double share(bool weekend) {
      final some = nights.where((n) => n.weekend == weekend);
      return some.isEmpty
          ? 0
          : some.where((n) => n.happened).length / some.length;
    }

    return share(true) > share(false)
        ? 'This was mostly at weekends, so the app can’t tell the habit and '
              'the weekend apart.'
        : 'This was mostly on weekdays, so the app can’t tell the habit and '
              'the working week apart.';
  }

  final Habit habit;
  final DayMetric outcome;
  final LinkSide withHabit;
  final LinkSide withoutHabit;

  /// Whether a day without an answer counts as a no, see [neverSaysNo].
  final bool silenceIsNo;
  final LinkState state;
  final String? _whyNot;

  String get withName => withHabit.name;
  String get withoutName => withoutHabit.name;

  int get stillNeededWith => max(0, needed - withHabit.values.length);
  int get stillNeededWithout => max(0, needed - withoutHabit.values.length);

  /// Whether nearly all days have the habit. At this pace there will never be
  /// enough days without it, as only the last [nights] count.
  bool get isNearlyAlways {
    final (yes, no) = (withHabit.values.length, withoutHabit.values.length);
    return yes >= needed && no * nights < needed * (yes + no);
  }

  /// Whether there are two averages that may be put side by side.
  bool get isCompared =>
      state == LinkState.clear || state == LinkState.noClearGap;

  String get headline => switch (state) {
    LinkState.tooEarly when isNearlyAlways => 'Too few days without it',
    LinkState.tooEarly => 'Too early to say',
    LinkState.notComparable => 'Can’t be compared fairly',
    LinkState.noClearGap => 'No clear difference',
    LinkState.clear => switch (outcome) {
      DayMetric.asleepMinutes || DayMetric.awakeMinutes =>
        'You ${outcome == DayMetric.asleepMinutes ? 'slept' : 'were awake'} '
            '${formatGap(outcome, _gap)} '
            '${_gap > 0 ? 'longer' : 'less'} the night after',
      _ => '${healthLabel(outcome)} was $difference the $_when after',
    },
  };

  String get _when => switch (outcome) {
    DayMetric.restingHeartRate || DayMetric.variability => 'day',
    _ => 'night',
  };

  /// From the two averages on screen, so that all three agree.
  double get _gap =>
      shownGap(outcome, withoutHabit.average!, withHabit.average!);

  /// How the days with it differ, such as "3 bpm lower". Null when nothing is
  /// compared, or when both averages look the same.
  String? get difference => isCompared
      ? describeGap(outcome, withoutHabit.average!, withHabit.average!)
      : null;

  String get detail => silenceIsNo ? '$_judgement $_silence' : _judgement;

  /// The name of a tag has its own quotes.
  String _more(int count, String name) => habit.kind == HabitKind.tag
      ? '$count more ${lowerFirst(name)}'
      : '$count more for “$name”';

  static const _silence =
      'You never answer no. So each day on which you logged something '
      'else, but no yes, counts as a no. Days with nothing else are left out.';

  String get _judgement => switch (state) {
    LinkState.tooEarly when isNearlyAlways =>
      'This was so on ${withHabit.values.length} of '
          '${withHabit.values.length + withoutHabit.values.length} days. A '
          'fair comparison needs $needed days without it.',
    LinkState.tooEarly =>
      'A fair comparison needs $needed days on each side. Still needed: '
          '${[if (stillNeededWith > 0) _more(stillNeededWith, withName), if (stillNeededWithout > 0) _more(stillNeededWithout, withoutName)].join(', and ')}.',
    LinkState.notComparable => _whyNot!,
    LinkState.noClearGap when _gap == 0 =>
      'Both averages are the same on these days.',
    LinkState.noClearGap =>
      'The averages are ${formatGap(outcome, _gap)} apart. That is within '
          'your usual ups and downs from day to day.',
    LinkState.clear =>
      'The gap is bigger than your usual ups and downs. Something else that '
          'differed on those days could still be behind it.',
  };

  static const caution = 'A link, not proof';

  /// The whole rule in one sentence.
  static const rule =
      'Each night is compared only with nights from the same two weeks, '
      'weekdays with weekdays and weekends with weekends.';
}

/// Nights in sets that are alike apart from the habit. [setOf] names the set.
class _Matched {
  _Matched(List<_Night> nights, Object Function(_Night) setOf) {
    final sets = <Object, List<_Night>>{};
    for (final n in nights) {
      (sets[setOf(n)] ??= []).add(n);
    }
    var (sumWith, sumWithout) = (0.0, 0.0);
    final shares = <_Night, double>{};
    for (final set in sets.values) {
      final yes = [
        for (final n in set)
          if (n.happened) n,
      ];
      final no = [
        for (final n in set)
          if (!n.happened) n,
      ];
      if (yes.isEmpty || no.isEmpty) continue;
      // Ten against ten tells much, nineteen against one hardly anything.
      final weight = yes.length * no.length / set.length;
      strength += weight;
      countWith += yes.length;
      countWithout += no.length;
      for (final n in yes) {
        shares[n] = weight / yes.length;
        sumWith += n.value * weight / yes.length;
      }
      for (final n in no) {
        shares[n] = -weight / no.length;
        sumWithout += n.value * weight / no.length;
      }
    }
    averageWith = sumWith / strength;
    averageWithout = sumWithout / strength;
    // Nights without a match don't move the gap, but they do tell how much
    // nights vary.
    gap = Gap.of([
      for (final n in nights)
        (
          day: n.day,
          value: n.value,
          weight: (shares[n] ?? 0) / strength,
          group: (n.happened ? 1 : 0) + (n.weekend ? 2 : 0),
        ),
    ]);
  }

  double strength = 0;
  int countWith = 0;
  int countWithout = 0;

  /// These mean nothing while [strength] is 0.
  late final double averageWith;
  late final double averageWithout;
  late final Gap gap;
}

/// Compares the nights after days with [habit] to the nights after days
/// without it. [days] must be in order without holes, and end on the current
/// day.
LinkResult findLink(
  Habit habit,
  DayMetric outcome,
  List<DailySummary> days,
  List<Tracker> trackers, {
  ClockFormat clock = clock24,
}) {
  final known = knownDays(habit, days, trackers);
  final silenceIsNo = neverSaysNo(habit, days);
  final nights = <_Night>[];
  final first = days.length - LinkResult.nights;
  for (var i = first < 1 ? 1 : first; i < days.length; i++) {
    final evening = days[i - 1];
    final value = days[i].health[outcome];
    if (value == null || !known(evening.day)) continue;
    // Days with a yes and nothing else are left out as well. You may log little
    // on a bad day, and then such days would be found on one side only.
    final happened = silenceIsNo
        ? evening.trackers.keys.any((id) => id != habit.trackerId)
              ? evening.trackers.containsKey(habit.trackerId)
              : null
        : habit.happenedOn(evening);
    if (happened == null) continue;
    nights.add((
      // Stretches are counted back from the current day.
      day: LinkResult.nights - days.length + i,
      value: value,
      happened: happened,
      // The night before a free morning.
      weekend: days[i].day.date.weekday >= DateTime.saturday,
    ));
  }
  return LinkResult._of(
    habit,
    habit.names(trackers, clock),
    outcome,
    nights,
    silenceIsNo: silenceIsNo,
  );
}

/// Whether you answer a yes/no tracker with yes only, as is natural for a
/// headache. Then a day on which you logged only other things counts as a no, as
/// it does for coffee. A single no in [days] means that you do say no, and
/// that a day without an answer can be either.
bool neverSaysNo(Habit habit, List<DailySummary> days) =>
    habit.kind == HabitKind.yes &&
    !days.any(
      (d) =>
          d.trackers[habit.trackerId]?.entries.any((e) => e.number == 0) ??
          false,
    );

/// The question to start with about a tracker.
///
/// Whether you had coffee tells nothing about someone who has it every day. So
/// it then asks about a time or an amount. Only the number of days on each side
/// decides that, and never which question shows a difference.
Habit startingHabit(
  Tracker t,
  DayMetric outcome,
  List<DailySummary> days,
  List<Tracker> trackers,
) {
  final usual = switch (t.type) {
    TrackerType.yesNo => Habit.yes(t.id),
    TrackerType.rating => Habit.rated(t.id, 4),
    _ => Habit.logged(t.id),
  };
  return findLink(usual, outcome, days, trackers).isNearlyAlways
      ? narrowerHabits(t, outcome, days, trackers).firstOrNull ?? usual
      : usual;
}

/// Where a time starts from, before you choose another one.
const usualHabitMinute = 15 * 60;

/// Questions about a time or an amount that have enough days on both sides, a
/// time first.
List<Habit> narrowerHabits(
  Tracker t,
  DayMetric outcome,
  List<DailySummary> days,
  List<Tracker> trackers,
) => [
  for (final h in [
    Habit.after(t.id, usualHabitMinute),
    Habit.atLeast(t.id, usualAmount(t, days)),
  ])
    if (Habit.kindsFor(t.type).contains(h.kind) &&
        findLink(h, outcome, days, trackers).state != LinkState.tooEarly)
      h,
];

/// A sensible amount to start from: your goal, or an ordinary day.
double usualAmount(Tracker t, List<DailySummary> days) {
  if (t.goalValue case final goal? when goal > 0) return goal;
  final totals = [
    for (final d in days)
      if (d.trackers[t.id] case final s?) s.total,
  ]..sort();
  return totals.isEmpty ? 1 : totals[totals.length ~/ 2];
}

/// Before you had a tracker or used a tag, and after you hid the tracker, its
/// absence says nothing. Those days are neither "with" nor "without".
bool Function(LocalDay) knownDays(
  Habit habit,
  List<DailySummary> days,
  List<Tracker> trackers,
) {
  final used = [
    for (final d in days)
      if (habit.kind == HabitKind.tag
          ? d.tags.contains(habit.tag)
          : d.trackers.containsKey(habit.trackerId))
        d.day,
  ];
  if (used.isEmpty) return (_) => false;
  final t = trackers.where((t) => t.id == habit.trackerId).firstOrNull;
  var start = used.first;
  if (t != null) {
    final made = Moment.fromLocal(t.createdAt.toLocal()).day;
    if (made.compareTo(start) < 0) start = made;
  }
  final end = t != null && t.hidden ? used.last : null;
  return (day) =>
      day.compareTo(start) >= 0 && (end == null || day.compareTo(end) <= 0);
}

/// What you chose to compare. Kept as a preference, so it is still there next
/// time and in a backup.
class LinkChoice {
  const LinkChoice({this.habit, this.outcome = DayMetric.asleepMinutes});

  static const key = 'link_choice';

  final Habit? habit;
  final DayMetric outcome;

  /// Falls back to an empty choice for anything it can't use.
  factory LinkChoice.decode(String? text, List<Tracker> trackers) {
    Object? json;
    try {
      json = jsonDecode(text ?? '');
    } on FormatException {
      return const LinkChoice();
    }
    if (json is! Map) return const LinkChoice();
    final code = json['outcome'];
    return LinkChoice(
      habit: Habit.parse(json['habit'], trackers),
      outcome: linkOutcomes.firstWhere(
        (m) => m.code == code,
        orElse: () => DayMetric.asleepMinutes,
      ),
    );
  }

  String encode() =>
      jsonEncode({'habit': habit?.toJson(), 'outcome': outcome.code});
}
