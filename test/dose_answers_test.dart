import 'dart:math';

import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/dose_facts.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wall_clocks.dart';

// What Explain says about your doses, counted here again from the list of what
// happened.

Medicine _medicine(String name) => Medicine(
  id: name,
  name: name,
  dose: '1 tablet',
  remind: true,
  stopped: false,
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
);

void main() {
  final today = LocalDay(2027, 1, 5); // A Tuesday.
  final now = DateTime.utc(2027, 1, 5, 15);

  test('counts are those of the days that were asked about', () {
    // Weeks start on Sunday here, 3 January.
    final asked = {
      'Did I take Amlong today?': (0, 0),
      'Did I take Amlong yesterday?': (1, 1),
      'How many Amlong did I take?': (6, 0),
      'How many Amlong did I take this week?': (2, 0),
      'How many Amlong did I take last week?': (9, 3),
      'How many Amlong did I take in the last 28 days?': (27, 0),
      'How many Amlong did I take this month?': (4, 0),
      'How many Amlong did I take last month?': (35, 5),
    };
    for (var seed = 0; seed < 30; seed++) {
      final random = Random(seed);
      final medicines = [_medicine('Amlong'), _medicine('Eltroxin')];
      const times = [ClockTime(9, 0), ClockTime(21, 0), ClockTime(1, 0)];
      final schedules = [
        for (final m in medicines)
          Schedule(
            id: m.id,
            medicineId: m.id,
            firstDay: today.addDays(-60),
            times: times,
            weekdays: const {1, 2, 3, 4, 5, 6, 7},
            dose: '1 tablet',
          ),
      ];
      final marks = <(int ago, ClockTime time), DoseStatus>{
        for (var ago = 0; ago < 50; ago++)
          for (final t in times)
            if (random.nextInt(4) > 0)
              (ago, t): random.nextInt(4) == 0
                  ? DoseStatus.skipped
                  : DoseStatus.taken,
      };
      final doses = [
        for (final MapEntry(key: (ago, t), value: status) in marks.entries)
          for (final m in medicines)
            Dose(
              id: '${m.id} $ago $t',
              medicineId: m.id,
              day: today.addDays(-ago),
              due: t,
              // The other one has another history, which must not leak in.
              status: m.name == 'Amlong' ? status : DoseStatus.skipped,
              at: now,
              offsetMinutes: 0,
              createdAt: now,
              updatedAt: now,
            ),
      ];
      for (final MapEntry(key: question, value: (from, to)) in asked.entries) {
        var taken = 0, skipped = 0, open = 0;
        for (var ago = to; ago <= from; ago++) {
          for (final t in times) {
            switch (marks[(ago, t)]) {
              case DoseStatus.taken:
                taken++;
              case DoseStatus.skipped:
                skipped++;
              case null:
                // One that is still to come is not "not marked".
                final due = wallOf(
                  indexOf(today) - ago,
                  t.hour * 60 + t.minute,
                );
                if (!due.isAfter(now)) open++;
            }
          }
        }
        final facts = doseFacts(
          question,
          today: today,
          medicines: medicines,
          schedules: schedules,
          doses: doses,
          now: now,
        );
        expect(
          facts.single.value,
          '$taken taken, $skipped skipped, $open not marked',
          reason: 'seed $seed: $question',
        );
      }
    }
  });

  test('the last dose is told by the clock where you took it', () {
    String last(DateTime at, int offset) => lastDoseFacts(
      'When did I last take Amlong?',
      today: today,
      medicines: [_medicine('Amlong')],
      taken: {
        'Amlong': Dose(
          id: 'a',
          medicineId: 'Amlong',
          day: today,
          due: const ClockTime(9, 0),
          status: DoseStatus.taken,
          at: at,
          offsetMinutes: offset,
          createdAt: at,
          updatedAt: at,
        ),
      },
    ).single.value;
    // 09:05 in Delhi.
    expect(
      last(DateTime.utc(2027, 1, 5, 3, 35), 330),
      allOf(
        startsWith('Last taken '),
        contains('09:05'),
        isNot(contains('ago')),
      ),
    );
    // 01:30 is still in the night of the day before.
    expect(
      last(DateTime.utc(2027, 1, 5, 1, 30), 0),
      allOf(contains('01:30'), endsWith('in the night')),
    );
    // Over the change of year.
    expect(last(DateTime.utc(2026, 12, 30, 9), 0), endsWith('6 days ago'));
  });
}
