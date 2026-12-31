import 'dart:math';

import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/period.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// Works out the numbers of a week or a month a second time, in the plainest
// way there is, from made-up logs, and compares them with what is shown. The
// examples with exact sentences are in period_test.dart.

/// Everything logged with one tracker, by date. Dates are text here, so that
/// nothing of the app's own arithmetic is used.
typedef _ByDate = Map<String, List<Entry>>;

String _date(DateTime d) => d.toIso8601String().substring(0, 10);

class _Case {
  _Case(this.seed) : random = Random(seed) {
    // Any day of two years with a leap day and two New Years.
    today = LocalDay(2027, 6, 1).addDays(random.nextInt(600));
    kind = PeriodKind.values[random.nextInt(2)];
    firstWeekday = random.nextInt(7);
    final about = Period.move(kind, today, -random.nextInt(3));
    period = kind == PeriodKind.week
        ? Period.week(about, firstWeekday: firstWeekday)
        : Period.month(about);

    // How often this person logs, from nearly never to always.
    final often = [.05, .3, .7, 1.0][random.nextInt(4)];
    final start = period.previous.first.addDays(-3);
    for (var day = start; day.compareTo(today) <= 0; day = day.addDays(1)) {
      for (final t in trackers) {
        while (random.nextDouble() < often) {
          final isWords = t.type == TrackerType.words;
          log.addAt(
            t,
            // By any clock, and often after midnight.
            day.wallAt(random.nextInt(24), random.nextInt(60)),
            offset: (random.nextInt(105) - 48) * 15,
            number: switch (t.type) {
              TrackerType.amount => (1 + random.nextInt(90000)) / 100,
              TrackerType.rating => 1.0 + random.nextInt(5),
              TrackerType.yesNo => random.nextInt(2).toDouble(),
              TrackerType.words => null,
            },
            words: isWords ? 'Dosa' : null,
            tags: isWords && random.nextBool() ? ['out'] : const [],
          );
          if (random.nextDouble() < .6) break;
        }
      }
      if (random.nextDouble() < often) {
        log.health[day] = {
          if (random.nextDouble() < .8)
            DayMetric.asleepMinutes: 200.0 + random.nextInt(400),
          if (random.nextDouble() < .8)
            DayMetric.steps: random.nextInt(30000).toDouble(),
          if (random.nextDouble() < .8)
            DayMetric.restingHeartRate: 45.0 + random.nextInt(40),
          if (random.nextDouble() < .4)
            DayMetric.exerciseMinutes: 1.0 + random.nextInt(120),
        };
      }
    }
  }

  final int seed;
  final Random random;
  final log = MadeUpLog();
  late final LocalDay today;
  late final PeriodKind kind;
  late final int firstWeekday;
  late final Period period;

  late final water = trackerOf(
    'water',
    TrackerType.amount,
    unit: 'ml',
    goalKind: GoalKind.atLeast,
    goal: 600,
  );
  late final coffee = trackerOf(
    'coffee',
    TrackerType.amount,
    unit: 'cup',
    goalKind: GoalKind.atMost,
    goal: 500,
  );
  late final tea = trackerOf('tea', TrackerType.amount, unit: 'glass');
  late final weight = trackerOf('weight', TrackerType.amount, unit: 'kg');
  late final mood = trackerOf('mood', TrackerType.rating);
  late final out = trackerOf('out', TrackerType.yesNo);
  late final meals = trackerOf('meals', TrackerType.words);
  late final trackers = [water, coffee, tea, weight, mood, out, meals];

  late final summary = PeriodSummary(
    period: period,
    today: today,
    trackers: trackers,
    entries: log.entries,
    health: log.health,
  );

  late final bool isOver =
      _date(period.last.date).compareTo(_date(today.date)) < 0;

  /// The dates of the period that have begun.
  late final List<String> dates = () {
    final found = <String>[];
    var d = period.first.date;
    while (!d.isAfter(period.last.date) && !d.isAfter(today.date)) {
      found.add(_date(d));
      d = d.add(const Duration(days: 1));
    }
    return found;
  }();

  /// Those that are over.
  List<String> get full => isOver ? dates : dates.sublist(0, dates.length - 1);

  _ByDate entriesOf(Tracker t) {
    final by = <String, List<Entry>>{};
    for (final e in log.entries.where((e) => e.trackerId == t.id)) {
      final wall = e.at.add(Duration(minutes: e.offsetMinutes));
      final date = _date(wall.subtract(const Duration(hours: 4)));
      by.putIfAbsent(date, () => []).add(e);
    }
    return by;
  }

