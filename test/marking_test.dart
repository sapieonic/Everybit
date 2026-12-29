import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/doses.dart';
import 'package:everybit/domain/marking.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A Saturday.
  final today = LocalDay(2026, 12, 26);
  final iron = Medicine(
    id: 'a',
    name: 'Iron',
    dose: '1 tablet',
    remind: true,
    stopped: false,
    sortOrder: 0,
    createdAt: DateTime.utc(2026),
  );
  DueDose dose(String due, {LocalDay? day, DoseState state = DoseState.due}) =>
      DueDose(
        medicine: iron,
        dose: '1 tablet',
        day: day ?? today,
        due: ClockTime.parse(due),
        answer: null,
        state: state,
      );
  DateTime clock(int h, int m) => DateTime.utc(2026, 12, 26, h, m);

  test('only an hour early to two hours late means now', () {
    expect(markTap(dose('10:01'), clock(9, 0)), MarkTap.early);
    expect(markTap(dose('10:00'), clock(9, 0)), MarkTap.now);
    expect(markTap(dose('09:00'), clock(9, 0)), MarkTap.now);
    expect(markTap(dose('09:00'), clock(11, 0)), MarkTap.now);
    expect(markTap(dose('09:00'), clock(11, 1)), MarkTap.nowOrThen);
    expect(markTap(dose('09:00'), clock(21, 0)), MarkTap.nowOrThen);
  });

  test('a dose after midnight is of the night to come', () {
    expect(markTap(dose('00:30'), clock(9, 0)), MarkTap.early);
    expect(
      markTap(dose('00:30'), DateTime.utc(2026, 12, 27, 0, 40)),
      MarkTap.now,
    );
  });

  test('last night’s dose can still be taken now, yesterday’s can’t', () {
    final before = today.addDays(-1);
    expect(markTap(dose('03:30', day: before), clock(4, 5)), MarkTap.nowOrThen);
    expect(markTap(dose('21:00', day: before), clock(8, 0)), MarkTap.nowOrThen);
    expect(markTap(dose('21:00', day: before), clock(9, 0)), MarkTap.then);
    expect(markTap(dose('09:00', day: before), clock(8, 0)), MarkTap.then);
  });

  test('taken at most a day before it was due', () {
    const nine = ClockTime(9, 0);
    bool early(DateTime at) => isTooEarly(at, today, nine);
    expect(early(clock(9, 0)), isFalse);
    expect(early(DateTime.utc(2026, 12, 25, 9)), isFalse);
    expect(early(DateTime.utc(2026, 12, 25, 8, 59)), isTrue);
    expect(early(DateTime.utc(2026, 12, 10, 9)), isTrue);
    expect(early(DateTime.utc(2026, 12, 28, 9)), isFalse);
  });

  test('the open ones are those that are counted as not marked', () {
    final all = [for (final s in DoseState.values) dose('09:00', state: s)];
    expect(openDoses(all).map((d) => d.state), [
      DoseState.due,
      DoseState.missed,
    ]);
    expect(openDoses(all), hasLength(DoseCount(all).unanswered));
  });
}
