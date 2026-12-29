import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain.dart';
import 'package:everybit/domain/explain_topics.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/links.dart';
import 'package:everybit/domain/noise.dart';
import 'package:everybit/domain/period.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/statements.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/trends.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

/// Every sentence is taken apart here, and every number and every "more" in it
/// is worked out again from the raw days. Nothing below uses the code that
/// writes the sentences, apart from the noise test that Trends has too.
void main() {
  final today = LocalDay(2026, 12, 26);

  test('every sentence is right, for many made-up lives', () {
    final seen = <String, int>{};
    for (var seed = 0; seed < 150; seed++) {
      final life = _Life(today, seed);
      final book = StatementBook(life.sample.days, life.sample.trackers);
      final check = _Check(life, seen);
      for (final s in check.subjects) {
        for (final length in [7, 14, 28, 90]) {
          for (final x in book.over(s, length)) {
            check.stretch(s, length, x);
          }
          for (final x in book.whole(s, length)) {
            check.whole(s, length, x);
          }
        }
        for (var ago = 0; ago < 40; ago += 1 + ago ~/ 3) {
          check.day(
            s,
            today.addDays(-ago),
            book.onDay(s, today.addDays(-ago))!,
          );
        }
        expect(book.onDay(s, today.addDays(1)), isNull);
        expect(book.onDay(s, today.addDays(-400)), isNull);
      }
      final all = book.overview('What changed this week?', 7);
      final clear = [
        for (final s in book.withData)
          for (final x in book.over(s, 7))
            if (x.change == .up || x.change == .down) x.text,
      ];
      expect(all.statements.skip(1).map((x) => x.text), clear);
      expect(
        all.statements.first.text,
        contains(clear.isEmpty ? 'none of' : '${clear.length} of'),
      );
    }
    // All kinds came up often enough to mean something.
    for (final kind in [
      'averages up', 'averages down', 'averages same', 'averages tooEarly', //
      'days up', 'days down', 'days same', 'days tooEarly',
      'missing', 'one side', 'total', 'day', 'day missing',
      'whole total', 'whole average', 'whole days', 'whole missing',
      'only yes', 'doubtful', 'rare', 'left out',
      'reading up', 'reading down', 'reading same', 'reading tooEarly',
    ]) {
      expect(seen[kind], greaterThan(20), reason: '$kind in $seen');
    }
    expect(seen['unfair'], isNotNull, reason: '$seen');
    expect(seen['one reading'], isNotNull, reason: '$seen');
  });

  // The first and the last day of a week and of a month, and days between.
  final todays = [
    LocalDay(2026, 12, 26),
    LocalDay(2026, 12, 20),
    LocalDay(2026, 12, 1),
    LocalDay(2026, 10, 31),
    LocalDay(2027, 1, 4),
  ];

  test('every sentence about a week or a month is right too', () {
    final seen = <String, int>{};
    for (var seed = 0; seed < 100; seed++) {
      final today = todays[seed % todays.length];
      final life = _Life(today, seed);
      final check = _Check(life, seen);
      final week = Period.week(today, firstWeekday: seed % 7);
      for (final p in [
        week,
        week.previous,
        Period.month(today),
        Period.month(today).previous,
        Period.month(today).previous.previous,
      ]) {
        final book = StatementBook.during(
          p,
          life.sample.days,
          life.sample.trackers,
        );
        for (final s in check.subjects) {
          for (final x in book.inPeriod(s)) {
            check.period(s, p, today, x);
          }
        }
        // The dates stand above it, unless the name says them already.
        final note = book.whichDays?.text;
        final isMonthOver =
            p.first.date.day == 1 &&
            p.length > 7 &&
            p.last.compareTo(today) < 0;
        expect(note == null, isMonthOver);
        if (note != null) {
          expect(
            note,
            contains(p.first == today ? ' today' : ' ${p.first.date.day} '),
          );
          if (p.last.compareTo(today) < 0) {
            expect(note, contains(' ${p.last.date.day} '));
          }
        }
      }
    }
    for (final kind in [
      'averages up', 'averages down', 'averages same', 'averages tooEarly', //
      'days up', 'days down', 'days same', 'days tooEarly',
      'missing', 'one side', 'period total', 'only yes', 'doubtful',
      'period week now', 'period week over', 'period month now',
      'period month over',
    ]) {
      expect(seen[kind], greaterThan(20), reason: '$kind in $seen');
    }
  });

  test('weeks and months say the same as the Week and Month views', () {
    var (averages, goals, counts) = (0, 0, 0);
    for (var seed = 0; seed < 100; seed++) {
      final today = todays[seed % todays.length];
      final s = _Life(today, seed).sample;
      final weight = s.tracker('Weight', .amount, unit: 'kg');
      s.trackers.add(weight);
      for (var ago = seed % 4; ago < 100; ago += 1 + seed % 5) {
        s.add(weight, today.addDays(-ago), 7, number: 70 + ago % 7 / 10);
      }
      for (final (id, kind, value) in [
        ('water', GoalKind.atLeast, 500.0),
        ('coffee', GoalKind.atMost, 2.0),
      ]) {
        final i = s.trackers.indexWhere((t) => t.id == id);
        s.trackers[i] = s.trackers[i].copyWith(
          goalKind: Value(kind),
          goalValue: Value(value),
        );
      }
      final week = Period.week(today, firstWeekday: seed % 7);
      for (final p in [
        week,
        week.previous,
        Period.month(today),
        Period.month(today).previous,
      ]) {
        final book = StatementBook.during(p, s.days, s.trackers);
        final view = PeriodSummary(
          period: p,
          today: today,
          trackers: s.trackers,
          entries: s.entries,
          health: s.health,
        );
        for (final f in [...view.ofTrackers, ...view.ofHealth]) {
          final subject = switch (f.tracker) {
            final t? => TrackerSubject(t),
            _ => HealthSubject(switch (f) {
              AverageFigure(:final health?) => health,
              _ => DayMetric.exerciseMinutes,
            }),
          };
          final text = book.inPeriod(subject).map((x) => x.text).join('\n');
          // With nothing before today, the card shows today.
          if (f is AverageFigure && f.big.$2 != 'today' && f.big.$1 != '–') {
            averages++;
            // "2.7" of "2.7 of 5", and "7 h 5 min".
            expect(text, contains(' ${f.big.$1}'), reason: '$p');
            if (f.goalDays case (final kept, final of)?) {
              goals++;
              expect(
                book.goalInPeriod(f.tracker!)!.text,
                contains(' on ${kept == 0 ? 'none' : kept} of $of day'),
              );
            }
          }
          final days = RegExp(r'\bon (\d+) of (\d+) day', caseSensitive: false);
          for (final m in f.lines.expand(days.allMatches)) {
            counts++;
            final n = m[1] == '0' ? 'none' : m[1];
            // A sentence about a rating has only the days with one.
            expect(
              text,
              anyOf(
                contains('on $n of ${m[2]} day'),
                contains('(${_days(int.parse(m[1]!))} logged)'),
                contains('(${_days(int.parse(m[1]!))} recorded)'),
              ),
              reason: '$p',
            );
          }
        }
      }
    }
    expect(averages, greaterThan(500));
    expect(goals, greaterThan(100));
    expect(counts, greaterThan(100));
  });

  test('when something was last is right, and so is today so far', () {
    final seen = <String, int>{};
    void saw(String kind) => seen[kind] = (seen[kind] ?? 0) + 1;
    const weekdays = [
      'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
      'Sunday',
    ];
    for (var seed = 0; seed < 100; seed++) {
      final life = _Life(today, seed);
      final check = _Check(life, seen);
      final book = StatementBook(life.sample.days, life.sample.trackers);
      for (final s in check.subjects) {
        final now = book.soFar(s), v = check._value(s, today);
        expect(now == null, v == null, reason: '${s.name} $now');
        if (now != null) {
          saw('so far');
          expect(
            now.text,
            matches(r'^(Today|Last night)\b'),
            reason: '${s.name}, seed $seed',
          );
          if (s is HealthSubject ||
              (s is TrackerSubject && s.tracker.type == .amount)) {
            check._near(now.text, v!, s, now.text);
          }
        }

        // The last day of all with an entry, or with a yes.
        final isYesNo = s is TrackerSubject && s.tracker.type == .yesNo;
        LocalDay? day;
        for (var ago = 118; ago >= 0; ago--) {
          final d = today.addDays(-ago), v = check._value(s, d);
          if (v != null && !(isYesNo && v == 0)) day = d;
        }
        final last = book.lastTime(s);
        final t = last.text;
        expect(last.isMissing, day == null, reason: t);
        if (day == null) {
          saw('never');
          expect(t, matches(r'^(No yes|Nothing) is .* yet\.$'));
          continue;
        }
        saw('last');
        final ago = today.daysSince(day);
        final isNight = s is HealthSubject && isNightly(s.metric);
        if (ago > 1 || isNight && ago == 1) {
          expect(
            t,
            contains('${weekdays[day.date.weekday - 1]} ${day.date.day} '),
          );
        } else {
          expect(t.toLowerCase(), matches('today|yesterday|last night'));
        }
        if (s is! HealthSubject) {
          // The latest one of that day, on the clock of the phone.
          final e = check
              ._entries(s, day)
              .where((e) => !isYesNo || e.number == 1)
              .reduce((a, b) => a.at.isAfter(b.at) ? a : b);
          final wall = e.at.add(Duration(minutes: e.offsetMinutes));
          expect(t, contains(' at ${'${wall.hour}'.padLeft(2, '0')}:00'));
          expect(t.contains(', $ago days ago'), ago > 1, reason: t);
        }
      }
    }
    for (final kind in ['so far', 'never', 'last']) {
      expect(seen[kind], greaterThan(100), reason: '$seen');
    }
  });

  test('goals are counted by hand', () {
    final s = SampleDays(last: today, count: 119);
    s.entries.clear();
    final water = s.water.copyWith(
      goalKind: const Value(GoalKind.atLeast),
      goalValue: const Value(2000.0),
    );
    final coffee = s.coffee.copyWith(
      goalKind: const Value(GoalKind.atMost),
      goalValue: const Value(2.0),
    );
    s.trackers
      ..clear()
      ..addAll([water, coffee]);
    // Today is Saturday 26 December. Last week was from the 13th to the 19th.
    for (final (day, ml, cups) in [
      (12, 2000, 3), (13, 2000, 1), (14, 1999, 2), (15, 2500, 3), //
      (19, 250, 4), (20, 2000, 0), (25, 3000, 2), (26, 500, 3),
    ]) {
      final on = LocalDay(2026, 12, day);
      s.add(water, on, 9, number: ml / 1);
      if (cups > 0) s.add(coffee, on, 9, number: cups / 1);
    }
    StatementBook during(Period p) =>
        StatementBook.during(p, s.days, s.trackers);
    final week = Period.week(today, firstWeekday: 0);
    expect(
      during(week.previous).goalInPeriod(water)!.text,
      'You reached your goal for “Water” on 2 of 4 days with an entry last '
      'week. It is at least 2 L a day.',
    );
    expect(
      during(week.previous).goalInPeriod(coffee)!.text,
      'You kept to your goal for “Coffee” on 2 of 4 days with an entry last '
      'week. It is at most 2 cups a day.',
    );
    // Today isn't over yet, so it doesn't count.
    expect(
      during(week).goalInPeriod(water)!.text,
      startsWith(
        'You reached your goal for “Water” on 2 of 2 days with an entry this '
        'week up to yesterday.',
      ),
    );
    final book = StatementBook(s.days, s.trackers);
    expect(
      book.goalOver(coffee, 14).text,
      startsWith(
        'You kept to your goal for “Coffee” on 3 of 6 days with an entry in '
        'the last 14 full days.',
      ),
    );
    expect(
      during(Period.month(today).previous).goalInPeriod(water)!.text,
      'Nothing is logged for “Water” in November.',
    );
    for (final (tracker, ago, text) in [
      (water, 0, 'That is 1.5 L short of your goal of at least 2 L a day.'),
      (coffee, 0, 'That is 1 cup over your goal of at most 2 cups a day.'),
      (water, 1, 'That reaches your goal of at least 2 L a day.'),
      (coffee, 1, 'That is within your goal of at most 2 cups a day.'),
      (water, 2, 'Nothing is logged for “Water” on Thursday 24 December.'),
    ]) {
      expect(book.goalOn(tracker, today.addDays(-ago)).text, endsWith(text));
    }
  });

  test('small amounts are never 0, and different ones never look equal', () {
    for (final (unit, now, then, first, second, gap) in [
      ('g', .04, .01, '0.04 g', '0.01 g', '0.03 g'),
      ('L', .24, .16, '0.24 L', '0.16 L', '0.08 L'),
      ('mg', .004, .001, '0.004 mg', '0.001 mg', '0.003 mg'),
      ('cup', 2.0, 1.0, '2 cups', '1 cup', '1 cup'),
      ('ml', 1240.0, 1160.0, '1.24 L', '1.16 L', '80 ml'),
    ]) {
      final s = SampleDays(last: today, count: 119);
      s.entries.clear();
      final t = s.tracker('Snuff', .amount, unit: unit);
      s.trackers.add(t);
      for (var ago = 1; ago <= 28; ago++) {
        s.add(t, today.addDays(-ago), 9, number: ago <= 7 ? now : then);
      }
      final book = StatementBook(s.days, s.trackers);
      final text = book.over(TrackerSubject(t), 7).map((x) => x.text).join();
      expect(text, contains('you logged $first (7 days'));
      expect(text, contains('it was $second (21 days'));
      expect(text, contains('That is $gap higher now'));
      // Trends rounds the same way.
      final m = TrackerTrend(t);
      expect(m.format(now, then), first);
      expect(m.format(then, now), second);
      expect(m.describeChange(then, now), '$gap higher');
    }
  });

  test('says the same as Trends', () {
    for (var seed = 0; seed < 30; seed++) {
      final life = _Life(today, seed);
      final days = life.sample.days, trackers = life.sample.trackers;
      for (final m in [
        for (final m in DayMetric.values) HealthTrend(m),
        for (final t in trackers)
          if (t.type != .words) TrackerTrend(t),
      ]) {
        for (final length in [28, 90]) {
          final trend = Trend.of(m, days, length: length);
          if (!trend.enoughToCompare) continue;
          final all = topicFromTrend(m, days, trackers, length: length);
          bool moved(Statement x) => x.change == .up || x.change == .down;
          final average = all.statements.first;
          final often = all.statements.last;
          if (m.isYesNo) {
            expect(moved(average), trend.hasChanged, reason: average.text);
            continue;
          }
          expect(moved(average), trend.averageChanged, reason: average.text);
          if (all.statements.length > 1) {
            expect(moved(often), trend.daysChanged, reason: often.text);
          }
        }
      }
    }
  });

  test('a link has the numbers and the words of Trends', () {
    // Every other day for six times two weeks, so that no night is left over.
    final s = SampleDays(last: today, count: 119);
    final nights = {true: <double>[], false: <double>[]};
    for (var ago = 1; ago <= 84; ago++) {
      final yes = ago.isEven, day = today.addDays(-ago);
      s.add(s.ateOut, day, 20, number: yes ? 1 : 0);
      final slept = (yes ? 351.0 : 442.0) + ago % 5;
      s.health[day.addDays(1)] = {DayMetric.asleepMinutes: slept};
      nights[yes]!.add(slept);
    }
    final r = findLink(
      Habit.yes(s.ateOut.id),
      .asleepMinutes,
      s.days,
      s.trackers,
    );
    expect(r.state, LinkState.clear);
    final topic = topicFromLink(r);
    expect(topic.text, contains('${r.headline}.'));
    expect(topic.text, contains(r.detail));
    expect(topic.text, contains('A link, not proof.'));
    String average(bool yes) {
      final v = nights[yes]!;
      final m = (v.reduce((a, b) => a + b) / v.length).round();
      return '${m ~/ 60} h ${m % 60} min after ${v.length} days with '
          '“Ate out: ${yes ? 'yes' : 'no'}”';
    }

    expect(
      topic.text,
      contains('The average was ${average(true)}, and ${average(false)}.'),
    );
  });

  test('a score shows its parts, and that it isn’t Google’s', () {
    final s = SampleDays(last: today, count: 119);
    final score = Score.of(ScoreRules.initial, s.days, today);
    final topic = topicFromScore(score, today, today);
    expect(topic!.statements.first.text, contains('${score.total} of 100'));
    expect(topic.text, contains(ScoreRules.notGoogles));
    for (final p in score.parts) {
      expect(topic.text, contains(p.part.measure.label));
      if (p.counted) {
        expect(topic.text, contains('${p.points} of ${p.outOf} points'));
      }
    }
  });

  test('a night says which one it was, and leaves out what is missing', () {
    final numbers = {
      DayMetric.asleepMinutes: 405.0,
      DayMetric.deepMinutes: 0.0,
    };
    expect(
      topicFromNight(today, numbers, today).text,
      'Last night you slept 6 h 45 min.\n'
      'Last night you had 0 min of deep sleep.',
    );
    expect(
      topicFromNight(today.addDays(-2), numbers, today).text,
      startsWith('In the night to Thursday 24 December you slept 6 h 45 min.'),
    );
  });

  test('facts survive being saved as text', () {
    const facts = [(label: 'A', value: '1'), (label: 'B', value: '“2”')];
    expect(decodeFacts(encodeFacts(facts)), facts);
    expect(decodeFacts('something else'), [
      (label: 'Facts', value: 'something else'),
    ]);
  });
}

