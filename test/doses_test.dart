import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/marking.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:flutter_test/flutter_test.dart';

final _made = DateTime.utc(2026, 1, 1);

Medicine medicine(String id, {int order = 0, bool remind = true}) => Medicine(
  id: id,
  name: id,
  dose: '1 tablet',
  remind: remind,
  stopped: false,
  sortOrder: order,
  createdAt: _made,
);

Schedule schedule(
  String medicine,
  List<String> times, {
  String first = '2026-01-01',
  String? last,
  Set<int> weekdays = const {1, 2, 3, 4, 5, 6, 7},
  String dose = '1 tablet',
}) => Schedule(
  id: '$medicine $first $times',
  medicineId: medicine,
  firstDay: LocalDay.parse(first),
  lastDay: last == null ? null : LocalDay.parse(last),
  times: [for (final t in times) ClockTime.parse(t)],
  weekdays: weekdays,
  dose: dose,
);

Dose dose(
  String medicine,
  String day,
  String due, [
  DoseStatus status = DoseStatus.taken,
]) => Dose(
  id: '$medicine $day $due',
  medicineId: medicine,
  day: LocalDay.parse(day),
  due: ClockTime.parse(due),
  status: status,
  at: _made,
  offsetMinutes: 0,
  createdAt: _made,
  updatedAt: _made,
);

