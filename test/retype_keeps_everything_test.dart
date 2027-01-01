import 'dart:math';

import 'package:everybit/data/database.dart';
import 'package:everybit/domain/retype.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/units.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// "No entry loses anything" when a tracker gets another type or unit. These
// check that for made-up entries of every type, rather than for a list of
// examples (those are in retype_test.dart).

const _units = [
  null, 'ml', 'L', 'cup', 'cups', 'kg', 'lb', 'min', 'hours', 'mcg', 'steps', //
  'chapati', '250 ml',
];

const _said = [
  'Dosa', 'Dosa and 2 chai', '2 cups of tea', '2 cups', '2cups', '250ml', //
  '0.5 L', '1,5', '1.234,5', '1,500 ml', '12,34,567', '1 500 ml', '½ cup',
  '2½', '٣ cups', '7up', '-5', '5-6', '3.', '.5', '1e3', '0', '0 ml', 'yes',
  'No', 'YES', 'no thanks', 'yes 2', '3', ' 4 ', '5 of 5', '100%', '🍕', '🍕 2',
  '2 🍕',
  '30 min\nin the rain',
  'It’s 5 · I think',
  '99999999999',
  '2 × 250 ml',
  '1.5 hours', '90 min', 'B12',
];

void main() {
  // The same for each test, whether it runs alone or with the others.
  late Random random;
  setUp(() => random = Random(11));

  SavedValue valueOf(Tracker t) {
    final note = random.nextBool()
        ? null
        : ['rain', '2 cups', 'a · b'][random.nextInt(3)];
    return switch (t.type) {
      TrackerType.amount => (
        number: switch (random.nextInt(4)) {
          0 => 1.0 + random.nextInt(9),
          1 => (1 + random.nextInt(99999)) / 100,
          2 => 1.0 + random.nextInt(1000000),
          // As after a conversion.
          _ => convert(1 + random.nextDouble() * 1000, 1 / 3),
        },
        words: null,
        note: note,
      ),
      TrackerType.yesNo => (
        number: random.nextInt(2).toDouble(),
        words: null,
        note: note,
      ),
      TrackerType.rating => (
        number: 1.0 + random.nextInt(5),
        words: null,
        note: note,
      ),
      TrackerType.words => (
        number: null,
        words: _said[random.nextInt(_said.length)],
        note: note,
      ),
    };
  }

  Tracker anyTracker() {
    final type = TrackerType.values[random.nextInt(TrackerType.values.length)];
    return trackerOf(
      't',
      type,
      unit: type == TrackerType.amount
          ? _units[random.nextInt(_units.length)]
          : null,
    );
  }

  test('what an entry said is still there after any change', () {
    final seen = <(TrackerType, TrackerType)>{};
    for (var i = 0; i < 20000; i++) {
      final (from, to) = (anyTracker(), anyTracker());
      final v = valueOf(from);
      checkValue(from.type, v.number, v.words);
      final after = carryOver(from, to, v);
      if (after == null) continue; // The app then offers a new tracker.
      seen.add((from.type, to.type));
      final reason =
          'case $i: $v, ${from.type.name} ${from.unit} to ${to.type.name} '
          '${to.unit} gave $after';

      // It can be saved.
      checkValue(to.type, after.number, after.words);

      // Your own note is there in full.
      if (v.note case final note?) {
        expect(after.note, endsWith(note), reason: reason);
      }

      // The value is there too: as it is, or in the words or the note.
      final kept = [?after.words, ?after.note].join(' ');
      switch (from.type) {
        case TrackerType.words:
          final said = v.words!;
          if (kept.contains(said)) break;
          // Without the words, the new value has to say the same.
          final plain = said.trim().toLowerCase();
          final again = switch (to.type) {
            TrackerType.yesNo => after.number == 1 ? 'yes' : 'no',
            _ => plainNumber(after.number!),
          };
          final digits = RegExp(r'^[\d.,]+').firstMatch(plain)?[0];
          if (digits == null) {
            expect(again, plain, reason: reason);
          } else {
            expect(
              double.parse(again),
              double.parse(digits.replaceAll(',', '.')),
              reason: reason,
            );
            final unit = plain.substring(digits.length).trim();
            expect(
              unit.isEmpty || sameUnit(unit, to.unit),
              isTrue,
              reason: reason,
            );
          }
        case TrackerType.amount:
          if (to.type == TrackerType.amount || after.number == v.number) {
            expect(after.number, v.number, reason: reason);
            // From cups to a rating, the cups go to the note.
            if (to.type == TrackerType.rating && from.unit != null) {
              expect(kept, contains(plainNumber(v.number!)), reason: reason);
            }
          } else {
            expect(kept, contains(plainNumber(v.number!)), reason: reason);
          }
        case TrackerType.rating:
          if (to.type == TrackerType.amount) {
            expect(after.number, v.number, reason: reason);
          } else if (to.type != TrackerType.rating) {
            expect(kept, contains('${v.number!.toInt()} of 5'), reason: reason);
          }
        case TrackerType.yesNo:
          if (to.type == TrackerType.words) {
            expect(after.words, v.number == 1 ? 'Yes' : 'No', reason: reason);
          } else {
            expect(after.number, v.number, reason: reason);
          }
      }
    }
    // All changes that can work came up, or this shows nothing.
    expect(seen, hasLength(TrackerType.values.length * 4 - 1));
  });

  test('an amount goes to words and back as it was, however small', () {
    for (var i = 0; i < 5000; i++) {
      final unit = _units[random.nextInt(_units.length - 1)];
      // Down to a millionth of a gram.
      final v = convert(
        1 + random.nextDouble() * 999,
        pow(10, -random.nextInt(10)).toDouble(),
      );
      final amount = trackerOf('t', TrackerType.amount, unit: unit);
      final words = trackerOf('t', TrackerType.words);
      final before = (number: v, words: null, note: null);
      final said = carryOver(amount, words, before)!;
      expect(said.words, isNot(contains('e-')));
      final after = carryOver(words, amount, said);
      expect(after?.number, v, reason: 'case $i: ${said.words}');
    }
  });

  test('converted amounts keep their size, order and sum', () {
    for (final (from, to) in [('ml', 'L'), ('lb', 'kg'), ('min', 'hours')]) {
      final (a, b) = (
        trackerOf('t', TrackerType.amount, unit: from),
        trackerOf('t', TrackerType.amount, unit: to),
      );
      final factor = knownFactor(from, to)!;
      final values = [
        for (var i = 0; i < 500; i++) (1 + random.nextInt(500000)) / 100,
      ]..sort();
      final after = [
        for (final v in values)
          carryOver(a, b, (
            number: v,
            words: null,
            note: null,
          ), factor: factor)!.number!,
      ];
      expect(after, [...after]..sort());
      double sum(List<double> of) => of.fold(0, (x, y) => x + y);
      expect(
        sum(after),
        closeTo(sum(values) * factor, sum(values) * 1e-9),
        reason: from,
      );
      // Nothing gets a tail such as 0.30000000000000004.
      for (final v in after) {
        expect(plainNumber(v).replaceAll('.', '').length, lessThan(14));
      }
    }
  });
}