/// Made-up days with holes, jumps and quiet weeks.
class _Life {
  _Life(this.today, int seed)
    : _r = Random(seed),
      sample = SampleDays(last: today, count: 119, seed: seed) {
    sample.entries.clear();
    sample.health.clear();
    beer = sample.tracker('beer', .amount, unit: 'glass');
    sample.trackers.add(beer);
    for (final m in DayMetric.values) {
      final (low, high) = _range(m);
      _fill((day, v) {
        sample.health.putIfAbsent(day, () => {})[m] = low + v * (high - low);
      });
    }
    for (final t in sample.trackers) {
      _fill((day, v) {
        switch (t.type) {
          case TrackerType.amount:
            final most = t.unit == 'ml' ? 700.0 : 3.0;
            for (var i = _r.nextInt(4); i >= 0; i--) {
              final raw = v * most + _r.nextDouble() * most / 4;
              sample.add(t, day, 8 + i, number: (raw * 4).round() / 4);
            }
          case TrackerType.rating:
            sample.add(t, day, 9, number: 1 + (v * 4).roundToDouble());
          case TrackerType.yesNo:
            final yes = _r.nextDouble() < v;
            // Many people never log a no.
            if (yes || seed.isEven) sample.add(t, day, 9, number: yes ? 1 : 0);
          case TrackerType.words:
            sample.add(t, day, 9, words: 'x', tags: v > .4 ? ['spicy'] : []);
        }
      });
    }
  }

