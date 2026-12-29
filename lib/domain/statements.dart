import 'dart:math';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'explain.dart';
import 'health.dart';
import 'links.dart';
import 'metrics.dart';
import 'noise.dart';
import 'summary.dart';
import 'tracker_type.dart';
import 'trends.dart';

/// Something Explain can talk about: a daily number, a tracker or a tag.
sealed class Subject {
  const Subject();
  String get id;

  /// Where it stands by itself, as on a button.
  String get name;
}

class HealthSubject extends Subject {
  const HealthSubject(this.metric);
  final DayMetric metric;
  @override
  String get id => 'health:${metric.code}';
  @override
  String get name => healthLabel(metric);
}

class TrackerSubject extends Subject {
  const TrackerSubject(this.tracker);
  final Tracker tracker;
  @override
  String get id => 'tracker:${tracker.id}';
  @override
  String get name => tracker.name;
}

class TagSubject extends Subject {
  const TagSubject(this.tag);
  final String tag;
  @override
  String get id => 'tag:$tag';
  @override
  String get name => tag;
}

/// Measured while you sleep, so it belongs to a night.
bool isNightly(DayMetric m) => const {
  DayMetric.asleepMinutes,
  DayMetric.inBedMinutes,
  DayMetric.deepMinutes,
  DayMetric.remMinutes,
  DayMetric.lightMinutes,
  DayMetric.awakeMinutes,
  DayMetric.variability,
  DayMetric.breathing,
  DayMetric.skinTemperature,
}.contains(m);

/// Writes the sentences.
///
/// They say what was recorded, and nothing about causes, health or what to do.
/// "Higher" or "lower" needs [Trend.needed] days on both sides, and a gap that
/// passes the same test as on Trends. A day without a reading is left out of
/// every average, and never counted as 0.
class StatementBook {
  /// [days] must be in order without holes, and end on the current day. They must
  /// reach back at least 91 days.
  StatementBook(this.days, List<Tracker> trackers)
    : trackers = [
        for (final t in trackers)
          if (!t.hidden) t,
      ],
      _allTrackers = trackers;

  final List<DailySummary> days;

  /// Those that aren't deleted.
  final List<Tracker> trackers;
  final List<Tracker> _allTrackers;

  LocalDay get today => days.last.day;
  DailySummary? _on(LocalDay day) {
    final i = days.length - 1 - today.daysSince(day);
    return i < 0 || i >= days.length ? null : days[i];
  }

  /// Everything with something in the last 28 days or today, the most asked
  /// for first.
  late final List<Subject> withData = [
    for (final m in _byImportance)
      if (_recent.any((d) => d.health.containsKey(m))) HealthSubject(m),
    for (final t in trackers)
      if (_recent.any((d) => d.trackers.containsKey(t.id))) TrackerSubject(t),
  ];
  late final _recent = days.sublist(days.length - 29);

  static const _byImportance = [
    DayMetric.asleepMinutes,
    DayMetric.restingHeartRate,
    DayMetric.variability,
    DayMetric.steps,
    DayMetric.exerciseMinutes,
    DayMetric.breathing,
    DayMetric.weight,
    DayMetric.deepMinutes,
    DayMetric.remMinutes,
    DayMetric.lightMinutes,
    DayMetric.awakeMinutes,
    DayMetric.inBedMinutes,
    DayMetric.averageHeartRate,
    DayMetric.distance,
    DayMetric.floors,
    DayMetric.calories,
    DayMetric.skinTemperature,
    DayMetric.vo2max,
    DayMetric.bodyFat,
  ];

  // One day ------------------------------------------------------------------

  /// What was recorded on [day], or that nothing was. Null for a day that this
  /// book doesn't know.
  Statement? onDay(Subject s, LocalDay day) {
    final d = _on(day);
    return d == null
        ? null
        : switch (s) {
            HealthSubject(:final metric) => healthOnDay(
              metric,
              d.health[metric],
              day,
              today,
            ),
            TrackerSubject() => _day(
              s.id,
              day,
              when: _when(day, today),
              did: _trackerDid(s.tracker, d.trackers[s.tracker.id]),
              missing: 'Nothing is logged for “${s.name}”',
            ),
            TagSubject(:final tag) => _day(
              s.id,
              day,
              when: _when(day, today),
              did: d.tags.contains(tag) ? 'you used the tag “$tag”' : null,
              missing: 'Nothing is tagged “$tag”',
            ),
          };
  }

