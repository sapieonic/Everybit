import 'dart:math';

import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wall_clocks.dart';

// Months with made-up medicines, minute by minute on a real zone's clock. What
// is due is worked out here by itself, in plain numbers of days, and never with
// the rules of the app: a mistake in those would hide itself.

/// One way of taking a medicine, for the days from [from] to [to].
class _Rule {
  _Rule(
    this.from,
    this.times, {
    this.to,
    this.weekdays = const {1, 2, 3, 4, 5, 6, 7},
    this.every,
    required this.dose,
  });

  final int from;
  int? to;

  /// Minutes after midnight.
  final Set<int> times;
  final Set<int> weekdays;

  /// Every so many days, counted from a day.
  final ({int days, int since})? every;
  final String dose;

  bool asksOn(int day) =>
      day >= from &&
      (to == null || day <= to!) &&
      weekdays.contains(weekdayOf(day)) &&
      (every == null || (day - every!.since) % every!.days == 0);

  Schedule row(String medicine, int i) => Schedule(
    id: '$medicine/$i',
    medicineId: medicine,
    firstDay: dayAt(from),
    lastDay: to == null ? null : dayAt(to!),
    times: [for (final t in times) ClockTime(t ~/ 60, t % 60)],
    weekdays: weekdays,
    dose: dose,
    everyDays: every?.days,
    countFrom: every == null ? null : dayAt(every!.since),
  );
}

class _Medicine {
  _Medicine(this.id);
  final String id;
  final rules = <_Rule>[];
  bool stopped = false, remind = true;

  /// The dose at [minute] of [day], or null when none is due then.
  String? due(int day, int minute) => [
    for (final r in rules)
      if (r.asksOn(day) && r.times.contains(minute)) r.dose,
  ].firstOrNull;

  Medicine get row => Medicine(
    id: id,
    name: 'Medicine $id',
    dose: rules.last.dose,
    remind: remind,
    stopped: stopped,
    sortOrder: 0,
    createdAt: DateTime.utc(2026),
  );
}

typedef _DoseOf = ({String medicine, int day, int minute});

/// An alarm in the phone, which knows only moments.
typedef _Alarm = ({Reminder reminder, DateTime setFor, DateTime moment});

class _Life {
  _Life(this.clock, this.now);
  final WallClock clock;

  /// The moment it is.
  DateTime now;
  String zoneName = 'home';
  Duration east = Duration.zero;

  final medicines = <_Medicine>[];
  final answered = <_DoseOf>{};
  final alarms = <int, _Alarm>{};

  /// Every reminder that came, with what the clock showed.
  final came = <({_DoseOf dose, DateTime wall, Reminder reminder})>[];
  int most = 0;

  DateTime get wall => clock.wallAt(now).add(east);
  int get today => indexOf(LocalDay.ofWall(wall));
  DateTime _momentOf(DateTime wall) => clock.momentOf(wall.subtract(east));

  List<Schedule> get schedules => [
    for (final m in medicines)
      for (final (i, r) in m.rules.indexed) r.row(m.id, i),
  ];
  List<Dose> get doses => [
    for (final a in answered)
      Dose(
        id: '$a',
        medicineId: a.medicine,
        day: dayAt(a.day),
        due: ClockTime(a.minute ~/ 60, a.minute % 60),
        status: a.minute.isEven ? DoseStatus.taken : DoseStatus.skipped,
        at: now,
        offsetMinutes: 0,
        createdAt: now,
        updatedAt: now,
      ),
  ];

  void _show(Reminder r) {
    final day = indexOf(r.dayShownAt(wall));
    came.add((
      dose: (
        medicine: r.medicineId,
        day: day,
        minute: r.due.hour * 60 + r.due.minute,
      ),
      wall: wall,
      reminder: r,
    ));
  }

  /// The phone alone, until [to].
  void waitUntil(DateTime to) {
    while (true) {
      final next = alarms.entries
          .where((a) => !a.value.moment.isAfter(to))
          .fold<MapEntry<int, _Alarm>?>(
            null,
            (a, b) =>
                a == null || b.value.moment.isBefore(a.value.moment) ? b : a,
          );
      if (next == null) break;
      final (:reminder, :setFor, :moment) = next.value;
      now = moment;
      _show(reminder);
      if (reminder.repeats) {
        final week = setFor.add(const Duration(days: 7));
        alarms[next.key] = (
          reminder: reminder,
          setFor: week,
          moment: _momentOf(week),
        );
      } else {
        alarms.remove(next.key);
      }
    }
    now = to;
  }

