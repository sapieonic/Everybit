import 'package:intl/intl.dart';

import '../data/database.dart';
import 'day.dart';
import 'explain.dart';
import 'health.dart';
import 'summary.dart';
import 'tracker_type.dart';

/// The days that [weekFacts] looks at: 28 full days, up to yesterday. Today is
/// left out, as half a day of steps would look like a drop.
({LocalDay from, LocalDay weekFrom, LocalDay to}) explainPeriod(
  LocalDay today,
) => (
  from: today.addDays(-28),
  weekFrom: today.addDays(-7),
  to: today.addDays(-1),
);

/// Turns the daily numbers into a few short facts for the AI: the last 7 full
/// days against the 21 before.
///
/// All sums are done here, so that the AI only has to choose words. Whatever
/// [question] mentions comes first, then what matters most. That order also
/// decides what is left out when there is too much. A day without a number is
/// left out of an average, never counted as 0.
///
/// Empty when nothing was recorded.
List<ExplainFact> weekFacts({
  required LocalDay today,
  required String question,
  required Map<LocalDay, Map<DayMetric, double>> days,
  required List<Tracker> trackers,
  required List<Entry> entries,
}) {
  final p = explainPeriod(today);
  bool inWeek(LocalDay d) =>
      d.compareTo(p.weekFrom) >= 0 && d.compareTo(p.to) <= 0;
  bool inBefore(LocalDay d) =>
      d.compareTo(p.from) >= 0 && d.compareTo(p.weekFrom) < 0;
  final q = question.toLowerCase();
  final asked = <ExplainFact>[], rest = <ExplainFact>[];
  void add(ExplainFact? f, {required bool mentioned}) {
    if (f != null) (mentioned ? asked : rest).add(f);
  }

  for (final (m, words, always) in _metrics) {
    final mentioned = RegExp(words).hasMatch(q);
    if (!mentioned && !always) continue;
    final week = [
      for (final MapEntry(:key, :value) in days.entries)
        if (inWeek(key)) ?value[m],
    ];
    final before = [
      for (final MapEntry(:key, :value) in days.entries)
        if (inBefore(key)) ?value[m],
    ];
    final value = _compare(
      week,
      before,
      digits: _digits(m),
      show: (v) => _metric(m, v),
    );
    add(
      value == null ? null : (label: '${m.label}, average', value: value),
      mentioned: mentioned,
    );
  }

  final tags = <String, ({Set<LocalDay> week, Set<LocalDay> before})>{};
  for (final t in trackers.where((t) => !t.hidden)) {
    final byDay = <LocalDay, List<Entry>>{};
    for (final e in entries.where((e) => e.trackerId == t.id)) {
      if (!inWeek(e.day) && !inBefore(e.day)) continue;
      (byDay[e.day] ??= []).add(e);
      for (final tag in e.tags) {
        final d = tags[tag] ??= (week: {}, before: {});
        (inWeek(e.day) ? d.week : d.before).add(e.day);
      }
    }
    if (byDay.isEmpty) continue;
    final mentioned = _mentions(q, t.name);
    for (final f in _tracker(t, byDay, inWeek)) {
      add(f, mentioned: mentioned);
    }
  }
  for (final MapEntry(key: tag, value: d) in tags.entries) {
    add((
      label: 'Days tagged “$tag”',
      value: '${d.week.length} this week, ${d.before.length} before',
    ), mentioned: _mentions(q, tag));
  }

  // Your own words explain an odd number, but only for the days in question.
  final names = {for (final t in trackers) t.id: t};
  final said = [
    for (final e in entries)
      if (inWeek(e.day) &&
          !(names[e.trackerId]?.hidden ?? true) &&
          (e.words != null || e.note != null))
        e,
  ]..sort((a, b) => b.at.compareTo(a.at));
  // A note says more than another meal.
  for (final e in [
    ...said.where((e) => e.note != null),
    ...said.where((e) => e.note == null),
  ].take(_mostNotes)) {
    rest.add((
      label:
          '${names[e.trackerId]!.name}, '
          '${DateFormat('EEE d MMM').format(e.day.date)}',
      value: [
        if (e.words != null) '“${e.words}”',
        if (e.note != null) 'note “${e.note}”',
      ].join(', '),
    ));
  }

  if (asked.isEmpty && rest.isEmpty) return const [];
  String day(LocalDay d) => DateFormat('d MMMM').format(d.date);
  return [
    (
      label: 'Days compared',
      value:
          'this week is the 7 days from ${day(p.weekFrom)} to ${day(p.to)}, '
          'before is the 21 days from ${day(p.from)} to '
          '${day(p.weekFrom.addDays(-1))}',
    ),
    ...[...asked, ...rest].take(_mostFacts),
  ];
}

const _mostNotes = 6;

/// A small model answers better from a short list.
const _mostFacts = 18;

const _sleep = 'sle(ep|pt)|bed|night|tired|rest(ed)?\\b';

