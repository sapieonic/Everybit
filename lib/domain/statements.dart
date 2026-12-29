import 'dart:math';

import 'package:intl/intl.dart';

import '../data/database.dart';
import 'daily.dart';
import 'day.dart';
import 'explain.dart';
import 'health.dart';
import 'links.dart';
import 'metrics.dart';
import 'noise.dart';
import 'period.dart';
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

/// "today", "yesterday" or "on Friday 25 December".
String whenWas(LocalDay day, LocalDay today) => switch (today.daysSince(day)) {
  0 => 'today',
  1 => 'yesterday',
  _ => 'on ${fullDate(day, today)}',
};

/// "this week", "last week", "this month", "November" or "November 2025".
String periodName(Period p, LocalDay today) => switch (p.kind) {
  PeriodKind.week =>
    p.near(today)?.toLowerCase() ?? 'the week of ${fullDate(p.first, today)}',
  PeriodKind.month when p.contains(today) => 'this month',
  PeriodKind.month => DateFormat(
    p.first.date.year == today.date.year ? 'MMMM' : 'MMMM y',
  ).format(p.first.date),
};

/// Writes the sentences.
///
/// They say what was recorded, and nothing about causes, health or what to do.
/// "Higher" or "lower" needs [Trend.needed] days on both sides, and a gap that
/// passes the same test as on Trends. A day without a reading is left out of
/// every average, and never counted as 0.
class StatementBook {
  /// [days] must be in order without holes, and end on the current day. They must
  /// reach back at least 91 days.
  StatementBook(List<DailySummary> days, List<Tracker> trackers)
    : this._(days, trackers, days.last.day);

  /// For one week or month next to the one before, by the rules of the Week and
  /// Month views in `period.dart`, so that both always agree. [all] must be in
  /// order without holes, and end on the current day. Days before the first of
  /// them count as empty.
  StatementBook.during(
    Period period,
    List<DailySummary> all,
    List<Tracker> trackers,
  ) : this._(_daysOf(period, all), trackers, all.last.day, period, all);

  StatementBook._(
    this.days,
    List<Tracker> trackers,
    this.today, [
    this.period,
    this._history,
  ]) : trackers = [
         for (final t in trackers)
           if (!t.hidden) t,
       ],
       _allTrackers = trackers;

  final List<DailySummary> days;

  /// The current day. The last of [days], unless [period] is over.
  final LocalDay today;

  /// Null for the last days, whatever week or month they are in.
  final Period? period;

  /// Also what was before [days].
  final List<DailySummary>? _history;

  static List<DailySummary> _daysOf(Period p, List<DailySummary> all) {
    final today = all.last.day;
    final known = {for (final d in all) d.day: d};
    return [
      for (final empty in summarizeDays(
        from: p.previous.first,
        to: p.contains(today) ? today : p.last,
        trackers: const [],
        entries: const [],
        health: const {},
      ))
        known[empty.day] ?? empty,
    ];
  }

  /// Those that aren't deleted.
  final List<Tracker> trackers;
  final List<Tracker> _allTrackers;

  DailySummary? _on(LocalDay day) {
    final i = days.length - 1 - days.last.day.daysSince(day);
    return i < 0 || i >= days.length ? null : days[i];
  }