  Figure? figure(String id) => [
    ...summary.ofTrackers,
    ...summary.ofHealth,
  ].where((f) => f.id == id).firstOrNull;

  @override
  String toString() =>
      'seed $seed: ${period.first} to ${period.last}, today $today';
}

double _sum(Iterable<double> of) => of.fold(0, (a, b) => a + b);
double _mean(Iterable<double> of) => _sum(of) / of.length;

/// What a shown average stands for, in the unit of the tracker.
double _read(String text) =>
    shownNumber(text) * (text.endsWith(' L') ? 1000 : 1);

/// "6 h 50 min" in minutes.
double _minutes(String text) {
  final h = RegExp(r'(\d+) h').firstMatch(text)?[1] ?? '0';
  final m = RegExp(r'(\d+) min').firstMatch(text)?[1] ?? '0';
  return double.parse(h) * 60 + double.parse(m);
}

void main() {
  final cases = [for (var seed = 0; seed < 400; seed++) _Case(seed)];

  test('the cases have weeks and months, over and not, full and empty', () {
    for (final kind in PeriodKind.values) {
      for (final isOver in [true, false]) {
        final some = cases.where((c) => c.kind == kind && c.isOver == isOver);
        expect(some.length, greaterThan(30));
        expect(some.any((c) => c.full.isEmpty), !isOver);
      }
    }
    expect({for (final c in cases) c.period.first.date.weekday}, hasLength(7));
  });

  test('averages go by the days with an entry, and never by today', () {
    for (final c in cases) {
      for (final t in [c.water, c.coffee, c.tea, c.weight, c.mood]) {
        final by = c.entriesOf(t);
        double valueOn(String date) {
          final numbers = [for (final e in by[date]!) e.number!];
          return switch (t) {
            _ when t == c.mood => _mean(numbers),
            _ when t == c.weight =>
              (by[date]!..sort((a, b) => a.at.compareTo(b.at))).last.number!,
            _ => _sum(numbers),
          };
        }

        final reason = '${t.name}, $c';
        final f = c.figure('tracker:${t.id}');
        expect(f != null, c.dates.any(by.containsKey), reason: reason);
        if (f == null) continue;
        // A reading of today is final. All else still grows.
        final counted = [
          for (final d in t == c.weight ? c.dates : c.full)
            if (by.containsKey(d)) d,
        ];
        final expected = counted.isEmpty
            ? valueOn(c.dates.last)
            : _mean(counted.map(valueOn));
        // Rounded like the average before, so that the two can be compared.
        final all = c.period.previous.days;
        final before = [
          for (final d in all.take(
            c.isOver
                ? all.length
                : t == c.weight
                ? c.dates.length
                : c.full.length,
          ))
            if (by.containsKey('$d')) valueOn('$d'),
        ];
        final step = switch (counted.isEmpty || before.isEmpty
            ? expected
            : max(expected, _mean(before))) {
          >= 1000 when t == c.water => 10,
          >= 100 => 1,
          >= 1 => .1,
          _ => .01,
        };
        expect(
          _read(f.big.$1),
          closeTo(expected, step * .5 + 1e-6),
          reason: '${f.big} $reason',
        );
        if (counted.isEmpty) {
          expect(f.big.$2, anyOf('today', 'of 5', isNull), reason: reason);
        }

        // On how many days a goal was met.
        if (t.goalValue case final goal?) {
          final met = counted
              .where(
                (d) => t == c.water
                    ? valueOn(d) >= goal - 1e-9
                    : valueOn(d) <= goal + 1e-9,
              )
              .length;
          expect(
            (f as AverageFigure).goalDays,
            counted.isEmpty ? null : (met, counted.length),
            reason: reason,
          );
        }

        // Every day of the period has a mark, with that day alone.
        expect(
          [for (final m in f.marks) '${m.day}'],
          [for (final d in c.period.days) '$d'],
        );
        for (final (i, m) in f.marks.indexed) {
          final date = '${m.day}';
          expect(m.isFuture, i >= c.dates.length, reason: reason);
          expect(m.isToday, date == '${c.today}', reason: reason);
          if (by.containsKey(date) && !m.isFuture) {
            expect(m.value, closeTo(valueOn(date), 1e-6), reason: reason);
          } else {
            expect(m.value, isNull, reason: reason);
          }
          expect(m.height, inInclusiveRange(0, 1), reason: reason);
          expect(m.step, inInclusiveRange(0, 3), reason: reason);
        }
      }
    }
  });

  test('a higher day never has a lower bar or a paler colour', () {
    for (final c in cases) {
      for (final f in c.summary.choices) {
        final marks = [
          for (final m in f.marks)
            if (m.value != null) m,
        ]..sort((a, b) => a.value!.compareTo(b.value!));
        for (var i = 1; i < marks.length; i++) {
          final reason = '${f.name}, $c';
          final (low, high) = (marks[i - 1], marks[i]);
          expect(high.height, greaterThanOrEqualTo(low.height), reason: reason);
          expect(high.step, greaterThanOrEqualTo(low.step), reason: reason);
        }
      }
    }
  });

  test('yes days, words and all things logged are counted', () {
    for (final c in cases) {
      final yes = c.entriesOf(c.out);
      if (c.figure('tracker:out') case final f?) {
        if (c.full.any(yes.containsKey)) {
          final days = c.full.where(
            (d) => yes[d]?.any((e) => e.number == 1) ?? false,
          );
          expect(shownNumber(f.big.$1), days.length, reason: '$c');
        }
      }
      final words = c.entriesOf(c.meals);
      if (c.figure('tracker:meals') case final f?) {
        if (c.full.any(words.containsKey)) {
          final n = _sum([
            for (final d in c.full) (words[d]?.length ?? 0) * 1.0,
          ]);
          expect(f.big, ('${n.toInt()}', 'logged'), reason: '$c');
          final tagged = c.full
              .expand((d) => words[d] ?? const <Entry>[])
              .where((e) => e.tags.contains('out'))
              .length;
          expect(f.lines.where((l) => l.contains('out')), switch (tagged) {
            0 => isEmpty,
            1 => ['Tags: out'],
            _ => ['Often: out'],
          }, reason: '$c');
        }
      }
      // Here today counts, as it is about things and not about days.
      var things = 0;
      for (final date in c.dates) {
        final n = [
          for (final t in c.trackers) c.entriesOf(t)[date]?.length ?? 0,
        ].fold(0, (a, b) => a + b);
        expect(c.summary.loggedOn(LocalDay.parse(date)), n, reason: '$date $c');
        things += n;
      }
      final all = c.summary.choices.first;
      if (things > 0) {
        expect(shownNumber(all.big.$1), things, reason: '$c');
        expect(all.title, contains(things == 1 ? '1 thing ' : ' things '));
      }
      expect(c.summary.loggedOn(c.period.first.addDays(-1)), 0);
      expect(c.summary.loggedOn(c.period.last.addDays(1)), 0);
    }
  });

  test('sleep counts up to this morning, steps and workouts not', () {
    for (final c in cases) {
      List<double> values(DayMetric m, List<String> dates) => [
        for (final d in dates) ?c.log.health[LocalDay.parse(d)]?[m],
      ];
      Figure? figure(DayMetric m) => c.figure('health:${m.code}');

      final nights = values(DayMetric.asleepMinutes, c.dates);
      final sleep = figure(DayMetric.asleepMinutes);
      expect(sleep != null, nights.isNotEmpty, reason: '$c');
      expect(c.summary.ofSleep, same(sleep));
      if (sleep != null) {
        expect(
          _minutes(sleep.big.$1),
          closeTo(_mean(nights), .5 + 1e-6),
          reason: '${sleep.big} $c',
        );
      }
      final steps = values(DayMetric.steps, c.full);
      if (steps.isNotEmpty) {
        expect(
          shownNumber(figure(DayMetric.steps)!.big.$1),
          closeTo(_mean(steps), .5 + 1e-6),
          reason: '$c',
        );
      }
      final workouts = values(DayMetric.exerciseMinutes, c.full);
      if (workouts.isNotEmpty) {
        expect(
          _minutes(figure(DayMetric.exerciseMinutes)!.big.$1),
          _sum(workouts),
          reason: '$c',
        );
      }
    }
  });

  test('an unfinished period is set next to as many days before', () {
    var compared = 0;
    for (final c in cases.where((c) => !c.isOver && c.full.isNotEmpty)) {
      final f = c.figure('tracker:tea');
      final by = c.entriesOf(c.tea);
      if (f == null || !c.full.any(by.containsKey)) continue;
      final before = [
        for (final d in c.period.previous.days.take(c.full.length))
          if (by['$d'] case final entries?)
            _sum([for (final e in entries) e.number!]),
      ];
      // Next to "On 3 of 7 days", "9 glasses in all" and "Today so far: 1".
      final line = f.lines
          .where((l) => !l.startsWith(RegExp('On |Today ')))
          .where((l) => !l.endsWith(' in all'))
          .singleOrNull;
      expect(line != null, before.isNotEmpty, reason: '${f.lines} $c');
      if (line == null) continue;
      compared++;
      final shown = shownNumber(line.split(': ').last);
      final average = _mean(before);
      expect(
        shown,
        closeTo(average, average >= 100 ? .51 : .051),
        reason: '$line $c',
      );
    }
    expect(compared, greaterThan(20));
  });

  test('every text reads well, however much or little there is', () {
    for (final c in cases) {
      final p = c.summary;
      expectReadable(p.headline, '$c');
      expect(p.headline, isNot(endsWith('.')));
      expectReadable(p.noteFor(p.ofTrackers), '$c');
      expectReadable(p.noteFor(p.ofHealth), '$c');
      expectReadable(p.period.dates(c.today), '$c');
      for (final f in p.choices) {
        final reason = '${f.name}, $c';
        for (final text in [
          f.big.$1,
          f.big.$2,
          f.title,
          ...f.lines,
          f.ends?.$1,
          f.ends?.$2,
          for (final m in f.marks) ...[m.short, m.spoken],
        ]) {
          expectReadable(text, reason);
        }
      }
      if (p.moodDays case (:final best, :final hardest)) {
        for (final d in [best, hardest]) {
          expectReadable(d.title, '$c');
          expectReadable(d.detail, '$c');
        }
        expect(
          shownNumber(best.detail.split(' ')[1]),
          greaterThanOrEqualTo(shownNumber(hardest.detail.split(' ')[1])),
        );
      }
    }
  });

  test('before the first day is over, nothing is divided by it', () {
    final day = LocalDay(2027, 2, 1); // A Monday, and the first of the month.
    for (final period in [
      Period.week(day, firstWeekday: DateTime.monday),
      Period.month(day),
    ]) {
      final log = MadeUpLog();
      final trackers = [
        for (final type in TrackerType.values) trackerOf(type.name, type),
      ];
      for (final t in trackers) {
        for (final d in [day, day.addDays(-3)]) {
          final isWords = t.type == TrackerType.words;
          log.add(
            t,
            d,
            number: isWords ? null : 1,
            words: isWords ? 'x' : null,
          );
        }
      }
      log.health[day] = {for (final m in DayMetric.values) m: 10};
      final p = PeriodSummary(
        period: period,
        today: day,
        trackers: trackers,
        entries: log.entries,
        health: log.health,
      );
      for (final f in p.choices) {
        for (final text in [f.title, ...f.lines]) {
          expectReadable(text, '${period.kind} ${f.name}');
          expect(text, isNot(contains('0 of 0')));
        }
      }
      expectReadable(p.headline, '${period.kind}');
    }
  });

  test('the best day is the one with the highest average mood', () {
    var found = 0;
    for (final c in cases) {
      final by = c.entriesOf(c.mood);
      final days = {
        for (final d in c.full)
          if (by[d] case final own?) d: _mean([for (final e in own) e.number!]),
      };
      final reason = '$days, $c';
      final told = c.summary.moodDays;
      expect(
        told != null,
        days.length >= 3 && days.values.toSet().length > 1,
        reason: reason,
      );
      if (told == null) continue;
      found++;
      for (final (mood, value) in [
        (told.best, days.values.reduce(max)),
        (told.hardest, days.values.reduce(min)),
      ]) {
        expect(
          shownNumber(mood.detail.split(' ')[1]),
          closeTo(value, .051),
          reason: reason,
        );
        final on = [
          for (final MapEntry(:key, value: v) in days.entries)
            if (v == value) key,
        ];
        // One day can be opened, several can't.
        expect('${mood.day}', on.length == 1 ? on.single : 'null');
      }
    }
    expect(found, greaterThan(50));
  });

  test('the line about today names a reading the way you wrote it', () {
    final day = LocalDay(2026, 12, 24);
    final water = trackerOf('water', TrackerType.amount);
    String? note(String name) {
      final t = trackerOf('t', TrackerType.amount, name: name, unit: 'kg');
      final log = MadeUpLog()
        ..add(t, day, number: 24)
        ..add(t, day.addDays(-1), number: 24)
        ..add(water, day, number: 1);
      final p = PeriodSummary(
        period: Period.week(day, firstWeekday: DateTime.monday),
        today: day,
        trackers: [t, water],
        entries: log.entries,
        health: const {},
      );
      return p.noteFor(p.ofTrackers);
    }

    expect(note('Weight'), 'Up to yesterday, except weight');
    expect(note('BMI'), 'Up to yesterday, except BMI');
    expect(note('Weight of Asha'), 'Up to yesterday, except weight of Asha');
  });
}