  final LocalDay today;
  final Random _r;
  final SampleDays sample;
  late final Tracker beer;

  /// Gives a value from 0 to 1 for some of the days, around a level that may
  /// jump a week or a month ago.
  void _fill(void Function(LocalDay, double) use) {
    if (_r.nextInt(12) == 0) return; // Never recorded.
    final before = _r.nextDouble(), after = _r.nextDouble();
    final jump = [0, 0, 7, 8, 28, 40][_r.nextInt(6)];
    final often = [.1, .3, .7, 1.0], noise = [0.0, .05, .3][_r.nextInt(3)];
    final (p, q) = (often[_r.nextInt(4)], often[_r.nextInt(4)]);
    for (var ago = 118; ago >= 0; ago--) {
      if (_r.nextDouble() > (ago <= jump ? q : p)) continue;
      final level = ago <= jump ? after : before;
      use(
        today.addDays(-ago),
        (level + (_r.nextDouble() - .5) * noise).clamp(0, 1),
      );
    }
  }

  static (double, double) _range(DayMetric m) => switch (m) {
    DayMetric.steps => (0, 16000),
    DayMetric.distance => (200, 9000),
    DayMetric.calories => (1400, 3200),
    DayMetric.asleepMinutes || DayMetric.inBedMinutes => (180, 600),
    DayMetric.skinTemperature => (-1.5, 1.5),
    DayMetric.weight => (60, 90),
    _ => (0, 120),
  };
}