void main() {
  // Saturday 26 December 2026.
  final today = LocalDay(2026, 12, 26);
  DateTime at(int d, int h, [int m = 0]) => DateTime.utc(2026, 12, d, h, m);

  List<DueDose> on(
    LocalDay day, {
    required DateTime now,
    List<Schedule>? schedules,
    List<Dose> doses = const [],
    List<Medicine>? medicines,
  }) => dosesOn(
    day,
    medicines: medicines ?? [medicine('a')],
    schedules:
        schedules ??
        [
          schedule('a', ['01:00', '09:00', '21:00']),
        ],
    doses: doses,
    now: now,
  );

  test('a dose goes from upcoming to due to not answered', () {
    DoseState nine(DateTime now) => on(today, now: now).first.state;
    expect(nine(at(26, 8, 59)), DoseState.upcoming);
    expect(nine(at(26, 9)), DoseState.due);
    // Still the same day after midnight, until 04:00.
    expect(nine(at(27, 3, 59)), DoseState.due);
    expect(nine(at(27, 4)), DoseState.missed);
  });

  test('a dose after midnight comes last, and belongs to the evening', () {
    final doses = on(today, now: at(26, 12));
    expect(doses.map((d) => '${d.due}'), ['09:00', '21:00', '01:00']);
    expect(doses.last.wall, at(27, 1));
    expect(
      on(today, now: at(27, 0, 59)).last.state,
      DoseState.upcoming,
      reason: '01:00 of Saturday is on Sunday by the calendar',
    );
    expect(on(today, now: at(27, 1)).last.state, DoseState.due);
  });

  test('a dose after midnight follows the weekday of the evening before', () {
    final saturdays = [
      schedule('a', ['01:00', '21:00'], weekdays: {DateTime.saturday}),
    ];
    List<String> due(LocalDay d) => [
      for (final x in on(d, now: at(26, 12), schedules: saturdays)) '${x.due}',
    ];
    expect(due(today), ['21:00', '01:00']);
    // The 01:00 that Saturday's calendar date begins with is Friday's.
    expect(due(today.addDays(-1)), isEmpty);
    expect(due(today.addDays(1)), isEmpty);
  });

  test('only days between the first and the last ask for a dose', () {
    final s = [
      schedule('a', ['09:00'], first: '2026-12-24', last: '2026-12-25'),
      schedule('a', ['10:00'], first: '2026-12-26'),
    ];
    List<String> due(int d) => [
      for (final x in on(LocalDay(2026, 12, d), now: at(28, 12), schedules: s))
        '${x.due}',
    ];
    expect(
      [for (var d = 23; d <= 27; d++) due(d)],
      [
        <String>[],
        ['09:00'],
        ['09:00'],
        ['10:00'],
        ['10:00'],
      ],
    );
  });

  test('every other day goes on over weeks and months', () {
    final s = Schedule(
      id: 's',
      medicineId: 'a',
      // Changed on a day without a dose, which must not shift the rhythm.
      firstDay: LocalDay(2026, 12, 25),
      times: const [ClockTime(9, 0)],
      weekdays: const {1, 2, 3, 4, 5, 6, 7},
      dose: '1 tablet',
      everyDays: 2,
      countFrom: LocalDay(2026, 12, 24),
    );
    expect(
      [
        for (var i = -2; i < 10; i++)
          if (appliesOn(s, today.addDays(i)))
            '${today.addDays(i)}'.substring(5),
      ],
      ['12-26', '12-28', '12-30', '01-01', '01-03'],
    );
  });

  test('an answer shows even when the schedule no longer has its time', () {
    final doses = on(
      today,
      now: at(26, 12),
      schedules: [
        schedule('a', ['21:00']),
      ],
      doses: [dose('a', '2026-12-26', '08:00')],
    );
    expect(doses.map((d) => (d.due, d.state)), [
      (const ClockTime(8, 0), DoseState.taken),
      (const ClockTime(21, 0), DoseState.upcoming),
    ]);
  });

  test('medicines at the same time keep their order', () {
    final doses = on(
      today,
      now: at(26, 12),
      medicines: [medicine('b'), medicine('a')],
      schedules: [
        schedule('a', ['09:00', '08:00']),
        schedule('b', ['09:00']),
      ],
    );
    expect(doses.map((d) => '${d.due} ${d.medicine.id}'), [
      '08:00 a',
      '09:00 b',
      '09:00 a',
    ]);
  });

  test('13 of 14: a dose not yet due does not count, unless answered', () {
    final s = [
      schedule('a', ['09:00', '21:00'], first: '2026-12-20'),
    ];
    List<Dose> all(int last) => [
      for (var d = 20; d <= last; d++)
        for (final t in ['09:00', '21:00'])
          if (!(d == 23 && t == '21:00')) dose('a', '2026-12-$d', t),
    ];
    DoseCount count(DateTime now, List<Dose> doses) => DoseCount([
      for (var i = 0; i < 7; i++)
        ...on(today.addDays(-i), now: now, schedules: s, doses: doses),
    ]);
    // Everything of today is still to come.
    final morning = count(at(26, 8), all(25));
    expect((morning.taken, morning.total), (11, 12));
    // At nine it is due, and not answered.
    final nine = count(at(26, 9), all(25));
    expect((nine.taken, nine.unanswered, nine.total), (11, 2, 13));
    // Tonight's, taken early, does count.
    final evening = count(at(26, 20), all(26));
    expect((evening.taken, evening.total, evening.percent), (13, 14, 92));
  });

  test('each day shows the dose of its own schedule', () {
    final schedules = [
      schedule('a', ['09:00'], last: '2026-12-24', dose: 'half'),
      schedule('a', ['09:00'], first: '2026-12-26', dose: 'two'),
    ];
    List<String> texts(int d, [List<Dose> doses = const []]) => [
      for (final x in on(
        LocalDay(2026, 12, d),
        now: at(26, 12),
        schedules: schedules,
        doses: doses,
      ))
        '${x.medicine.name} ${x.dose}',
    ];
    expect(texts(24), ['a half']);
    expect(texts(26), ['a two']);
    // An answer on a day that no schedule covers any more.
    expect(texts(25, [dose('a', '2026-12-25', '09:00')]), ['a half']);
  });

  test('one taken when needed shows on its day, and was never due', () {
    // On the 26th it changed from set times to "when needed".
    final s = [
      schedule('a', ['09:00', '11:00'], last: '2026-12-26'),
      schedule('a', [], first: '2026-12-26', dose: '500 mg'),
    ];
    final doses = on(
      today,
      now: at(26, 23),
      schedules: s,
      doses: [
        dose('a', '2026-12-26', '09:00'),
        dose('a', '2026-12-26', '10:10'),
        dose('a', '2026-12-26', '01:00'),
      ],
    );
    expect(
      [for (final d in doses) '${d.due} ${d.dose} ${d.asNeeded}'],
      [
        '09:00 1 tablet false',
        '10:10 500 mg true',
        '11:00 1 tablet false',
        '01:00 500 mg true',
      ],
    );
    final c = DoseCount(doses);
    expect((c.taken, c.unanswered, c.percent), (1, 1, 50));
    expect(openDoses(doses).map((d) => '${d.due}'), ['11:00']);
    expect(currentSchedule(s), s.last);
    expect(currentSchedule(s.reversed), s.last);
    // Reminders are for set times.
    expect(doseOn(today, s.reversed), '1 tablet');
    expect(neededDoseOn(today, s), '500 mg');
  });

  test('the next dose is found through gaps, last days and answers', () {
    final now = at(26, 12);
    String? next(List<Schedule> s, [List<Dose> doses = const []]) =>
        switch (nextDose(s, doses, now)) {
          null => null,
          (:final day, :final due) => '$day $due',
        };
    final daily = [
      schedule('a', ['09:00', '21:00', '01:00']),
    ];
    expect(next(daily), '2026-12-26 21:00');
    expect(
      next(daily, [
        dose('a', '2026-12-26', '21:00'),
        dose('a', '2026-12-26', '01:00'),
      ]),
      '2026-12-27 09:00',
    );
    expect(
      next([
        schedule('a', ['09:00'], first: '2027-02-01', weekdays: {7}),
      ]),
      '2027-02-07 09:00',
    );
    expect(
      next([
        schedule('a', ['09:00'], last: '2026-12-26'),
      ]),
      null,
    );
    expect(next([schedule('a', [])]), null);
  });

  test('skipped and not answered stay apart', () {
    final c = DoseCount(
      on(
        today,
        now: at(26, 23),
        doses: [
          dose('a', '2026-12-26', '09:00', DoseStatus.skipped),
          dose('a', '2026-12-26', '01:00'),
        ],
      ),
    );
    expect((c.taken, c.skipped, c.unanswered, c.percent), (1, 1, 1, 33));
  });

  test('100% means every dose, and nothing due is not 0%', () {
    final days = [
      for (var i = 1; i <= 100; i++)
        ...on(
          today.addDays(-i),
          now: at(26, 12),
          schedules: [
            schedule('a', ['09:00', '21:00']),
          ],
          doses: [
            for (var j = 1; j <= 100; j++) ...[
              dose('a', '${today.addDays(-j)}', '09:00'),
              if (j > 1) dose('a', '${today.addDays(-j)}', '21:00'),
            ],
          ],
        ),
    ];
    final c = DoseCount(days);
    expect((c.taken, c.total, c.percent), (199, 200, 99));
    expect(DoseCount(const []).percent, null);
  });
}