  static Statement healthOnDay(
    DayMetric m,
    double? value,
    LocalDay day,
    LocalDay today,
  ) => _day(
    HealthSubject(m).id,
    day,
    when: switch (today.daysSince(day)) {
      0 when isNightly(m) => 'last night',
      _ when isNightly(m) => 'in the night to ${fullDate(day, today)}',
      0 when growsUntilMidnight(m) => 'so far today',
      _ => _when(day, today),
    },
    did: value == null ? null : _did(m, value),
    missing: 'Nothing is recorded for your ${healthNoun(m)}',
    dates: [
      if (isNightly(m)) ...[
        if (day == today)
          (label: 'Last night', value: 'The night to ${fullDate(day, today)}'),
        _nights,
      ] else if (day == today && growsUntilMidnight(m))
        (
          label: 'So far today',
          value: 'Only what had been read from your Fitbit by then',
        ),
    ],
  );

  static const _nights = (
    label: 'Nights',
    value: 'Each counts for the day you woke up',
  );

  static String _when(LocalDay day, LocalDay today) =>
      switch (today.daysSince(day)) {
        0 => 'today',
        1 => 'yesterday',
        _ => 'on ${fullDate(day, today)}',
      };

  static Statement _day(
    String subject,
    LocalDay day, {
    required String when,
    required String? did,
    required String missing,
    List<ExplainFact> dates = const [],
  }) => Statement(
    subject: subject,
    period: '$day',
    text: did == null ? '$missing $when.' : '${capital(when)} $did.',
    isMissing: did == null,
    dates: [
      if (when == 'yesterday') (label: 'Yesterday', value: fullDate(day, day)),
      ...dates,
    ],
  );

  static String? _trackerDid(Tracker t, DaySummary? s) => s == null
      ? null
      : switch (t.type) {
          TrackerType.amount =>
            'you logged ${formatAmount(s.total, t.unit)} for “${t.name}”',
          TrackerType.rating =>
            'your rating for “${t.name}” was '
                '${TrackerTrend(t).format(s.average!)}',
          TrackerType.yesNo =>
            'your answer for “${t.name}” was ${s.anyYes! ? 'yes' : 'no'}',
          TrackerType.words =>
            'you logged “${t.name}” ${countOf(s.count, 'time')}',
        };

  // Two stretches of days ------------------------------------------------------

  /// The last 7 full days next to the 21 before for a [length] of 7, and next to
  /// the 7 before for 14. For 28 and 90, the start of that time next to its
  /// end, as on Trends.
  List<Statement> over(Subject s, int length) => switch (s) {
    HealthSubject(:final metric)
        when length > 14 && HealthTrend(metric).isReading =>
      [_reading(HealthTrend(metric), s.id, length)],
    TrackerSubject(:final tracker) when length > 14 && showsLatest(tracker) => [
      _reading(TrackerTrend(tracker), s.id, length),
    ],
    HealthSubject(:final metric) => [
      _averages(HealthTrend(metric), s.id, length),
      // How long workouts are doesn't tell how many there were.
      if (metric == DayMetric.exerciseMinutes &&
          days.any((d) => d.health.containsKey(metric)))
        _logged(s, length),
    ],
    TagSubject() => [_logged(s, length)],
    TrackerSubject(:final tracker) => switch (tracker.type) {
      TrackerType.yesNo => [_answers(s, length)],
      TrackerType.words => [_often(s, length)],
      TrackerType.rating => [_averages(TrackerTrend(tracker), s.id, length)],
      TrackerType.amount => [
        if (length <= 14) ?_total(tracker, s, 7),
        if (days.any((d) => d.trackers.containsKey(tracker.id)))
          _averages(TrackerTrend(tracker), s.id, length),
        _often(s, length),
      ],
    },
  };