class _Check {
  _Check(this.life, this.seen);
  final _Life life;
  final Map<String, int> seen;

  List<Subject> get subjects => [
    for (final m in DayMetric.values) HealthSubject(m),
    for (final t in life.sample.trackers) TrackerSubject(t),
    const TagSubject('spicy'),
  ];

  void _saw(String kind) => seen[kind] = (seen[kind] ?? 0) + 1;

  List<Entry> _entries(Subject s, LocalDay day) => [
    for (final e in life.sample.entries)
      if (e.day == day &&
          (s is TagSubject
              ? e.tags.contains(s.tag)
              : e.trackerId == (s as TrackerSubject).tracker.id))
        e,
  ];

  /// The value that goes into an average: none on a day whose average heart rate
  /// can't be compared with the others.
  double? _counted(Subject s, LocalDay day) =>
      _isLeftOut(s, day) ? null : _value(s, day);

  late final _leftOut = {
    for (final d in life.sample.days) d.day: d.leftOut.keys,
  };
  bool _isLeftOut(Subject s, LocalDay day) =>
      s is HealthSubject && (_leftOut[day]?.contains(s.metric) ?? false);

  /// Days that are recorded and don't count are never kept quiet.
  void _saysLeftOut(Subject s, Iterable<LocalDay> days, String t) {
    final n = days.where((d) => _isLeftOut(s, d)).length;
    final said = RegExp(
      r'(\d+) days? with(?:out)? the night (?:is|are) left out',
    ).allMatches(t).fold(0, (sum, m) => sum + int.parse(m[1]!));
    expect(said, n, reason: t);
    if (n > 0) _saw('left out');
  }