  /// What the app does each time it runs.
  void sync() {
    final scheduled = [
      for (final MapEntry(key: id, value: a) in alarms.entries)
        ScheduledReminder(
          id: id,
          reminder: a.reminder,
          zone: zoneName,
          exact: true,
          setFor: a.setFor,
        ),
    ];
    final rows = [for (final m in medicines) m.row];
    final missed = missedReminders(
      scheduled: scheduled,
      // Those of a day that is over have left the screen.
      shown: [
        for (final c in came)
          if (c.dose.day >= today) (id: 0, reminder: c.reminder),
      ],
      medicines: rows,
      schedules: schedules,
      doses: doses,
      now: wall,
    );
    missed.values.forEach(_show);
    final wanted = planReminders(
      medicines: rows,
      schedules: schedules,
      doses: doses,
      now: wall,
    );
    final changes = ReminderChanges.between(
      wanted: wanted,
      scheduled: scheduled,
      shown: const [],
      zone: zoneName,
      exact: true,
      now: wall,
      all: true,
    );
    changes.cancel.forEach(alarms.remove);
    for (final MapEntry(key: id, value: r) in changes.schedule.entries) {
      // As the phone finds it: the next time the clock and the calendar match.
      var at = DateTime.utc(
        wall.year,
        wall.month,
        wall.day,
        r.due.hour,
        r.due.minute,
      );
      bool matches() {
        if (!at.isAfter(wall)) return false;
        final night = r.due.hour < 4 ? 1 : 0;
        return r.repeats
            ? (at.weekday - night - 1) % 7 + 1 == r.weekday
            : indexOf(LocalDay(at.year, at.month, at.day)) - night ==
                  indexOf(r.day!);
      }

      for (var i = 0; !matches(); i++) {
        if (i > 400) throw StateError('$r never comes');
        at = at.add(const Duration(days: 1));
      }
      alarms[id] = (reminder: r, setFor: at, moment: _momentOf(at));
    }
    most = max(most, alarms.length);
    expect(alarms.length, wanted.length);
    // Android's 500, without the most that the evening reminder can have.
    expect(alarms.length, lessThanOrEqualTo(500 - 14));
  }
}

/// The doses whose time comes when the clock goes from [from] to [to].
Iterable<(_DoseOf, String, DateTime)> _dueBetween(
  _Medicine m,
  DateTime from,
  DateTime to,
) sync* {
  final first = indexOf(LocalDay.ofWall(from)) - 1;
  final last = indexOf(LocalDay.ofWall(to)) + 1;
  final minutes = {for (final r in m.rules) ...r.times};
  for (var day = first; day <= last; day++) {
    for (final minute in minutes) {
      final dose = m.due(day, minute);
      if (dose == null) continue;
      final at = wallOf(day, minute);
      if (at.isAfter(from) && !at.isAfter(to)) {
        yield ((medicine: m.id, day: day, minute: minute), dose, at);
      }
    }
  }
}

const _minutes = [0, 30, 150, 179, 239, 240, 241, 540, 720, 1260, 1439];

_Rule _any(Random random, int from) {
  Set<T> some<T>(Iterable<T> all, int most) =>
      ([...all]..shuffle(random)).take(1 + random.nextInt(most)).toSet();
  final isCourse = random.nextInt(3) == 0;
  final every = random.nextInt(3) == 0 ? 2 : null;
  return _Rule(
    from,
    // Now and then only when needed: no times at all.
    random.nextInt(8) == 0 ? {} : some(_minutes, 4),
    to: isCourse ? from + random.nextInt(100) : null,
    weekdays: every != null || random.nextBool()
        ? const {1, 2, 3, 4, 5, 6, 7}
        : some(const [1, 2, 3, 4, 5, 6, 7], 7),
    every: every == null
        ? null
        : (days: every, since: from + random.nextInt(2)),
    dose: '${1 + random.nextInt(9)} drops',
  );
}