  /// All of the last [length] days in one, compared with nothing.
  List<Statement> whole(Subject s, int length) {
    final trend = switch (s) {
      HealthSubject(:final metric) => HealthTrend(metric),
      TrackerSubject(:final tracker) when tracker.type != TrackerType.words =>
        TrackerTrend(tracker),
      _ => null,
    };
    final fullDays = length <= 14 || (trend?.growsDuringDay ?? true);
    final (first, last) = _whole(length, fullDays: fullDays);
    final when = 'in the last $length ${fullDays ? 'full ' : ''}days';
    Statement say(String part, String text, {bool missing = false}) =>
        Statement(
          subject: s.id,
          period: '$length days/$part',
          text: text,
          isMissing: missing,
          dates: [
            (label: capital(when.substring(7)), value: _dates(first, last)),
          ],
        );
    if (trend == null || trend.isYesNo) {
      final (on, what, days, nothing) = _yesDays(s);
      final all = Group(_values((first, last), on).map((d) => d.value));
      return [
        say(
          'days',
          all.count == 0
              ? '$nothing $when.'
              : '$what ${_part(all, days, when)}.',
          missing: all.count == 0,
        ),
      ];
    }
    final w = _Words(trend);
    final all = Group(
      _values((first, last), (i) => trend.valueOn(days[i])).map((d) => d.value),
    );
    if (all.count == 0) {
      return [say('average', '${w.nothing} $when.', missing: true)];
    }
    return [
      if (s case TrackerSubject(:final tracker)
          when tracker.type == TrackerType.amount)
        ?_total(tracker, s, length),
      say(
        'average',
        'On an average ${w.day} $when, ${w.did(all.average!)} '
            '(${w.count(all)}).',
      ),
    ];
  }

  /// The first and the last index of the last [length] days.
  (int, int) _whole(int length, {required bool fullDays}) {
    final end = days.length - (fullDays ? 2 : 1);
    return (end - length + 1, end);
  }

  Statement _often(TrackerSubject s, int length) => _logged(s, length);

  /// The first and the last index in [days] of both stretches.
  _Stretch _stretch(int length, {required bool fullDays}) {
    final (first, end) = _whole(length, fullDays: fullDays);
    if (length <= 14) {
      final before = length == 7 ? 21 : 7;
      final start = end - 6 - before;
      return (
        then: (start, end - 7),
        now: (end - 6, end),
        inNow: 'in the last 7 full days',
        inThen: 'in the $before days before',
        dates: [
          (label: 'Last 7 full days', value: _dates(end - 6, end)),
          (label: 'The $before days before', value: _dates(start, end - 7)),
        ],
      );
    }
    final part = length ~/ 14 > 4 ? 28 : length ~/ 14 * 7;
    final full = fullDays ? 'full ' : '';
    return (
      then: (first, first + part - 1),
      now: (end - part + 1, end),
      inNow: 'in the last $part ${full}days',
      inThen: 'in the first $part of the last $length ${full}days',
      dates: [
        (label: 'Last $length ${full}days', value: _dates(first, end)),
        (label: 'Last $part ${full}days', value: _dates(end - part + 1, end)),
      ],
    );
  }

  String _dates(int first, int last) =>
      '${fullDate(days[first].day, today)} to ${fullDate(days[last].day, today)}';

  static Iterable<DayValue> _values(
    (int, int) range,
    double? Function(int) valueOn,
  ) sync* {
    for (var i = range.$1; i <= range.$2; i++) {
      if (valueOn(i) case final v?) yield (day: i, value: v);
    }
  }