  /// The number of one day, from the raw entries. Null when there is none.
  double? _value(Subject s, LocalDay day) {
    if (s is HealthSubject) return life.sample.health[day]?[s.metric];
    final e = _entries(s, day);
    if (e.isEmpty) return null;
    if (s is TagSubject) return 1;
    final sum = e.fold(0.0, (sum, e) => sum + (e.number ?? 1));
    return switch ((s as TrackerSubject).tracker.type) {
      TrackerType.rating => sum / e.length,
      TrackerType.yesNo => sum > 0 ? 1 : 0,
      _ => sum,
    };
  }

  /// "6 h 45 min", "1.85 L", "9,727" as a number, and how far it may be from
  /// the exact one after rounding once.
  (double, double) _read(String text, Subject s) {
    double n(String x) => double.parse(x.replaceAll(',', ''));
    final time = RegExp(r'^(?:(\d+) h)? ?(?:(\d+) min)?$').firstMatch(text);
    if (time != null) {
      return (n(time[1] ?? '0') * 60 + n(time[2] ?? '0'), .5);
    }
    final m = RegExp(r'^([+-]?[\d,]+(?:\.(\d+))?) ?(.*)$').firstMatch(text)!;
    final v = n(m[1]!);
    if (m[3] == 'km') return (v * 1000, 50);
    if (m[3] == 'L') return (v * 1000, 5);
    final oneDecimal = switch (s) {
      HealthSubject(:final metric) => const {
        DayMetric.breathing, DayMetric.weight, DayMetric.vo2max, //
        DayMetric.bodyFat, DayMetric.skinTemperature,
      }.contains(metric),
      // 100 and up is whole, on both sides alike.
      _ => m[2] != null,
    };
    return (v, oneDecimal ? .05 : .5);
  }

  /// Finds the one amount in "you took 9,727 steps" or "your rating was 3 of
  /// 5".
  String _amount(String words) =>
      RegExp(r'[+-]?\d[\d,]*(\.\d+)?( h \d+ min| h| min| km| L| ml| m\b)?')
          .firstMatch(words.replaceFirst('VO2', ''))![0]!;

  /// Next to "1.28 L" or "5.2 km", an amount is rounded just as roughly, so
  /// that the gap between them is right.
  double _near(
    String words,
    double exact,
    Subject s,
    String reason, {
    String beside = '1',
  }) {
    final (v, own) = _read(_amount(words), s);
    final off = max(own, _read(_amount(beside), s).$2);
    expect(v, closeTo(exact, off + 1e-6), reason: reason);
    return v;
  }