  /// Everything with something in the last 28 days or today, or in [period] and
  /// the one before, the most asked for first.
  late final List<Subject> withData = [
    for (final m in _byImportance)
      if (_recent.any((d) => d.health.containsKey(m))) HealthSubject(m),
    for (final t in trackers)
      if (_recent.any((d) => d.trackers.containsKey(t.id))) TrackerSubject(t),
  ];
  late final _recent = period == null ? days.sublist(days.length - 29) : days;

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
              d.health[metric] ?? d.leftOut[metric],
              day,
              today,
            ),
            TrackerSubject() => _day(
              s.id,
              day,
              when: whenWas(day, today),
              did: _didOn(s, d),
              missing: 'Nothing is logged for “${s.name}”',
            ),
            TagSubject(:final tag) => _day(
              s.id,
              day,
              when: whenWas(day, today),
              did: _didOn(s, d),
              missing: 'Nothing is tagged “$tag”',
            ),
          };
  }

  static String? _didOn(Subject s, DailySummary d) => switch (s) {
    HealthSubject(:final metric) => switch (d.health[metric] ??
        d.leftOut[metric]) {
      final v? => _did(metric, v),
      null => null,
    },
    TrackerSubject(:final tracker) => _trackerDid(
      tracker,
      d.trackers[tracker.id],
    ),
    TagSubject(:final tag) =>
      d.tags.contains(tag) ? 'you used the tag “$tag”' : null,
  };

  /// What today has already, for next to an average that leaves it out. Null
  /// without anything.
  Statement? soFar(Subject s) {
    if (s is HealthSubject && !growsUntilMidnight(s.metric)) {
      final x = onDay(s, today)!;
      return x.isMissing ? null : x;
    }
    final did = _didOn(s, _on(today)!);
    return did == null
        ? null
        : Statement(
            subject: s.id,
            period: '$today/so far',
            text: 'Today so far: $did.',
          );
  }

  /// Whether today isn't complete yet for [s], and so left out of its averages.
  static bool growsToday(Subject s) => switch (s) {
    HealthSubject(:final metric) => growsUntilMidnight(metric),
    TrackerSubject(:final tracker)
        when tracker.type == TrackerType.amount ||
            tracker.type == TrackerType.rating =>
      TrackerTrend(tracker).growsDuringDay,
    _ => true,
  };

  /// Something read off a scale or a meter. Not everyone does that every day,
  /// so the latest one counts, however old it is.
  static bool isReading(Subject s) => switch (s) {
    HealthSubject(
      metric: DayMetric.weight || DayMetric.bodyFat || DayMetric.vo2max,
    ) =>
      true,
    TrackerSubject(:final tracker) => showsLatest(tracker),
    _ => false,
  };

  /// Whether [x] only counts the days on which you read [s] off a scale. That
  /// says nothing about your weight.
  static bool saysHowOften(Subject s, Statement x) =>
      isReading(s) && x.period.endsWith('/days') && !x.isMissing;

  /// Whether more than one day has [s].
  bool hasSeveral(Subject s) =>
      days.where((d) => _didOn(s, d) != null).length > 1;

  /// When you last logged [s], or when it was last measured, with the day and
  /// the time of an entry. For a yes or no it is the last yes.
  ///
  /// With [isFirst], the first one of all that Everybit has. Not for what the
  /// Fitbit measures every day: it did so before it reached the app.
  Statement lastTime(
    Subject s, {
    ClockFormat clock = clock24,
    bool isFirst = false,
  }) {
    final name = s.name;
    Statement say(String text, {bool isMissing = false}) => Statement(
      subject: s.id,
      period: isFirst ? 'first' : 'last',
      text: text,
      isMissing: isMissing,
    );
    String ago(LocalDay day) => switch (today.daysSince(day)) {
      0 || 1 => '',
      final n => ', $n days ago',
    };
    for (final d in isFirst ? days : days.reversed) {
      if (s is HealthSubject) {
        final v = d.health[s.metric] ?? d.leftOut[s.metric];
        if (v == null) continue;
        final when = whenWas(d.day, today), days = ago(d.day);
        final value = formatMetric(s.metric, v);
        return say(switch (s.metric) {
          DayMetric.exerciseMinutes =>
            'Your last workout was $when$days: $value.',
          final m when !isReading(s) => healthOnDay(m, v, d.day, today).text,
          final m when isFirst =>
            'The first ${healthNoun(m)} in Everybit is $value, from '
                '${when.replaceFirst('on ', '')}$days.',
          final m =>
            'Your latest ${healthNoun(m)} is $value, from '
                '${when.replaceFirst('on ', '')}$days.',
        });
      }
      final all = d.trackers.values.expand((t) => t.entries).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
      for (final e in isFirst ? all : all.reversed) {
        final isIt = s is TagSubject
            ? e.tags.contains(s.tag)
            : e.trackerId == (s as TrackerSubject).tracker.id &&
                  (s.tracker.type != TrackerType.yesNo || e.number == 1);
        if (!isIt) continue;
        final wall = e.at.add(Duration(minutes: e.offsetMinutes));
        final time =
            '${whenWas(d.day, today)} at '
            '${clock(wall.hour * 60 + wall.minute)}'
            // 00:30 still belongs to the day before.
            '${wall.hour < dayStartHour ? ' in the night' : ''}${ago(d.day)}';
        return say(switch (s) {
          TrackerSubject(:final tracker) when isFirst => switch (tracker.type) {
            _ when isReading(s) =>
              'The first “$name” in Everybit is '
                  '${formatValue(tracker, e.number, e.words)}, from '
                  '${time.replaceFirst('on ', '')}.',
            TrackerType.yesNo =>
              'The first yes for “$name” in Everybit was $time.',
            TrackerType.words => 'The first “$name” in Everybit was $time.',
            _ =>
              'The first “$name” in Everybit was $time: '
                  '${formatValue(tracker, e.number, e.words)}.',
          },
          TagSubject() when isFirst => 'You first used the tag “$name” $time.',
          TrackerSubject(:final tracker) when isReading(s) =>
            'Your latest “$name” is '
                '${formatValue(tracker, e.number, e.words)}, from '
                '${time.replaceFirst('on ', '')}.',
          TrackerSubject(:final tracker) when tracker.type == .yesNo =>
            'Your last yes for “$name” was $time.',
          TrackerSubject(:final tracker) when tracker.type == .words =>
            'You last logged “$name” $time.',
          TrackerSubject(:final tracker) =>
            'You last logged “$name” $time: '
                '${formatValue(tracker, e.number, e.words)}.',
          _ => 'You last used the tag “$name” $time.',
        });
      }
    }
    return say(switch (s) {
      HealthSubject(:final metric) =>
        'Nothing is recorded for your ${healthNoun(metric)} yet.',
      TrackerSubject(:final tracker) when tracker.type == .yesNo =>
        'No yes is logged for “$name” yet.',
      TrackerSubject() => 'Nothing is logged for “$name” yet.',
      TagSubject() => 'Nothing is tagged “$name” yet.',
    }, isMissing: true);
  }

  // Goals ----------------------------------------------------------------------

  /// How [day] went next to the goal of [t], which must have one.
  Statement goalOn(Tracker t, LocalDay day) {
    final s = TrackerSubject(t), d = _on(day)?.trackers[t.id];
    if (d == null) return onDay(s, day)!;
    final goal = _goal(t), isToday = day == today;
    final (left, over) = (d.stillToGo ?? 0, d.overBy ?? 0);
    return Statement(
      subject: s.id,
      period: '$day/goal',
      text:
          '${isToday ? 'Today so far: ' : '${capital(whenWas(day, today))} '}'
          '${_trackerDid(t, d)}. ${left > 0
              ? 'That is ${formatAmount(left, t.unit)} short of your goal of $goal.'
              : over > 0
              ? 'That is ${formatAmount(over, t.unit)} over your goal of $goal.'
              : t.goalKind == GoalKind.atMost
              ? 'That is within your goal of $goal.'
              : 'That reaches your goal of $goal.'}',
    );
  }

  static String _goal(Tracker t) =>
      '${t.goalKind == GoalKind.atMost ? 'at most' : 'at least'} '
      '${formatAmount(t.goalValue!, t.unit)} a day';

  /// On how many days of [period] you kept to the goal of [t], which must have
  /// one. Null when no day of it is over yet.
  Statement? goalInPeriod(Tracker t) {
    final st = _cutPeriod(fullDays: true);
    return st.now.$2 < st.now.$1
        ? null
        : _goalDays(t, st.now, st.inNow, _calendar.id, [st.dates.first]);
  }

  /// The same for the last [length] full days.
  Statement goalOver(Tracker t, int length) {
    final (first, last) = _whole(length, fullDays: true);
    return _goalDays(
      t,
      (first, last),
      'in the last $length full days',
      '$length days',
      [(label: 'Last $length full days', value: _dates(first, last))],
    );
  }

  Statement _goalDays(
    Tracker t,
    (int, int) range,
    String when,
    String id,
    List<ExplainFact> dates,
  ) {
    final own = [
      for (var i = range.$1; i <= range.$2; i++) ?days[i].trackers[t.id],
    ];
    final kept = own.where((d) => (d.stillToGo ?? d.overBy) == 0).length;
    final did = t.goalKind == GoalKind.atMost ? 'kept to' : 'reached';
    return Statement(
      subject: TrackerSubject(t).id,
      period: '$id/goal',
      text: own.isEmpty
          ? 'Nothing is logged for “${t.name}” $when.'
          : 'You $did your goal for “${t.name}” on '
                '${kept == 0 ? 'none' : kept} of ${countOf(own.length, 'day')} '
                'with an entry $when. It is ${_goal(t)}.',
      isMissing: own.isEmpty,
      dates: dates,
    );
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
      _ => whenWas(day, today),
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
    _ => _over(s, (
      id: _period(length),
      // A week is always made of full days, also for nights.
      cut: ({required fullDays}) =>
          _stretch(length, fullDays: length <= 14 || fullDays),
    ), total: length <= 14 ? _totalOfLast(s, 7) : null),
  };

  /// All of [period], next to the one before. Empty when no day of it that
  /// could count is over yet.
  List<Statement> inPeriod(Subject s) {
    final (first, last) = _cutPeriod(fullDays: growsToday(s)).now;
    if (last < first) return const [];
    final st = _cutPeriod(fullDays: true);
    return _over(
      s,
      _calendar,
      total: _total(s, st.now, st.inNow, _calendar.id, st.dates),
    );
  }

  List<Statement> _over(Subject s, _Span span, {Statement? total}) =>
      switch (s) {
        HealthSubject(:final metric) => [
          ?total,
          _averages(HealthTrend(metric), s.id, span),
          // How long workouts are doesn't tell how many there were.
          if (metric == DayMetric.exerciseMinutes &&
              days.any((d) => d.health.containsKey(metric)))
            _logged(s, span),
        ],
        TagSubject() => [_logged(s, span)],
        TrackerSubject(:final tracker) => switch (tracker.type) {
          TrackerType.yesNo => [_answers(s, span)],
          TrackerType.words => [?total, _logged(s, span)],
          TrackerType.rating => [_averages(TrackerTrend(tracker), s.id, span)],
          TrackerType.amount => [
            ?total,
            // Without any amount there is no average. That it wasn't logged is
            // said once, below.
            if (_averages(TrackerTrend(tracker), s.id, span) case final x
                when !x.isMissing)
              x,
            _logged(s, span),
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
    Statement say(
      String part,
      String text, {
      bool missing = false,
    }) => Statement(
      subject: s.id,
      period: '$length days/$part',
      text: trend == null ? text : _withLeftOut(text, trend, [(first, last)]),
      isMissing: missing,
      dates: [(label: capital(when.substring(7)), value: _dates(first, last))],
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
      return [
        say('average', '${_nothing(w, [(first, last)])} $when.', missing: true),
      ];
    }
    return [
      ?_totalOfLast(s, length),
      say(
        'average',
        'On an average ${w.day} $when, ${w.did(all.average!)} '
            '(${w.count(all)}).',
      ),
    ];
  }

  Iterable<DailySummary> _in(List<(int, int)> ranges) sync* {
    for (final (first, last) in ranges) {
      for (var i = first; i <= last; i++) {
        if (i >= 0) yield days[i];
      }
    }
  }

  /// Adds which days in [ranges] have a value that doesn't count.
  String _withLeftOut(String text, TrendMetric m, List<(int, int)> ranges) =>
      [text, ?whyLeftOut(m, _in(ranges))].join(' ');

  /// A day that is left out is recorded all the same.
  String _nothing(_Words w, List<(int, int)> ranges) =>
      whyLeftOut(w.m, _in(ranges)) == null
      ? w.nothing
      : 'No day counts for your ${w.m.label.toLowerCase()}';

  /// The first and the last index of the last [length] days.
  (int, int) _whole(int length, {required bool fullDays}) {
    final end = days.length - (fullDays ? 2 : 1);
    return (end - length + 1, end);
  }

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
        isShort: true,
        isOver: false,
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
      isShort: false,
      isOver: false,
      dates: [
        (label: 'Last $length ${full}days', value: _dates(first, end)),
        (label: 'Last $part ${full}days', value: _dates(end - part + 1, end)),
      ],
    );
  }

  late final _Span _calendar = (
    id: '${period!.kind.word} ${period!.first}',
    cut: _cutPeriod,
  );

  /// An unfinished period is put next to as many days at the start of the one
  /// before.
  _Stretch _cutPeriod({required bool fullDays}) {
    final p = period!, before = p.previous.length;
    final isOver = !p.contains(today), isWeek = p.kind == PeriodKind.week;
    final last = days.length - (!isOver && fullDays ? 2 : 1);
    final count = last - before + 1;
    final same = isOver ? before : min(count, before);
    final now = _name(p), then = _nameBefore;
    final first = same == 1 ? 'first day' : 'first $same days';
    return (
      then: (0, same - 1),
      now: (before, last),
      inNow:
          '${isOver && !isWeek ? 'in ' : ''}$now'
          '${isOver || !fullDays ? '' : ' up to yesterday'}',
      inThen: same < before
          ? 'in the $first of $then'
          : isWeek && !isOver
          ? then
          : 'in $then',
      isShort: count <= 14,
      isOver: isOver,
      dates: [
        if (count > 0) ...[
          // The nights have one day more than what grows during the day.
          (
            label:
                '${capital(now)}${isOver || !fullDays ? '' : ' up to yesterday'}',
            value: _dates(before, last),
          ),
          (
            label: same < before ? 'The $first of $then' : capital(then),
            value: _dates(0, same - 1),
          ),
        ],
      ],
    );
  }

  String _name(Period p) => periodName(p, today);

  String get _nameBefore =>
      period!.kind == PeriodKind.week && !period!.contains(today)
      ? 'the week before'
      : _name(period!.previous);

  /// Which days a week or an unfinished month has, to stand above its numbers.
  /// Null for a month that is over, as its name says that already.
  Statement? get whichDays {
    final p = period!, isNow = p.contains(today);
    if (!isNow && p.kind == PeriodKind.month) return null;
    final name = capital(_name(p)), first = fullDate(p.first, today);
    return Statement(
      subject: 'note',
      period: '${_calendar.id}/dates',
      text: !isNow
          ? '$name went from $first to ${fullDate(p.last, today)}.'
          : p.first == today
          ? '$name began today, so no day of it is over yet.'
          : '$name began on $first.',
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

  Statement _averages(TrendMetric m, String subject, _Span span) {
    final s = span.cut(fullDays: m.growsDuringDay);
    double? on(int i) => m.valueOn(days[i]);
    final c = Comparison(_values(s.then, on), _values(s.now, on));
    final (now, then) = (c.after, c.before);
    final health = m is HealthTrend ? m.metric : null;
    final w = _Words(m);
    Statement say(String text, Change change, {bool missing = false}) =>
        Statement(
          subject: subject,
          period: span.id,
          text: _withLeftOut(text, m, [s.then, s.now]),
          name: health == DayMetric.exerciseMinutes
              ? '${m.label}, how long'
              : m.label,
          change: change,
          isMissing: missing,
          dates: [...s.dates, if (health != null && isNightly(health)) _nights],
        );

    if (now.count == 0 && then.count == 0) {
      return say(
        '${_nothing(w, [s.then, s.now])} ${s.inNow} or ${s.inThen}.',
        Change.tooEarly,
        missing: true,
      );
    }
    if (now.count == 0) {
      return say(
        '${_nothing(w, [s.now])} ${s.inNow}. On an average ${w.day} ${s.inThen}, '
        '${w.did(then.average!)} (${w.count(then)}).',
        Change.tooEarly,
      );
    }
    final (a, b) = (then.average, now.average!);
    final first =
        'On an average ${w.day} ${s.inNow}, ${w.did(b, a)} (${w.count(now)}).';
    if (a == null) {
      return say(
        '$first ${_nothing(w, [s.then])} ${s.inThen}, so there is nothing to compare it '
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
        Change.tooEarly => _tooEarly(s),
        Change.same => gap == null ? 'That is about the same.' : _aboutSame,
        _ => 'That is $gap${_now(s)}, $_bigger',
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

  static String _tooEarly(_Stretch s) => s.isOver
      ? 'There are too few days to compare the two, as each needs '
            '${Trend.needed}.'
      : 'It is too early to compare the two, as each needs ${Trend.needed} '
            'days.';

  /// In December, November is no longer "now".
  static String _now(_Stretch s) => s.isOver ? '' : ' now';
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
      final did = _workouts(HealthTrend(metric));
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
    // Days before you had it say nothing, and are left out. You may have first
    // used it long before these days.
    final known = knownDays(habit, _history ?? days, _allTrackers);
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

  /// Whether a day had a workout, by [didOn]. In [period], every day that the
  /// Fitbit was worn counts, as in the Month view.
  double? Function(DailySummary) _workouts(HealthTrend m) {
    final did = didOn(m, _history ?? days)!, p = period;
    return p == null
        ? did
        : (d) =>
              did(d) ?? (p.contains(d.day) && wasWorn(d.health) ? 0.0 : null);
  }

  /// How many days have an entry or a tag.
  Statement _logged(Subject s, _Span span) {
    final st = span.cut(fullDays: true);
    final (on, what, days, nothing) = _yesDays(s);
    final (then, now) = (_values(st.then, on), _values(st.now, on));
    return _counts(
      Comparison(then, now),
      st,
      s,
      span.id,
      what: what,
      days: days,
      nothing: nothing,
      name: '${s.name}, how often',
      more:
          st.now.$2 - st.now.$1 + st.then.$2 - st.then.$1 + 2 ==
              then.length + now.length
          ? ''
          : s is HealthSubject
          ? period == null
                ? ' Days without readings, or before your first workout, '
                      'aren’t counted.'
                : ' Days without readings aren’t counted.'
          : ' Days before you first had it aren’t counted.',
    );
  }

  /// The rule of [YesNoComparison], as on Trends.
  Statement _answers(TrackerSubject s, _Span span) {
    final st = span.cut(fullDays: true);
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
      span.id,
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
    String id, {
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
        s.isShort && _isRare(c) && c.isClear(atLeast: Trend.needed);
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
        Change.tooEarly => _tooEarly(s),
        Change.same => a == b ? 'That is about the same.' : _aboutSame,
        Change.up => 'That is more often${_now(s)}, $_bigger',
        Change.down => 'That is less often${_now(s)}, $_bigger',
      };
      text =
          '$what ${part(now, s.inNow)}, and ${part(then, s.inThen)}. $gap'
          '$more';
    }
    return Statement(
      subject: subject.id,
      period: '$id/days',
      text: text,
      name: name,
      change: change,
      isMissing: now.count == 0 && then.count == 0,
      dates: s.dates,
    );
  }

  Statement? _totalOfLast(Subject s, int length) {
    if (s case TrackerSubject(:final tracker)
        when tracker.type == TrackerType.amount) {
      final range = _whole(length, fullDays: true);
      return _total(
        s,
        range,
        'in the last $length full days',
        _period(length),
        [(label: 'Last $length full days', value: _dates(range.$1, range.$2))],
      );
    }
    return null;
  }

  /// All of an amount, of your workouts or of your entries together.
  Statement? _total(
    Subject s,
    (int, int) range,
    String when,
    String id,
    List<ExplainFact> dates,
  ) {
    final (double? Function(DailySummary) on, String Function(double) say)?
    of = switch (s) {
      // Weights don't add up.
      TrackerSubject(:final tracker)
          when tracker.type == TrackerType.amount && !showsLatest(tracker) =>
        (
          (d) => d.trackers[tracker.id]?.total,
          (v) =>
              'logged ${formatAmount(v, tracker.unit)} in all for '
              '“${s.name}”',
        ),
      TrackerSubject(:final tracker) when tracker.type == TrackerType.words => (
        (d) => d.trackers[tracker.id]?.count.toDouble(),
        (v) => 'logged “${s.name}” ${countOf(v.round(), 'time')} in all',
      ),
      HealthSubject(metric: DayMetric.exerciseMinutes) => (
        (d) => d.health[DayMetric.exerciseMinutes],
        (v) => 'exercised for ${formatMinutes(v)} in all',
      ),
      _ => null,
    };
    if (of == null) return null;
    final (on, say) = of;
    final own = Group(_values(range, (i) => on(days[i])).map((d) => d.value));
    if (own.count == 0) return null;
    return Statement(
      subject: s.id,
      period: '$id/total',
      text:
          'You ${say(own.values.fold(0.0, (a, b) => a + b))} $when, on '
          '${countOf(own.count, 'day')}.',
      dates: dates,
    );
  }

  static String _period(int length) => length == 7 ? 'week' : '$length days';

  // Everything -----------------------------------------------------------------

  /// What clearly changed, and how much was looked at. Empty when nothing was
  /// recorded.
  ExplainTopic overview(String question, int length) => _overview(
    question,
    (s) => over(s, length),
    _period(length),
    length <= 14
        ? 'In the last 7 full days, next to the ${length == 7 ? 21 : 7} days '
              'before'
        : 'At the end of the last $length days, next to the start',
  );

  /// The same for [period].
  ExplainTopic overviewOfPeriod(String question) {
    final st = _cutPeriod(fullDays: false);
    return _overview(
      question,
      inPeriod,
      _calendar.id,
      st.isOver
          ? '${capital(st.inNow)}, next to $_nameBefore'
          : '${capital(st.inNow)} so far, next to the same days of '
                '$_nameBefore',
    );
  }

  ExplainTopic _overview(
    String question,
    List<Statement> Function(Subject) of,
    String id,
    String when,
  ) {
    final all = [
      for (final s in withData)
        for (final x in of(s))
          if (x.change != null && !x.isMissing && !saysHowOften(s, x)) x,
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
    String names(List<Statement> of) => of.map((x) => x.name).join('; ');
    return ExplainTopic(
      question: question,
      statements: [
        Statement(
          subject: 'all',
          period: id,
          change: early.length == all.length ? Change.tooEarly : null,
          text: early.length == all.length
              ? _tooEarlyForAll
              : '$when, ${switch ((clear.length, all.length)) {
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

  String get _tooEarlyForAll => period?.contains(today) ?? true
      ? 'It is too early to say anything yet. A comparison needs at least '
            '${Trend.needed} days on both sides, and sometimes more.'
      : 'There are too few days to say anything. A comparison needs at least '
            '${Trend.needed} days on both sides, and sometimes more.';

  /// Nothing at all on [day].
  Statement nothingOn(LocalDay day) => Statement(
    subject: 'all',
    period: '$day',
    text:
        'Nothing is recorded for '
        '${whenWas(day, today).replaceFirst(RegExp('^on '), '')}.',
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
          '${capital(whenWas(day, today))} you wrote for “${t.name}”: '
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
      : '${countOf(g.count, _isNight ? 'night' : 'day')} '
            // Some may be recorded and left out.
            '${_health == DayMetric.averageHeartRate ? 'counted' : 'recorded'}';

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

  /// Two weeks at most: see [StatementBook._isRare].
  bool isShort,

  /// No day will be added any more.
  bool isOver,
  List<ExplainFact> dates,
});

/// What to put next to each other, for numbers that need full days and for
/// those that don't.
typedef _Span = ({String id, _Stretch Function({required bool fullDays}) cut});