  Statement _averages(TrendMetric m, String subject, int length) {
    // A week is always made of full days, also for nights.
    final s = _stretch(length, fullDays: length <= 14 || m.growsDuringDay);
    double? on(int i) => m.valueOn(days[i]);
    final c = Comparison(_values(s.then, on), _values(s.now, on));
    final (now, then) = (c.after, c.before);
    final health = m is HealthTrend ? m.metric : null;
    final w = _Words(m);
    Statement say(String text, Change change, {bool missing = false}) =>
        Statement(
          subject: subject,
          period: _period(length),
          text: text,
          name: health == DayMetric.exerciseMinutes
              ? '${m.label}, how long'
              : m.label,
          change: change,
          isMissing: missing,
          dates: [...s.dates, if (health != null && isNightly(health)) _nights],
        );

    if (now.count == 0 && then.count == 0) {
      return say(
        '${w.nothing} ${s.inNow} or ${s.inThen}.',
        Change.tooEarly,
        missing: true,
      );
    }
    if (now.count == 0) {
      return say(
        '${w.nothing} ${s.inNow}. On an average ${w.day} ${s.inThen}, '
        '${w.did(then.average!)} (${w.count(then)}).',
        Change.tooEarly,
      );
    }
    final (a, b) = (then.average, now.average!);
    final first =
        'On an average ${w.day} ${s.inNow}, ${w.did(b, a)} (${w.count(now)}).';
    if (a == null) {
      return say(
        '$first ${w.nothing} ${s.inThen}, so there is nothing to compare it '
        'with.',
        Change.tooEarly,
      );
    }
    final gap = m.describeChange(a, b);
    final change = _judge(c, gap != null, b > a);
    return say(
      '$first ${capital(s.inThen)}, it was ${m.format(a, b)} '
      '(${w.count(then)}). '
      '${switch (change) {
        Change.tooEarly => _tooEarly,
        Change.same => gap == null ? 'That is about the same.' : _aboutSame,
        _ => 'That is $gap now, $_bigger',
      }}',
      change,
    );
  }

  /// From the first reading to the last, such as your weight, in the words of
  /// Trends.
  Statement _reading(TrendMetric m, String subject, int length) {
    final t = Trend.of(m, days, length: length);
    final isMissing = t.all.count == 0;
    final (first, last) = _whole(length, fullDays: false);
    return Statement(
      subject: subject,
      period: _period(length),
      text: isMissing
          ? '${_Words(m).nothing} in the last $length days.'
          : '${t.headline}. ${t.detail}',
      name: m.label,
      change: !t.hasAverages || t.readingDoubtful
          ? Change.tooEarly
          : _judge(
              t.comparison,
              t.averageChanged,
              t.comparison.after.average! > t.comparison.before.average!,
            ),
      isMissing: isMissing,
      dates: [(label: 'Last $length days', value: _dates(first, last))],
    );
  }

  static const _tooEarly =
      'It is too early to compare the two, as each needs ${Trend.needed} days.';
  static const _aboutSame =
      'That gap is within your usual ups and downs, so it counts as about the '
      'same.';
  static const _bigger = 'a bigger gap than your usual ups and downs.';

  /// The test that Trends uses.
  static Change _judge(Comparison c, bool looksDifferent, bool isMore) =>
      c.before.count < Trend.needed || c.after.count < Trend.needed
      ? Change.tooEarly
      : !looksDifferent || !c.isClear(atLeast: Trend.needed)
      ? Change.same
      : isMore
      ? Change.up
      : Change.down;

  /// For something that you did or didn't on a day: 1 or 0 for each index in
  /// [days], what to call it, which days count, and what to say without any.
  (double? Function(int), String what, String days, String nothing) _yesDays(
    Subject s,
  ) {
    if (s case TrackerSubject(:final tracker)
        when tracker.type == TrackerType.yesNo) {
      return (
        (i) => TrackerTrend(tracker).valueOn(days[i]),
        'You answered yes for “${s.name}”',
        'days with an answer',
        'Nothing is logged for “${s.name}”',
      );
    }
    if (s case HealthSubject(:final metric)) {
      final did = didOn(HealthTrend(metric), days)!;
      return (
        (i) => did(days[i]),
        'You had a workout',
        'days',
        'Nothing is recorded for your ${healthNoun(metric)}',
      );
    }
    final (habit, what) = switch (s) {
      TagSubject(:final tag) => (Habit.tag(tag), 'used the tag “$tag”'),
      _ => (
        Habit.logged((s as TrackerSubject).tracker.id),
        'logged “${s.name}”',
      ),
    };
    // Days before you had it say nothing, and are left out.
    final known = knownDays(habit, days, _allTrackers);
    return (
      (i) => !known(days[i].day)
          ? null
          : (habit.tag == null
                ? days[i].trackers.containsKey(habit.trackerId)
                : days[i].tags.contains(habit.tag))
          ? 1
          : 0,
      'You $what',
      'days',
      'You haven’t $what',
    );
  }

  /// How many days have an entry or a tag.
  Statement _logged(Subject s, int length) {
    final st = _stretch(length, fullDays: true);
    final (on, what, days, nothing) = _yesDays(s);
    final (then, now) = (_values(st.then, on), _values(st.now, on));
    return _counts(
      Comparison(then, now),
      st,
      s,
      length,
      what: what,
      days: days,
      nothing: nothing,
      name: '${s.name}, how often',
      more:
          st.now.$2 - st.now.$1 + st.then.$2 - st.then.$1 + 2 ==
              then.length + now.length
          ? ''
          : s is HealthSubject
          ? ' Days without readings, or before your first workout, aren’t '
                'counted.'
          : ' Days before you first had it aren’t counted.',
    );
  }

  /// The rule of [YesNoComparison], as on Trends.
  Statement _answers(TrackerSubject s, int length) {
    final st = _stretch(length, fullDays: true);
    final (on, what, answers, nothing) = _yesDays(s);
    final did = didOn(TrackerTrend(s.tracker), days)!;
    Comparison compare(double? Function(int) on) =>
        Comparison(_values(st.then, on), _values(st.now, on));
    final c = YesNoComparison(
      answered: compare(on),
      all: compare((i) => did(days[i])),
    );
    // Without a single answer, there is nothing to count.
    final byDay =
        !c.saysNo && c.answered.before.count + c.answered.after.count > 0;
    return _counts(
      byDay ? c.all : c.answered,
      st,
      s,
      length,
      what: what,
      days: byDay ? 'days' : answers,
      nothing: nothing,
      name: s.name,
      isUnfair: c.isUnfair,
    );
  }

  /// "on 3 of 7 days in the last 7 full days".
  static String _part(Group g, String days, String when) {
    final yes = g.values.where((v) => v == 1).length;
    return 'on ${yes == 0 ? 'none' : yes} of ${g.count} '
        '${g.count == 1 ? days.replaceFirst('days', 'day') : days} $when';
  }

  /// Whether you did it, or didn't, on too few days to judge a single week.
  ///
  /// What happens on five days a month often comes in one go, like a trip, a
  /// cold or a period. It then fills most of one week, with none in the weeks
  /// before, although nothing changed. Over 28 days or more, those few days
  /// don't stand out as a clear change.
  static bool _isRare(Comparison c) {
    final all = [...c.before.values, ...c.after.values];
    final done = all.where((v) => v == 1).length;
    return min(done, all.length - done) <= 5;
  }

  Statement _counts(
    Comparison c,
    _Stretch s,
    Subject subject,
    int length, {
    required String what,
    required String days,
    required String nothing,
    required String name,
    String more = '',
    bool isUnfair = false,
  }) {
    final (now, then) = (c.after, c.before);
    String part(Group g, String when) => _part(g, days, when);
    final (a, b) = (then.average ?? 0, now.average ?? 0);
    final isDoubtful =
        c.isDoubtful(atLeast: Trend.needed) ||
        length <= 14 && _isRare(c) && c.isClear(atLeast: Trend.needed);
    final change = isUnfair || isDoubtful
        ? Change.tooEarly
        : _judge(c, (a * 100).round() != (b * 100).round(), b > a);
    final String text;
    if (now.count == 0 && then.count == 0) {
      text = '$nothing ${s.inNow} or ${s.inThen}.';
    } else if (now.count == 0) {
      text = '$nothing ${s.inNow}. $what ${part(then, s.inThen)}.$more';
    } else if (then.count == 0) {
      text =
          '$what ${part(now, s.inNow)}. There is nothing to compare it with '
          '${s.inThen}.$more';
    } else {
      final gap = switch (change) {
        _ when isUnfair =>
          'On the other days it could be either, so the two can’t be compared '
              'fairly.',
        _ when isDoubtful => Trend.doubt,
        Change.tooEarly => _tooEarly,
        Change.same => a == b ? 'That is about the same.' : _aboutSame,
        Change.up => 'That is more often now, $_bigger',
        Change.down => 'That is less often now, $_bigger',
      };
      text =
          '$what ${part(now, s.inNow)}, and ${part(then, s.inThen)}. $gap'
          '$more';
    }
    return Statement(
      subject: subject.id,
      period: '${_period(length)}/days',
      text: text,
      name: name,
      change: change,
      isMissing: now.count == 0 && then.count == 0,
      dates: s.dates,
    );
  }

  Statement? _total(Tracker t, Subject s, int length) {
    // Weights don't add up.
    if (showsLatest(t)) return null;
    final (first, last) = _whole(length, fullDays: true);
    final own = [for (var i = first; i <= last; i++) ?days[i].trackers[t.id]];
    if (own.isEmpty) return null;
    final sum = own.fold(0.0, (sum, d) => sum + d.total);
    return Statement(
      subject: s.id,
      period: '${_period(length)}/total',
      text:
          'You logged ${formatAmount(sum, t.unit)} in all for “${t.name}” in '
          'the last $length full days, on ${countOf(own.length, 'day')}.',
      dates: [(label: 'Last $length full days', value: _dates(first, last))],
    );
  }

  static String _period(int length) => length == 7 ? 'week' : '$length days';

  // Everything -----------------------------------------------------------------

  /// What clearly changed, and how much was looked at. Empty when nothing was
  /// recorded.
  ExplainTopic overview(String question, int length) {
    final all = [
      for (final s in withData)
        for (final x in over(s, length))
          if (x.change != null && !x.isMissing) x,
    ];
    if (all.isEmpty) return ExplainTopic(question: question, statements: []);
    List<Statement> which(Set<Change> c) => [
      for (final x in all)
        if (c.contains(x.change)) x,
    ];
    final clear = which(const {Change.up, Change.down});
    final (same, early) = (
      which(const {Change.same}),
      which(const {Change.tooEarly}),
    );
    final when = length <= 14
        ? 'In the last 7 full days, next to the ${length == 7 ? 21 : 7} days '
              'before'
        : 'At the end of the last $length days, next to the start';
    String names(List<Statement> of) => of.map((x) => x.name).join('; ');
    return ExplainTopic(
      question: question,
      statements: [
        Statement(
          subject: 'all',
          period: _period(length),
          text:
              '$when, ${switch ((clear.length, all.length)) {
                (0, 1) => 'the only comparison shows no',
                (1, 1) => 'the only comparison shows a',
                (0, final n) => 'none of $n comparisons shows a',
                (1, final n) => '1 of $n comparisons shows a',
                (final c, final n) => '$c of $n comparisons show a',
              }} clear change.'
              '${early.isEmpty ? '' : ' For ${early.length}, it is too early to say.'}',
        ),
        ...clear,
      ],
      facts: [
        if (clear.isEmpty) ...all.first.dates,
        if (same.isNotEmpty) (label: 'About the same', value: names(same)),
        if (early.isNotEmpty) (label: 'Too early to say', value: names(early)),
      ],
    );
  }

  /// Nothing at all on [day].
  Statement nothingOn(LocalDay day) => Statement(
    subject: 'all',
    period: '$day',
    text:
        'Nothing is recorded for '
        '${_when(day, today).replaceFirst(RegExp('^on '), '')}.',
    isMissing: true,
  );

  /// Your own words on [day], or null without any.
  Statement? wordsOn(Tracker t, LocalDay day) {
    final words = [
      for (final e in _on(day)?.trackers[t.id]?.entries ?? const <Entry>[])
        if (e.words?.trim() case final w? when w.isNotEmpty) '“$w”',
    ];
    if (words.isEmpty) return null;
    return Statement(
      subject: TrackerSubject(t).id,
      period: '$day/words',
      text:
          '${capital(_when(day, today))} you wrote for “${t.name}”: '
          '${words.join(', ').replaceAll('\n', ' ')}.',
    );
  }

  // Words ----------------------------------------------------------------------

  static String _did(DayMetric m, double v, [double? beside]) {
    final value = formatMetric(m, v, beside);
    return switch (m) {
      DayMetric.asleepMinutes => 'you slept $value',
      DayMetric.inBedMinutes => 'you were in bed for $value',
      DayMetric.awakeMinutes => 'you were awake for $value',
      DayMetric.deepMinutes ||
      DayMetric.remMinutes ||
      DayMetric.lightMinutes => 'you had $value of ${healthNoun(m)}',
      DayMetric.steps => 'you took $value ${value == '1' ? 'step' : 'steps'}',
      DayMetric.floors =>
        'you climbed $value ${value == '1' ? 'floor' : 'floors'}',
      DayMetric.distance => 'you covered $value',
      DayMetric.calories => 'you used $value',
      DayMetric.exerciseMinutes => 'you exercised for $value',
      DayMetric.averageHeartRate => 'your heart rate averaged $value',
      _ => 'your ${healthNoun(m)} was $value',
    };
  }
}