  void day(Subject s, LocalDay day, Statement x) {
    final ago = life.today.daysSince(day);
    final nightly = s is HealthSubject && isNightly(s.metric);
    final date = day.date;
    final when = nightly && ago == 0
        ? 'last night'
        : ago == 0
        ? 'today'
        : ago == 1 && !nightly
        ? 'yesterday'
        : '${date.day} ${date.month == 12 ? 'December' : 'November'}';
    expect(x.text.toLowerCase(), contains(when.toLowerCase()), reason: x.text);
    final v = _value(s, day);
    expect(x.isMissing, v == null, reason: x.text);
    if (v == null) {
      _saw('day missing');
      expect(x.text, startsWith('Nothing is '));
      return;
    }
    _saw('day');
    final words = x.text.replaceFirst(
      RegExp(r'^(In the night to|On) \w+ \d+ \w+ '),
      '',
    );
    switch (s) {
      case TagSubject():
        expect(words, contains('used the tag “spicy”'));
      case TrackerSubject(:final tracker) when tracker.type == .yesNo:
        expect(words, endsWith(v == 1 ? 'was yes.' : 'was no.'));
      case TrackerSubject(:final tracker) when tracker.type == .words:
        expect(words, endsWith(v == 1 ? ' 1 time.' : ' ${v.round()} times.'));
      default:
        _near(words, v, s, x.text);
    }
  }

  /// One number for all of the last [length] days.
  void whole(Subject s, int length, Statement x) {
    final t = x.text;
    final full = switch (s) {
      HealthSubject(:final metric) => length <= 14 || _grows(metric),
      _ => true,
    };
    final values = <double>[
      for (var i = full ? 1 : 0; i < length + (full ? 1 : 0); i++)
        ?_counted(s, life.today.addDays(-i)),
    ];
    expect(t, contains('the last $length ${full ? 'full ' : ''}days'));
    _saysLeftOut(s, [
      for (var i = full ? 1 : 0; i < length + (full ? 1 : 0); i++)
        life.today.addDays(-i),
    ], t);
    final sum = values.fold(0.0, (a, b) => a + b);
    if (x.isMissing) {
      _saw('whole missing');
      expect(values, isEmpty, reason: t);
      expect(t, matches('^(Nothing is|No day counts|You haven’t) '));
    } else if (x.period.endsWith('/total')) {
      _saw('whole total');
      _near(t.replaceFirst('You logged ', ''), sum, s, t);
      expect(t, contains('on ${_days(values.length)}.'));
    } else if (x.period.endsWith('/average')) {
      _saw('whole average');
      final words = t.substring(t.indexOf(', ') + 2);
      _near(words, sum / values.length, s, t);
      expect(t, contains('(${values.length} '), reason: t);
    } else {
      _saw('whole days');
      final yes = values.where((v) => v > 0).length;
      expect(t, matches(' on ${yes == 0 ? 'none' : yes} of '), reason: t);
    }
  }

  static bool _grows(DayMetric m) => const {
    DayMetric.steps, DayMetric.distance, DayMetric.floors, //
    DayMetric.calories, DayMetric.exerciseMinutes,
    DayMetric.averageHeartRate,
  }.contains(m);

  /// Weight and body fat go from the first value to the last, and compare the
  /// first half of the time with the second.
  void _reading(HealthSubject s, int length, Statement x) {
    final t = x.text;
    final all = [
      for (var i = 0; i < length; i++)
        if (_value(s, life.today.addDays(i + 1 - length)) case final v?)
          (day: i, value: v),
    ];
    expect(x.isMissing, all.isEmpty, reason: t);
    if (all.isEmpty) return expect(t, startsWith('Nothing is recorded for'));
    if (all.length == 1) {
      _saw('one reading');
      expect(t, contains('The only value in this time'));
      return expect(x.change, Change.tooEarly);
    }
    // "60 kg on 30 Nov and 87.5 kg on 26 Dec."
    final ends = RegExp(
      r'\. ([^.]+?(?:\.\d)?\S*(?: kg)?) on (\d+) \w+ and (.+?) on (\d+) ',
    ).firstMatch(t);
    expect(ends, isNotNull, reason: t);
    for (final (at, group) in [(all.first, 1), (all.last, 3)]) {
      _near(ends![group]!, at.value, s, t);
      final day = life.today.addDays(at.day + 1 - length).date.day;
      expect(ends[group + 1], '$day', reason: t);
    }
    final gaps = [
      for (var i = 1; i < all.length; i++) all[i].day - all[i - 1].day,
    ]..sort();
    final apart = gaps[gaps.length ~/ 2];
    List<DayValue> half(bool isFirst) => [
      for (final v in all)
        if (v.day < length ~/ 2 == isFirst)
          (day: (v.day / apart).round(), value: v.value),
    ];
    final c = Comparison(half(true), half(false));
    final (a, b) = (c.before.average ?? 0, c.after.average ?? 0);
    final differ = a.toStringAsFixed(1) != b.toStringAsFixed(1);
    final Change wanted = c.before.count < 5 || c.after.count < 5
        ? .tooEarly
        : !differ
        ? .same
        : c.isClear(atLeast: 5)
        ? (b > a ? .up : .down)
        : c.isDoubtful(atLeast: 5)
        ? .tooEarly
        : .same;
    expect(x.change, wanted, reason: t);
    expect(t.contains(' rose from '), wanted == .up, reason: t);
    expect(t.contains(' fell from '), wanted == .down, reason: t);
    expect(t.contains('no more than your usual'), wanted == .same, reason: t);
    _saw('reading ${wanted.name}');
  }

