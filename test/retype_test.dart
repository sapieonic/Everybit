import 'package:everybit/data/database.dart';
import 'package:everybit/domain/retype.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/tracker_icon.dart';
import 'package:everybit/ui/tracker_ideas.dart';
import 'package:flutter_test/flutter_test.dart';

Tracker tracker(TrackerType type, [String? unit]) => Tracker(
  id: 't',
  name: 'T',
  type: type,
  unit: unit,
  showOnToday: true,
  hidden: false,
  sortOrder: 0,
  createdAt: DateTime.utc(2026),
);

void main() {
  final (amount, yesNo, rating, words) = (
    TrackerType.amount,
    TrackerType.yesNo,
    TrackerType.rating,
    TrackerType.words,
  );
  SavedValue n(num v, [String? note]) =>
      (number: v.toDouble(), words: null, note: note);
  SavedValue w(String v, [String? note]) =>
      (number: null, words: v, note: note);

  test('every kind of value changes as the screen says, or not at all', () {
    for (final (from, unit, to, before, after) in [
      (amount, 'ml', words, n(1500, 'x'), w('1.5 L', 'x')),
      (amount, 'cup', yesNo, n(2), n(1, '2 cups')),
      (amount, null, rating, n(4), n(4)),
      (amount, null, rating, n(2.5), null),
      (amount, null, rating, n(6), null),
      (yesNo, null, amount, n(1), n(1)),
      (yesNo, null, amount, n(0), null),
      (yesNo, null, words, n(0), w('No')),
      (yesNo, null, rating, n(1), null),
      (rating, null, amount, n(4), n(4)),
      (rating, null, yesNo, n(1, 'y'), n(1, '1 of 5 · y')),
      (words, null, amount, w('2,5 cups'), n(2.5, '2,5 cups')),
      (words, null, amount, w('2'), n(2)),
      (words, null, amount, w('0'), n(1, '0')),
      (words, null, amount, w('7up'), n(1, '7up')),
      (words, null, amount, w('99999999999'), null),
      (words, null, rating, w(' 3 '), n(3)),
      (words, null, rating, w('3 stars'), null),
      (words, null, yesNo, w('Dosa'), n(1, 'Dosa')),
    ]) {
      expect(
        carryOver(tracker(from, unit), to, before),
        after,
        reason: '$from to $to: $before',
      );
    }
  });

  test('amounts convert cleanly and never to nothing', () {
    SavedValue? by(double factor, double v) =>
        carryOver(tracker(amount, 'ml'), amount, n(v), factor: factor);
    expect(by(1 / 3, 1)!.number, .3333333333);
    expect(by(1000, .1)!.number, 100);
    expect(by(1e-6, 1)!.number, greaterThan(0));
    expect(by(1e9, 5), isNull);
  });

  test('knows which units are the same, and which only you can convert', () {
    for (final (a, b, same) in [
      ('cup', ' Cups ', true),
      ('glass', 'glasses', true),
      ('litre', 'L', true),
      ('mins', 'minutes', true),
      ('g', 'glass', false),
      ('gas', 'ga', false),
      (null, '', true),
      ('cup', 'mug', false),
    ]) {
      expect(sameUnit(a, b), same, reason: '$a $b');
    }
    expect(knownFactor('ml', 'Litres'), .001);
    expect(knownFactor('hours', 'min'), 60);
    expect(knownFactor('kg', 'mg'), 1e6);
    expect(knownFactor('ml', 'cup'), isNull);
    expect(knownFactor('ml', 'g'), isNull);
  });

  group('icons', () {
    test('have codes of their own', () {
      expect({
        for (final g in Glyph.values) g.code,
      }, hasLength(Glyph.values.length));
    });

    test('suit the name, whole words only', () {
      for (final (name, icon) in [
        ('chai', Glyph.tea),
        ('Morning Tea', Glyph.tea),
        ('Green teas', Glyph.tea),
        ('Water', Glyph.glass),
        ('Coffee', Glyph.coffee),
        ('Meals', Glyph.meal),
        ('Mood', Glyph.mood),
        ('Ate out', Glyph.outside),
        ('Ice cream', Glyph.iceCream),
        ('Cold shower', Glyph.shower),
        ('Blood pressure', Glyph.heart),
        ('Fasting', Glyph.noFood),
        ('Team meeting', Glyph.work),
        ('Rebreathing', null),
        ('', null),
      ]) {
        expect(Glyph.forName(name), icon, reason: name);
      }
      expect(Glyph.of(name: 'Zzz', type: rating), Glyph.rating);
      expect(Glyph.of(code: 'pet', name: 'Tea', type: rating), Glyph.pet);
      // From a backup of a newer version.
      expect(Glyph.of(code: 'rocket', name: 'Tea', type: rating), Glyph.tea);
    });

    test('every idea has one of its own', () {
      for (final i in trackerIdeas) {
        expect(Glyph.forName(i.name), isNotNull, reason: i.name);
        if (i.usual != null) checkValue(i.type, i.usual, null);
      }
    });
  });
}