void main() {
  // Nine months each, with a change of year, a 29 February, and the clocks
  // going forward and back, by one hour or by half of one.
  for (final (city, start) in [
    ('Europe/Berlin', LocalDay(2026, 9, 14)),
    ('America/New_York', LocalDay(2027, 10, 2)),
    ('Australia/Lord_Howe', LocalDay(2027, 9, 1)),
    ('Asia/Kolkata', LocalDay(2027, 11, 20)),
    ('Africa/Cairo', LocalDay(2026, 9, 1)),
  ]) {
    test('$city: each dose that is due has one reminder, and nothing else', () {
      final clock = WallClock(city);
      var rang = 0, silenced = 0;
      for (var seed = 0; seed < 8; seed++) {
        final random = Random(seed);
        final first = indexOf(start);
        final life = _Life(clock, clock.momentOf(wallOf(first, 6 * 60)));
        for (var i = 0; i < 4; i++) {
          life.medicines.add(_Medicine('$i')..rules.add(_any(random, first)));
        }
        life.sync();
        final expected = <_DoseOf, (String, DateTime)>{};
        while (life.today < first + 270) {
          // Some hours, or some weeks without the app.
          final before = life.wall;
          final minutes = random.nextInt(10) == 0
              ? random.nextInt(54 * 24 * 60)
              : 1 + random.nextInt(20 * 60);
          var to = life.now.add(Duration(minutes: minutes, seconds: 30));
          // When the clock shows an hour for the second time, a dose of that
          // hour is again "still to come". That is a choice of the app.
          while (clock.isRepeating(to)) {
            to = to.add(const Duration(hours: 1));
          }
          life.waitUntil(to);
          for (final m in life.medicines) {
            if (m.stopped || !m.remind) continue;
            for (final (dose, words, at) in _dueBetween(m, before, life.wall)) {
              if (!life.answered.contains(dose)) expected[dose] = (words, at);
            }
          }
          final today = life.today;
          switch (random.nextInt(9)) {
            case 0:
              // A change that starts tomorrow, as today stays as it was.
              final m = life.medicines[random.nextInt(4)];
              if (m.stopped) break;
              m.rules.removeWhere((r) => r.from > today);
              for (final r in m.rules) {
                r.to = min(r.to ?? today, today);
              }
              m.rules.add(_any(random, today + 1));
            case 1:
              life.medicines[random.nextInt(4)].stopped = true;
            case 2:
              for (final m in life.medicines) {
                m.stopped = false;
              }
            case 3:
              life.medicines[random.nextInt(4)].remind = random.nextInt(3) > 0;
            default:
              // Answer some of today, also ahead of their time.
              for (final m in life.medicines) {
                for (final minute in _minutes) {
                  if (m.due(today, minute) != null && random.nextInt(3) == 0) {
                    life.answered.add((
                      medicine: m.id,
                      day: today,
                      minute: minute,
                    ));
                    if (wallOf(today, minute).isAfter(life.wall)) silenced++;
                  }
                }
              }
          }
          life.sync();
          for (final c in life.came) {
            expected[c.dose] ??= ('not due', c.wall);
          }
        }
        final heard = <_DoseOf, int>{};
        for (final (:dose, :wall, :reminder) in life.came) {
          heard.update(dose, (n) => n + 1, ifAbsent: () => 1);
          final where = '$city, seed $seed: $reminder at $wall';
          final (words, due) = expected[dose]!;
          expect(reminder.dose, words, reason: where);
          // On the minute, or up to an hour later where that minute is left
          // out when the clocks go forward.
          final late = wall.difference(due).inMinutes;
          expect(
            late,
            clock.isSkipped(due) ? inInclusiveRange(0, 60) : 0,
            reason: where,
          );
          expect(
            reminder.text,
            startsWith('Due ${weekdayNames[due.weekday - 1]} at '),
            reason: where,
          );
        }
        expect(heard, {
          for (final d in expected.keys) d: 1,
        }, reason: '$city, seed $seed');
        rang += heard.length;
      }
      expect(rang, greaterThan(3000));
      expect(silenced, greaterThan(200));
    });
  }

  test('flights lose only doses of a day that is over, and repeat none', () {
    final clock = WallClock('Asia/Kolkata');
    var flights = 0, jumped = 0;
    for (var seed = 0; seed < 25; seed++) {
      final random = Random(seed), first = indexOf(LocalDay(2026, 11, 20));
      final life = _Life(clock, clock.momentOf(wallOf(first, 6 * 60)));
      for (var i = 0; i < 3; i++) {
        life.medicines.add(
          _Medicine('$i')
            ..rules.add(
              _Rule(
                first,
                {
                  ...([..._minutes]..shuffle(random)).take(3),
                },
                every: i == 0 ? (days: 2, since: first) : null,
                dose: '$i drops',
              ),
            ),
        );
      }
      life.sync();
      final expected = <_DoseOf>[];
      while (life.today < first + 60) {
        final before = life.wall;
        life.waitUntil(
          life.now.add(Duration(minutes: 1 + random.nextInt(900), seconds: 30)),
        );
        for (final m in life.medicines) {
          for (final (dose, _, _) in _dueBetween(m, before, life.wall)) {
            if (!life.answered.contains(dose)) expected.add(dose);
          }
        }
        // Everything that came is answered, so none of it is still to come when
        // the clock goes back.
        life.answered.addAll([for (final c in life.came) c.dose]);
        if (random.nextInt(4) == 0) {
          flights++;
          final from = life.wall;
          life
            ..east += Duration(minutes: 30 * (random.nextInt(42) - 20))
            ..zoneName = 'zone $flights';
          for (final m in life.medicines) {
            for (final (dose, _, _) in _dueBetween(m, from, life.wall)) {
              // The clock went over it. Last night's is no longer of any use.
              if (dose.day != life.today || life.answered.contains(dose)) {
                continue;
              }
              jumped++;
              expected.add(dose);
            }
          }
        }
        life.sync();
      }
      expect(
        [for (final c in life.came) '${c.dose}']..sort(),
        [for (final d in expected) '$d']..sort(),
        reason: 'seed $seed',
      );
    }
    expect(flights, greaterThan(200));
    expect(jumped, greaterThan(50));
  });

  test('a course ends on its last day, also when you never open the app', () {
    final clock = WallClock('Europe/Berlin');
    final first = indexOf(LocalDay(2026, 9, 14));
    // Up to the eight weeks that single alarms reach, as they then need no
    // help. A longer one may go on, but must not stop early.
    for (final days in [1, 2, 6, 7, 8, 13, 49, 50, 55, 56, 57, 63, 64, 100]) {
      for (final weekdays in const [
        {1, 2, 3, 4, 5, 6, 7},
        {1, 4},
      ]) {
        final last = first + days - 1;
        final life = _Life(clock, clock.momentOf(wallOf(first, 6 * 60)));
        final m = _Medicine('a')
          ..rules.add(
            _Rule(
              first,
              {30, 540},
              to: last,
              weekdays: weekdays,
              dose: '1 drop',
            ),
          );
        life
          ..medicines.add(m)
          ..sync()
          ..waitUntil(life.now.add(const Duration(days: 200)));
        final came = [for (final c in life.came) (c.dose.day, c.dose.minute)];
        expect(came.where((d) => d.$1 <= last), [
          for (var d = first; d <= last; d++)
            if (weekdays.contains(weekdayOf(d))) ...[(d, 540), (d, 30)],
        ], reason: '$days days on $weekdays');
        if (days <= weeksAhead * 7) {
          expect(came.last.$1, lessThanOrEqualTo(last), reason: '$days days');
        }
      }
    }
  });

  test('as many doses as you can add still fit, with a week to spare', () {
    final clock = WallClock('Europe/Berlin');
    for (var seed = 0; seed < 60; seed++) {
      final random = Random(seed);
      final first = indexOf(LocalDay(2026, 12, 1)) + random.nextInt(60);
      final life = _Life(
        clock,
        clock.momentOf(wallOf(first, 240 + random.nextInt(1439))),
      );
      // One kind for all, or a mix. All courses that end soon need the most.
      final kind = random.nextInt(5);
      for (var left = maxTimesADay; left > 0;) {
        final n = min(left, 1 + random.nextInt(8));
        left -= n;
        final m = _Medicine('m$left');
        final how = switch (kind) {
          3 => random.nextInt(3),
          4 => left > 10 ? 1 : 2,
          _ => kind,
        };
        m.rules.add(
          _Rule(
            first - 30,
            {
              for (var i = 0; i < n; i++)
                (random.nextInt(1440 ~/ n) + i * (1440 ~/ n)),
            },
            to: how == 1 ? first + random.nextInt(kind == 4 ? 20 : 60) : null,
            every: how == 2 ? (days: 2, since: first - 30) : null,
            dose: '1 drop',
          ),
        );
        life.medicines.add(m);
        for (final minute in m.rules.first.times) {
          if (random.nextBool() && m.due(first, minute) != null) {
            life.answered.add((medicine: m.id, day: first, minute: minute));
          }
        }
      }
      life.sync();
      final before = life.wall;
      life.waitUntil(life.now.add(const Duration(days: 7)));
      expect(
        [for (final c in life.came) '${c.dose}']..sort(),
        [
          for (final m in life.medicines)
            for (final (dose, _, _) in _dueBetween(m, before, life.wall))
              if (!life.answered.contains(dose)) '$dose',
        ]..sort(),
        reason: 'seed $seed',
      );
      // Later ones may be missing without the app. The only ones that may come
      // for nothing are those after a course that was not in its last week yet,
      // as the README says.
      life.waitUntil(life.now.add(const Duration(days: 60)));
      for (final c in life.came) {
        final m = life.medicines.firstWhere((m) => m.id == c.dose.medicine);
        final last = m.rules.single.to;
        expect(
          m.due(c.dose.day, c.dose.minute) != null ||
              last != null && last >= first + 7 && c.dose.day > last,
          isTrue,
          reason: 'seed $seed: ${c.reminder} at ${c.wall}',
        );
      }
    }
  });

  test(
    'a day has just the doses that are due on it, and the next is found',
    () {
      final clock = WallClock('Asia/Kolkata');
      for (var seed = 0; seed < 40; seed++) {
        final random = Random(seed), first = indexOf(LocalDay(2027, 12, 1));
        final life = _Life(clock, clock.momentOf(wallOf(first, 600)));
        final m = _Medicine('a')..rules.add(_any(random, first));
        while (m.rules.last.from < first + 90) {
          final from = m.rules.last.from + 1 + random.nextInt(40);
          m.rules.last.to = min(m.rules.last.to ?? from, from - 1);
          m.rules.add(_any(random, from));
        }
        life.medicines.add(m);
        final all = [
          for (var day = first; day < first + 700; day++)
            for (final minute in [
              // In the order of the day: 23:59 comes before 00:00.
              ..._minutes.where((x) => x >= 240),
              ..._minutes.where((x) => x < 240),
            ])
              if (m.due(day, minute) case final dose?)
                (day: day, minute: minute, dose: dose),
        ];
        for (var i = 0; i < 30; i++) {
          final day = first + random.nextInt(130);
          final now = wallOf(day, random.nextInt(1440));
          life.answered.clear();
          for (final d in all) {
            if (d.day == day && random.nextInt(3) == 0) {
              life.answered.add((medicine: 'a', day: day, minute: d.minute));
            }
          }
          final reason = 'seed $seed, ${dayAt(day)}, at $now';
          String write(int day, ClockTime due) =>
              '${dayAt(day)} ${due.hour * 60 + due.minute}';
          final shown = dosesOn(
            dayAt(day),
            medicines: [m.row],
            schedules: life.schedules,
            doses: life.doses,
            now: now,
          );
          expect(
            [
              for (final d in shown)
                '${write(indexOf(d.day), d.due)} ${d.dose}',
            ],
            [
              for (final d in all)
                if (d.day == day) '${dayAt(d.day)} ${d.minute} ${d.dose}',
            ],
            reason: reason,
          );
          final next = nextDose(life.schedules, life.doses, now);
          final wanted = all
              .where(
                (d) =>
                    wallOf(d.day, d.minute).isAfter(now) &&
                    !life.answered.contains((
                      medicine: 'a',
                      day: d.day,
                      minute: d.minute,
                    )),
              )
              .firstOrNull;
          expect(
            next == null ? null : write(indexOf(next.day), next.due),
            wanted == null ? null : '${dayAt(wanted.day)} ${wanted.minute}',
            reason: reason,
          );
        }
      }
    },
  );
}