  void stretch(Subject s, int length, Statement x) {
    final t = x.text;
    // Which days, worked out again. Weeks and growing numbers leave out today.
    final grows = switch (s) {
      HealthSubject(:final metric) => _grows(metric),
      _ => true,
    };
    final week = length <= 14;
    if (!week &&
        s is HealthSubject &&
        (s.metric == .weight || s.metric == .bodyFat)) {
      return _reading(s, length, x);
    }
    final skip = week || grows ? 1 : 0;
    final (int now, int then) = length == 7
        ? (7, 21)
        : week
        ? (7, 7)
        : length == 28
        ? (14, 14)
        : (28, 28);
    List<LocalDay> days(int from, int count) => [
      for (var i = from + count - 1; i >= from; i--) life.today.addDays(-i),
    ];
    final last = days(skip, now);
    final before = days(week ? 8 : skip + length - then, then);
    expect(t, contains(week ? '7 full days' : 'last $now '), reason: t);

    _compare(s, x, before, last, isShort: week);
  }

  /// Of a week or a month up to [today], next to the one before.
  void period(Subject s, Period p, LocalDay today, Statement x) {
    final t = x.text;
    final grows = switch (s) {
      HealthSubject(:final metric) => _grows(metric),
      _ => true,
    };
    final isOver = p.last.compareTo(today) < 0;
    final last = [
      for (final d in p.days)
        if (d.compareTo(today) < (grows ? 0 : 1)) d,
    ];
    final whole = p.previous.days;
    final before = isOver ? whole : whole.take(last.length).toList();
    // Which days those are, in words.
    final isWeek = p.first.addDays(7) == p.last.addDays(1);
    const names = [
      'January', 'February', 'March', 'April', 'May', 'June', 'July', //
      'August', 'September', 'October', 'November', 'December',
    ];
    final now = isWeek
        ? (isOver ? 'last week' : 'this week')
        : isOver
        ? 'in ${names[p.first.date.month - 1]}'
        : 'this month';
    final then = isWeek
        ? (isOver ? 'the week before' : 'last week')
        : names[p.previous.first.date.month - 1];
    expect(t, contains(now), reason: t);
    expect(t.contains('up to yesterday'), !isOver && grows, reason: t);
    if (!x.period.endsWith('/total')) {
      expect(t.toLowerCase(), contains(then.toLowerCase()), reason: t);
      final n = before.length;
      expect(
        t.contains('first ${n == 1 ? 'day' : '$n days'} of $then'),
        n < whole.length,
        reason: t,
      );
    }
    _saw('period ${isWeek ? 'week' : 'month'} ${isOver ? 'over' : 'now'}');
    _compare(
      s,
      x,
      before,
      last,
      isShort: last.length <= 14,
      isPeriod: true,
      isOver: isOver,
    );
  }