/// How a sentence about an average speaks of [m].
class _Words {
  _Words(this.m);
  final TrendMetric m;

  late final _health = m is HealthTrend ? (m as HealthTrend).metric : null;
  bool get _isNight => _health != null && isNightly(_health);

  String get day => _health == null
      ? 'day with “${m.label}”'
      : _isNight
      ? 'night'
      : _health == DayMetric.exerciseMinutes
      ? 'day with a workout'
      : 'day';

  String count(Group g) => _health == null
      ? '${countOf(g.count, 'day')} logged'
      : '${countOf(g.count, _isNight ? 'night' : 'day')} recorded';

  String did(double v, [double? beside]) => switch (m) {
    HealthTrend(:final metric) => StatementBook._did(metric, v, beside),
    TrackerTrend(:final tracker) when tracker.type == TrackerType.rating =>
      'your rating was ${m.format(v, beside)}',
    _ => 'you logged ${m.format(v, beside)}',
  };

  String get nothing => switch (m) {
    HealthTrend(:final metric) =>
      'Nothing is recorded for your ${healthNoun(metric)}',
    _ => 'Nothing is logged for “${m.label}”',
  };
}

typedef _Stretch = ({
  (int, int) then,
  (int, int) now,
  String inThen,
  String inNow,
  List<ExplainFact> dates,
});
