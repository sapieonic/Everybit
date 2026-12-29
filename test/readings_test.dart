import 'package:drift/drift.dart' show Value;
import 'package:everybit/domain/reading_names.dart';
import 'package:everybit/domain/summary.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/domain/units.dart';
import 'package:flutter_test/flutter_test.dart';

import 'retype_test.dart' show tracker;

void main() {
  test('a name that clearly is a reading makes the latest entry count', () {
    for (final (name, unit, isLatest) in [
      ('Weight', null, true),
      ('weight', '', true),
      // Up to 0.3.1 a number could end up as the unit.
      ('Weight', '1', true),
      ('My morning weight', null, true),
      ('Weight before breakfast', null, true),
      ('Body temperature', null, true),
      ('Resting pulse', null, true),
      ('Fasting blood sugar', null, true),
      ('Blood pressure, upper', null, true),
      ('Bodyweight', null, true),
      // The unit in the name says it too.
      ('Weight (kg)', null, true),
      ('Temperature in °C', null, true),
      ('Pulse, bpm', '', true),
      ('BP', null, true),
      ('SpO2', null, true),
      ('Weight', 'Kilograms', true),
      ('Anything', 'stone', true),
      ('Anything', 'Celsius', true),
      // The unit knows better.
      ('Weight', 'min', false),
      ('Weight training', null, false),
      ('Weights', null, false),
      ('Weightlifting', null, false),
      ('Bodyweight squats', null, false),
      ('Pressure at work', null, false),
      ('Pulses', null, false),
      ('Tablets for blood pressure', null, false),
      ('Sugar', null, false),
      ('Water', null, false),
      ('Chai', null, false),
      ('', null, false),
    ]) {
      final t = tracker(TrackerType.amount, unit).copyWith(name: name);
      expect(showsLatest(t), isLatest, reason: '$name in $unit');
    }
  });

  test('what you chose goes before the name and the unit', () {
    final kg = tracker(TrackerType.amount, 'kg').copyWith(name: 'Weight');
    expect(showsLatest(kg.copyWith(dayRule: const Value(DayRule.sum))), false);
    final cups = tracker(TrackerType.amount, 'cup');
    expect(
      showsLatest(cups.copyWith(dayRule: const Value(DayRule.latest))),
      isTrue,
    );
    // Only amounts add up in the first place.
    expect(showsLatest(tracker(TrackerType.rating)), isFalse);
  });

  test('every suggested unit for a reading is one', () {
    for (final name in [
      'Weight',
      'Temperature',
      'Pulse',
      'Blood sugar',
      'Blood pressure',
      'Cholesterol',
      'Waist',
    ]) {
      final units = readingIn(name)!.units;
      expect(units, isNotEmpty, reason: name);
      expect(units.where((u) => !isReading(u)), isEmpty, reason: name);
    }
  });

  test('a blood pressure is two numbers, one half of it is not', () {
    for (final (name, isBoth) in [
      ('Blood pressure', true),
      ('bp', true),
      ('Morning blood pressure', true),
      ('Blood pressure, upper', false),
      ('Systolic blood pressure', false),
      ('Blood pressure tablets', false),
      ('Pulse', false),
    ]) {
      expect(isBloodPressure(name), isBoth, reason: name);
    }
  });

  test('finds the number that was typed in front of a unit', () {
    for (final (typed, amount, unit) in [
      ('250 ml', 250, 'ml'),
      ('250ml', 250, 'ml'),
      ('1 cup', 1, 'cup'),
      ('0,5 L', .5, 'L'),
      ('20 °C', 20, '°C'),
      // Not for certain.
      ('1/2 cup', null, 'cup'),
      ('1,500 ml', null, 'ml'),
      ('½ cup', null, 'cup'),
      ('0 ml', null, 'ml'),
    ]) {
      expect(splitUnit(typed), (amount: amount, unit: unit), reason: typed);
    }
    for (final typed in ['ml', '7up', '250', '', null, 'B12 tablet', '%']) {
      expect(splitUnit(typed), isNull, reason: typed);
    }
    expect(knownFactor('250 ml', 'ml'), 250);
    expect(knownFactor('250 ml', 'L'), .25);
    expect(knownFactor('2 cups', 'cup'), 2);
    expect(knownFactor('250 ml', 'cup'), isNull);
    // Those that are still saved that way.
    expect(formatAmount(1, '250 ml'), '1 × 250 ml');
  });

  test('a very small amount is never shown as 0', () {
    for (final (v, unit, shown) in [
      (.0005, 'mg', '0.0005 mg'),
      (.004, 'L', '0.004 L'),
      (.00123, 'g', '0.0012 g'),
      (.004, 'cup', '0.004 cup'),
      (.01, 'mg', '0.01 mg'),
      (.0, 'cup', '0 cups'),
      (.126, 'L', '0.13 L'),
    ]) {
      expect(formatAmount(v, unit), shown);
    }
    // A computer's rounding, not an amount.
    expect(formatNumber(.1 + .2 - .3), '0');
  });
}