  void _compare(
    Subject s,
    Statement x,
    List<LocalDay> before,
    List<LocalDay> last, {
    required bool isShort,
    bool isPeriod = false,
    bool isOver = false,
  }) {
    final t = x.text;
    final counts = x.period.endsWith('/days');
    if (x.period.endsWith('/total')) {
      _saw('total');
      final all = [for (final d in last) ?_counted(s, d)];
      final sum = all.fold(0.0, (a, b) => a + b);
      _near(t.replaceFirst('You logged ', ''), sum, s, t);
      expect(t, contains('on ${_days(all.length)}.'));
      if (isPeriod) _saw('period total');
      return;
    }

    final sample = life.sample;
    final isYesNo = s is TrackerSubject && s.tracker.type == .yesNo;
    double? on(LocalDay d) {
      final v = _counted(s, d);
      if (!counts || isYesNo) return v;
      if (s is HealthSubject) {
        // A day without a workout, but with other readings, is a rest day.
        final had = sample.health.keys.where((d) => _counted(s, d) != null);
        if (v != null) return 1;
        final numbers = sample.health[d]?.keys.toSet() ?? {};
        numbers.removeAll([DayMetric.weight, DayMetric.bodyFat]);
        // A week or a month counts every day that the Fitbit was worn.
        final started =
            isPeriod && last.contains(d) || had.any((x) => x.compareTo(d) < 0);
        return started && numbers.isNotEmpty ? 0 : null;
      }
      // An empty day counts from the first day it was ever used.
      final used = [
        for (final e in life.sample.entries)
          if (s is TagSubject
              ? e.tags.contains(s.tag)
              : e.trackerId == (s as TrackerSubject).tracker.id)
            e.day,
      ]..sort();
      final made = s is TrackerSubject; // In 2020, long before.
      if (used.isEmpty || !made && d.compareTo(used.first) < 0) return null;
      return v == null ? 0 : 1;
    }

    List<DayValue> values(List<LocalDay> of) => [
      for (final d in of)
        if (on(d) case final v?) (day: d.daysSince(before.first), value: v),
    ];
    var (a, b) = (values(before), values(last));
    double average(List<DayValue> v) =>
        v.fold(0.0, (sum, d) => sum + d.value) / v.length;
    bool differs(List<DayValue> a, List<DayValue> b) =>
        Comparison(a, b).isClear(atLeast: 5);
    if (isYesNo && a.length + b.length > 0) {
      // All days, where one without an answer has no yes.
      List<DayValue> all(List<LocalDay> of) => [
        for (final d in of)
          (day: d.daysSince(before.first), value: on(d) ?? 0.0),
      ];
      final (c, d) = (all(before), all(last));
      if (![...a, ...b].any((v) => v.value == 0)) {
        _saw('only yes');
        expect(t, isNot(contains('with an answer')));
        (a, b) = (c, d);
      } else if (differs(a, b) || differs(c, d)) {
        final agree =
            a.isNotEmpty &&
            b.isNotEmpty &&
            (average(b) - average(a)) * (average(d) - average(c)) > 0 &&
            // Answered about as often, or a clear change either way.
            ((b.length / last.length - a.length / before.length).abs() <= .25 ||
                differs(c, d));
        if (!differs(a, b) || !agree) {
          _saw('unfair');
          expect(x.change, Change.tooEarly);
          expect(t, isNot(matches(r'\b(more|less) often\b')));
          if (a.isNotEmpty && b.isNotEmpty) {
            expect(t, contains('On the other days it could be either'));
          }
          return;
        }
      }
    }
    _saysLeftOut(s, [...before, ...last], t);
    expect(x.isMissing, a.isEmpty && b.isEmpty, reason: t);
    if (a.isEmpty || b.isEmpty) {
      _saw(x.isMissing ? 'missing' : 'one side');
      expect(x.change, Change.tooEarly);
      expect(t, isNot(matches(r'\b(more|less|higher|lower|longer|shorter)\b')));
      if (x.isMissing) {
        expect(t, matches('^(Nothing is|No day counts|You haven’t) '));
      }
      return;
    }
    final clear = Comparison(a, b).isClear(atLeast: 5);
    final early = a.length < 5 || b.length < 5;
    final done = [...a, ...b].where((v) => v.value == 1).length;
    final rare = isShort && (done <= 5 || a.length + b.length - done <= 5);
    if (counts && rare && clear) _saw('rare');
    final doubtful =
        counts && (Comparison(a, b).isDoubtful(atLeast: 5) || rare && clear);
    expect(t.contains('too few days to tell'), doubtful, reason: t);
    final Change wanted;
    if (counts) {
      int yes(List<DayValue> v) => v.where((d) => d.value == 1).length;
      String part(List<DayValue> v) =>
          'on ${yes(v) == 0 ? 'none' : yes(v)} of ${v.length} day';
      expect(t, matches('${part(b)}.*, and ${part(a)}'), reason: t);
      wanted = early || doubtful
          ? .tooEarly
          : !clear
          ? .same
          : average(b) > average(a)
          ? .up
          : .down;
      final now = isOver ? '' : ' now';
      expect(t.contains('more often$now,'), wanted == .up, reason: t);
      expect(t.contains('less often$now,'), wanted == .down, reason: t);
    } else {
      final m = RegExp(
        r'^On an average (?:day|night)(?: with (?:a workout|“.+?”))? .+?, '
        r'(.+?) \((\d+) \w+ \w+\)\. [^.]+?, it was (.+?) \((\d+) \w+ \w+\)\. '
        r'(.+)$',
      ).firstMatch(t);
      expect(m, isNotNull, reason: t);
      expect(int.parse(m![2]!), b.length, reason: t);
      expect(int.parse(m[4]!), a.length, reason: t);
      final shownNow = _near(m[1]!, average(b), s, t, beside: m[3]!);
      final shownThen = _near(m[3]!, average(a), s, t, beside: m[1]!);
      final gap = shownNow - shownThen;
      wanted = early
          ? .tooEarly
          : !clear || gap.abs() < 1e-6
          ? .same
          : gap > 0
          ? .up
          : .down;
      final now = isOver ? ',' : ' now,';
      final up = RegExp('^That is (.+) (higher|longer)$now');
      final down = RegExp('^That is (.+) (lower|shorter)$now');
      expect(up.hasMatch(m[5]!), wanted == .up, reason: t);
      expect(down.hasMatch(m[5]!), wanted == .down, reason: t);
      // The gap is exactly the one between the two numbers in the sentence.
      if ((up.firstMatch(m[5]!) ?? down.firstMatch(m[5]!)) case final g?) {
        expect(
          _read(_amount(g[1]!), s).$1,
          closeTo(gap.abs(), 1e-6),
          reason: t,
        );
      }
    }
    expect(x.change, wanted, reason: t);
    expect(
      t.contains(isOver ? 'too few days to compare' : 'too early'),
      wanted == .tooEarly && !doubtful,
      reason: t,
    );
    expect(t.contains('about the same'), wanted == .same, reason: t);
    if (doubtful) _saw('doubtful');
    _saw('${counts ? 'days' : 'averages'} ${wanted.name}');
  }
}

String _days(int n) => n == 1 ? '1 day' : '$n days';
