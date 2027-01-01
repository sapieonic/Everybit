import 'dart:math';

import 'package:everybit/domain/retype.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/typed_amount.dart';
import 'package:everybit/domain/units.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// Amounts from the field to the database and back to the screen.

void main() {
  group('typed', () {
    test('is read as meant, or not at all', () {
      for (final (typed, amount) in [
        ('0.25', .25),
        ('0,25', .25),
        (',5', .5),
        ('5,', 5.0),
        ('007', 7.0),
        ('\t250\n', 250.0),
        ('\u00a0250\u00a0', 250.0),
        ('1000000000', 1e9),
      ]) {
        expect(parseNumber(typed), amount, reason: typed);
      }
      for (final typed in [
        '',
        ' ',
        '.',
        ',',
        '-5',
        '−5', // the minus of a phone's keyboard
        '+5',
        '1 500',
        '1\u00a0500',
        '1,500',
        '1.500',
        "1'500",
        '1.500,5',
        '1,500.5',
        '1e3',
        '0x10',
        '½',
        '٢٥٠', // 250 in Arabic digits
        '250 ml',
        '1.2.3',
        'NaN',
        'Infinity',
      ]) {
        expect(parseNumber(typed), isNull, reason: typed);
        // Whatever is refused gets an answer that helps.
        expect(amountProblem(typed), endsWith('.'), reason: typed);
      }
    });

    test('nothing at all and far too much are refused when saving', () {
      for (final typed in ['0', '0,00', '1000000000.01', '9' * 25, '9' * 400]) {
        final n = parseNumber(typed);
        expect(n, isNotNull, reason: typed);
        expect(
          () => checkValue(TrackerType.amount, n, null),
          throwsA(isA<InvalidValue>()),
          reason: typed,
        );
      }
      checkValue(TrackerType.amount, parseNumber('0.01'), null);
      checkValue(TrackerType.amount, parseNumber('1000000000'), null);
    });

    test('a value and its type must fit', () {
      String? problem(TrackerType type, double? number, [String? words]) {
        try {
          checkValue(type, number, words);
          return null;
        } on InvalidValue catch (e) {
          expect(e.field, InputField.value);
          return e.message;
        }
      }

      for (final type in TrackerType.values) {
        final isWords = type == TrackerType.words;
        expect(problem(type, 1), isWords ? isNotNull : isNull);
        expect(problem(type, null, 'Dosa'), isWords ? isNull : isNotNull);
        expect(problem(type, 1, 'Dosa'), isNotNull, reason: '$type');
        expect(problem(type, null), isNotNull, reason: '$type');
        for (final n in [double.nan, double.infinity, -1.0, 1.5e300]) {
          expect(problem(type, n), isNotNull, reason: '$type $n');
        }
      }
      expect(problem(TrackerType.words, null, ' \n'), isNotNull);
      for (final (n, isRating) in [
        (0.0, false),
        (1.0, true),
        (2.5, false),
        (5.0, true),
        (6.0, false),
      ]) {
        expect(problem(TrackerType.rating, n) == null, isRating, reason: '$n');
      }
      expect(problem(TrackerType.yesNo, 0), isNull);
      expect(problem(TrackerType.yesNo, .5), isNotNull);
    });

    test('is the same again when you open what you saved', () {
      final random = Random(3);
      for (var i = 0; i < 2000; i++) {
        final cents = random.nextInt(pow(10, 1 + random.nextInt(9)).toInt());
        final typed = (cents / 100).toStringAsFixed(random.nextInt(3));
        final v = parseNumber(typed)!;
        expect(v, double.parse(typed));
        expect(parseNumber(plainNumber(v)), v, reason: typed);
      }
    });

    test('a converted amount stays exact unless you type over it', () {
      const third = .3333333333;
      expect(parseNumber(plainNumber(third)), isNull);
      expect(parseNumber(plainNumber(third), was: third), third);
      expect(parseNumber('0.33', was: third), .33);
      // Leaving the number of another entry there is no way around the rule.
      expect(parseNumber(plainNumber(third), was: 2), isNull);
    });

    test('what the field shows is always plain digits', () {
      // 0.5 µg of B12 in grams, as after a change of unit.
      for (final (v, shown) in [
        (5e-7, '0.0000005'),
        (1.25e-9, '0.00000000125'),
        (1e-5, '0.00001'),
        (1e9, '1000000000'),
        (.1 + .2, '0.30000000000000004'),
      ]) {
        expect(plainNumber(v), shown);
        expect(double.parse(plainNumber(v)), v, reason: shown);
        expect(parseNumber(plainNumber(v), was: v), v, reason: shown);
      }
    });
  });

  group('units', () {
    // Worked out by hand: how many of the second make one of the first.
    const factors = [
      ('Litres', 'ml', 1000.0),
      ('kilograms', 'grams', 1000.0),
      ('g', 'mg', 1000.0),
      ('mg', 'mcg', 1000.0),
      ('pound', 'ounces', 16.0),
      ('Hours', 'seconds', 3600.0),
      ('hr', 'mins', 60.0),
      ('km', 'metres', 1000.0),
    ];

    test('convert there and back, and by way of a third one', () {
      for (final (a, b, factor) in factors) {
        expect(knownFactor(a, b), closeTo(factor, 1e-9), reason: '$a $b');
        expect(knownFactor(b, a), closeTo(1 / factor, 1e-12), reason: '$b $a');
        for (final v in [.01, 1.0, 72.35, 1500.0]) {
          final there = convert(v, knownFactor(a, b)!);
          expect(
            convert(there, knownFactor(b, a)!),
            closeTo(v, v * 1e-9),
            reason: '$v $a',
          );
        }
      }
      expect(knownFactor('lb', 'kg')! * knownFactor('kg', 'g')!, 453.59237);
      // Nothing is a length and a weight.
      for (final (a, _, _) in factors) {
        for (final (b, _, _) in factors) {
          final same = knownFactor(a, b) != null;
          expect(knownFactor(b, a) != null, same, reason: '$a $b');
        }
      }
      expect(knownFactor('min', 'm'), isNull);
      expect(knownFactor(null, null), isNull);
      expect(knownFactor('', 'ml'), isNull);
    });

    test('of a reading are one in every spelling', () {
      for (final (short, spellings) in [
        ('kg', ['KG', 'Kilogram', 'kilos']),
        ('lb', ['lbs', 'Pound', 'pounds']),
        ('°C', ['celsius', 'Celsius']),
        ('cm', ['CM', 'cms', 'centimetre', 'Centimetres', 'centimeters']),
        ('%', ['percent', 'Per cent']),
        ('in', ['inch', 'Inches']),
      ]) {
        for (final s in spellings) {
          expect(sameUnit(short, s), isTrue, reason: s);
          // Your waist, measured twice a day, must not add up.
          final waist = trackerOf('waist', TrackerType.amount, unit: s);
          expect(showsLatest(waist), isTrue, reason: s);
        }
      }
    });

    test('one and many agree with the number, as it is shown', () {
      for (final (one, many) in [
        ('cup', 'cups'),
        ('Cup', 'Cups'),
        ('glass', 'glasses'),
        ('Tablet', 'Tablets'),
        ('piece', 'pieces'),
      ]) {
        for (final typed in [one, many]) {
          for (final (v, shown) in [
            (0.0, '0 $many'),
            (.25, '0.25 $one'),
            (.999, '1 $one'),
            (1.0, '1 $one'),
            (1.001, '1 $one'),
            (1.01, '1.01 $many'),
            (12.0, '12 $many'),
            (1500.0, '1,500 $many'),
          ]) {
            expect(formatAmount(v, typed), shown);
          }
        }
      }
      // A word of your own is left as you wrote it.
      expect(formatAmount(2, 'chapati'), '2 chapati');
      expect(formatAmount(2, ' '), '2');
    });
  });

  test('every amount reads well, and says no other number', () {
    final random = Random(5);
    for (var i = 0; i < 4000; i++) {
      // From a thousandth to a thousand million.
      final v = pow(10, random.nextDouble() * 12 - 3).toDouble();
      for (final unit in ['ml', 'L', 'cups', 'kg', null]) {
        final text = formatAmount(v, unit);
        final reason = '$v $unit, case $i';
        expectReadable(text, reason);
        final back =
            shownNumber(text) *
            (unit == 'ml' && text.endsWith(' L') ? 1000 : 1);
        // Two decimals, or two digits of what is smaller than those.
        final step = unit == 'ml' && v >= 1000
            ? 10
            : v < .01
            ? v / 10
            : .01;
        expect(back, closeTo(v, step * .51), reason: '$text, $reason');
      }
    }
  });
}