/// What to look at, the words that ask for it, and whether it is always worth
/// a look. In order of importance.
const _metrics = [
  (DayMetric.asleepMinutes, _sleep, true),
  (DayMetric.restingHeartRate, 'heart|pulse|recover', true),
  (DayMetric.variability, 'heart|variab|hrv|recover|stress', true),
  (DayMetric.steps, 'step|walk|activ|mov', true),
  (DayMetric.exerciseMinutes, 'exercis|workout|gym|run|train|activ', true),
  (DayMetric.breathing, 'breath', true),
  (DayMetric.weight, 'weigh|kilo|\\bkg\\b', true),
  (DayMetric.deepMinutes, _sleep, false),
  (DayMetric.remMinutes, _sleep, false),
  (DayMetric.awakeMinutes, _sleep, false),
  (DayMetric.lightMinutes, 'light sleep', false),
  (DayMetric.inBedMinutes, '\\bbed\\b', false),
  (DayMetric.averageHeartRate, 'heart|pulse', false),
  (DayMetric.distance, 'distance|walk|far|km', false),
  (DayMetric.floors, 'floor|stair|climb', false),
  (DayMetric.calories, 'calor|burn|energy', false),
  (DayMetric.skinTemperature, 'temperature|skin', false),
  (DayMetric.vo2max, 'vo2|fitness|fitter', false),
  (DayMetric.bodyFat, '\\bfat\\b', false),
];

int _digits(DayMetric m) => switch (m) {
  DayMetric.breathing ||
  DayMetric.skinTemperature ||
  DayMetric.vo2max ||
  DayMetric.weight ||
  DayMetric.bodyFat => 1,
  _ => 0,
};

String _metric(DayMetric m, double v) => switch (m.unit) {
  'min' => _duration(v),
  'm' =>
    v >= 1000 ? '${formatNumber(_round(v / 1000, 1))} km' : '${_whole(v)} m',
  '/min' => '${formatNumber(v)} a minute',
  '%' => '${formatNumber(v)}%',
  '' => formatNumber(v),
  final unit => '${formatNumber(v)} $unit',
};

String _whole(double v) => formatNumber(v.roundToDouble());

String _duration(double minutes) {
  final all = minutes.round(), h = all ~/ 60, m = all % 60;
  return switch ((h, m)) {
    (0, _) => '$m min',
    (_, 0) => '$h h',
    _ => '$h h $m min',
  };
}

double _round(double v, int digits) => double.parse(v.toStringAsFixed(digits));

String _days(int n) => n == 1 ? '1 day' : '$n days';

/// "7 h 14 min this week (6 days), 6 h 52 min before (19 days), 22 min more
/// this week". Null when there is nothing at all.
///
/// The difference is between the rounded numbers, so that it always fits the
/// two that are shown.
String? _compare(
  List<double> week,
  List<double> before, {
  required int digits,
  required String Function(double) show,
  String more = 'more',
  String less = 'less',
}) {
  double mean(List<double> v) =>
      _round(v.reduce((a, b) => a + b) / v.length, digits);
  if (week.isEmpty && before.isEmpty) return null;
  if (week.isEmpty) {
    return 'nothing recorded this week, ${show(mean(before))} before '
        '(${_days(before.length)})';
  }
  final now = mean(week);
  final first = '${show(now)} this week (${_days(week.length)})';
  if (before.isEmpty) return '$first, nothing recorded before';
  final then = mean(before);
  final change = _round(now - then, digits);
  return '$first, ${show(then)} before (${_days(before.length)}), '
      '${change == 0 ? 'no change' : '${show(change.abs())} '
                '${change > 0 ? more : less} this week'}';
}

/// What one tracker says, from the days it was used.
Iterable<ExplainFact> _tracker(
  Tracker t,
  Map<LocalDay, List<Entry>> byDay,
  bool Function(LocalDay) inWeek,
) sync* {
  final week = <DaySummary>[], before = <DaySummary>[];
  for (final MapEntry(key: day, value: entries) in byDay.entries) {
    (inWeek(day) ? week : before).add(DaySummary(t, entries));
  }
  final used =
      'on ${week.length} of 7 days this week, ${before.length} of 21 before';
  switch (t.type) {
    case TrackerType.amount:
      yield (label: '${t.name}, days logged', value: used);
      yield (
        label: '${t.name}, total on a logged day, average',
        value: _compare(
          [for (final d in week) d.total],
          [for (final d in before) d.total],
          digits: _amountDigits([...week, ...before]),
          show: (v) => formatAmount(v, t.unit),
        )!,
      );
    case TrackerType.rating:
      yield (
        label: '${t.name}, average rating out of 5',
        value: _compare(
          [for (final d in week) d.average!],
          [for (final d in before) d.average!],
          digits: 1,
          show: formatNumber,
          more: 'higher',
          less: 'lower',
        )!,
      );
    case TrackerType.yesNo:
      String yes(List<DaySummary> d) =>
          '${d.where((x) => x.anyYes!).length} of ${d.length}';
      yield (
        label: '${t.name}, days with a yes out of days logged',
        value: '${yes(week)} this week, ${yes(before)} before',
      );
    case TrackerType.words:
      yield (label: '${t.name}, days logged', value: used);
  }
}

/// Millilitres need no decimals. Cups do.
int _amountDigits(List<DaySummary> days) =>
    days.any((d) => d.total >= 100) ? 0 : 1;

/// Whether [question] uses any longer word of [name].
bool _mentions(String question, String name) => name
    .toLowerCase()
    .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
    .where((w) => w.length >= 3)
    .map(
      (w) => w.length > 4 && w.endsWith('s') ? w.substring(0, w.length - 1) : w,
    )
    .any(question.contains);
