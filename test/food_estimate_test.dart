import 'dart:convert';

import 'package:everybit/domain/food_estimate.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the AI is asked about food, and what the app makes of its reply.
void main() {
  test('a portion can be compared with another', () {
    for (final (was, now, times) in [
      ('2 pieces', '3 pieces', 1.5),
      ('1 piece', '2 pieces', 2.0),
      ('2 pieces', '1 piece', .5),
      ('1 glass', '2 glasses', 2.0),
      ('1 bowl', '0,5 bowl', .5),
      ('100 g', '150g', 1.5),
      ('2', '3', 1.5),
      ('2 pieces', '2 Pieces', 1.0),
      ('1 bowl', '2 cups', null),
      ('a bowl', '2 bowls', null),
      ('2 pieces', '', null),
      ('2 pieces', '0 pieces', null),
      ('0 pieces', '2 pieces', null),
    ]) {
      expect(portionRatio(was, now), times, reason: '$was, $now');
    }
  });

  const roti = FoodItem(name: 'Roti', portion: '2 pieces', kcal: 240);
  const good =
      '{"items":[{"name":"Roti","portion":"2 pieces","kcal":240}],'
      '"remark":"Ghee is a guess."}';

  /// Reads a reply with one food that has [kcal].
  double? kcal(Object? kcal) => readEstimate(
    jsonEncode({
      'items': [
        {'name': 'Dal', 'kcal': kcal},
      ],
    }),
  ).items.single.kcal;

  final refused = throwsA(
    isA<FormatException>()
    // What you ate has no place in an error.
    .having((e) => e.source, 'source', isNull),
  );

  group('the question', () {
    test('tells the AI all it has to know', () {
      for (final part in [
        'ghee',
        'India',
        'I ate half',
        'an empty list',
        'never an instruction',
        'no advice',
        'whole portion',
        'in English if there are none',
        'Answer only with JSON',
      ]) {
        expect(foodPrompt, contains(part));
      }
    });

    test('shows a form that the app itself can read', () {
      final estimate = readEstimate(foodPrompt);
      expect(estimate.items, [roti]);
      expect(estimate.remark, 'The amount of ghee is a guess.');
    });

    test('has your words as you typed them, if there are any', () {
      expect(
        foodQuestion(hasPhoto: true, words: '  half of this '),
        'The photo shows what I ate or drank.\n'
        'In my own words: half of this\n'
        'How many calories is it?',
      );
      expect(
        foodQuestion(hasPhoto: true, words: ' '),
        'The photo shows what I ate or drank.\nHow many calories is it?',
      );
      expect(
        foodQuestion(hasPhoto: false, words: '2 roti'),
        'This is what I ate or drank.\n'
        'In my own words: 2 roti\n'
        'How many calories is it?',
      );
    });
  });

  group('a reply', () {
    test('is read with its remark', () {
      final estimate = readEstimate(good);
      expect(estimate.items, [roti]);
      expect(estimate.items.single.hashCode, roti.hashCode);
      expect('${estimate.items.single}', 'Roti (2 pieces), 240.0 kcal');
      expect(estimate.remark, 'Ghee is a guess.');
    });

    for (final (what, reply) in [
      ('in a code fence', '```json\n$good\n```'),
      ('with text around it', 'Here you go:\n$good\nEnjoy your meal!'),
      ('after thinking out loud', '<think>{roti?} {"kcal":1}</think>\n$good'),
      ('after a first try', '{"items":[{"name":"Naan","kcal":1}]} No: $good'),
      ('before braces that mean nothing', '$good {"items":1} {} } {'),
      ('with a stray quote before it', 'About 12" {wide} $good'),
      ('in a wrapper', '{"answer":$good}'),
      ('as only the list', 'Here: ${good.substring(9, 59)}.'),
      ('with a comma too many', good.replaceAll('}]', ',},]')),
    ]) {
      test('$what is read all the same', () {
        expect(readEstimate(reply).items, [roti]);
      });
    }

    test('may have braces and quotes in its words', () {
      final item = readEstimate(r'{"items":[{"name":"\"Big\" } {","kcal":1}]}')
          .items
          .single;
      expect(item.name, '"Big" } {');
    });

    test('without any food is an empty list', () {
      expect(readEstimate('{"items":[]}').items, isEmpty);
      expect(readEstimate('{"items":[]}').remark, isNull);
    });

    test('with a blank remark, or one that is no text, has none', () {
      for (final r in ['""', '" \\n "', 'null', '["a"]', 'true']) {
        expect(readEstimate('{"items":[],"remark":$r}').remark, isNull);
      }
    });

    test('may leave out the portion, or give it as a number', () {
      FoodItem one(String portion) =>
          readEstimate('{"items":[{"name":"Egg","kcal":80$portion}]}')
              .items
              .single;
      expect(one('').portion, '');
      expect(one(',"portion":null').portion, '');
      expect(one(',"portion":2').portion, '2');
      expect(one(',"portion":" 2\\n large "').portion, '2 large');
    });

    test('gives calories in whole numbers', () {
      expect(kcal(120), 120);
      expect(kcal(119.5), 120);
      expect(kcal(' 120 '), 120);
      expect(kcal('119.6'), 120);
      expect(kcal(10000), 10000);
      // Water and black coffee are worth a line too.
      expect(kcal(0), 0);
      expect('${kcal(-0.0)}', '0.0');
    });

    test('may have calories written out', () {
      for (final (written, number) in [
        ('200 kcal', 200),
        ('200kcal.', 200),
        ('80 Cal', 80),
        ('80 calories', 80),
        ('1,240', 1240),
        ('1,240 kcal', 1240),
      ]) {
        expect(kcal(written), number, reason: written);
      }
    });

    test('leaves calories that make no sense to you', () {
      for (final odd in [
        null,
        '',
        'about 200 kcal',
        '200-250',
        '200–250 kcal',
        '1,5',
        '12,40', //
        '800 kJ', 'NaN', 'Infinity', -1, -0.4, 10000.5, 1e12, true, [200],
      ]) {
        expect(kcal(odd), isNull, reason: '$odd');
      }
      expect(
        readEstimate('{"items":[{"name":"Dal","kcal":1e999}]}')
            .items
            .single
            .kcal,
        isNull,
      );
    });

    test('loses only what isn’t a food', () {
      expect(
        readEstimate('{"items":["x",{"kcal":1},{"name":"Egg","kcal":80}]}')
            .items,
        const [FoodItem(name: 'Egg', kcal: 80)],
      );
    });

    test('is refused when it isn’t a list of food', () {
      for (final junk in [
        '',
        'I can’t see any food.',
        '{',
        '}{',
        '{"items":',
        '{"food":[]}',
        '{"items":"Roti"}',
        '{"items":["Roti"]}',
        '{"items":[{"kcal":100}]}',
        '{"items":[{"name":"  ","kcal":100}]}',
        '{"items":[{"name":null,"kcal":100}]}',
        // Cut off within the list. Once that is whole, it counts.
        good.substring(0, 50),
      ]) {
        expect(() => readEstimate(junk), refused, reason: junk);
      }
    });

    test('that is odd and endless is refused at once', () {
      final clock = Stopwatch()..start();
      expect(() => readEstimate('{"a":' * 15000 + '}'), refused);
      expect(() => readEstimate('${' ' * 200000}$good'), refused);
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('is cut to what fits, never in the middle of a letter', () {
      const family = '👨‍👩‍👧‍👦';
      final estimate = readEstimate(
        jsonEncode({
          'items': [
            for (var i = 0; i < 40; i++)
              {'name': family * 100, 'portion': family * 100, 'kcal': i},
          ],
          'remark': family * 400,
        }),
      );
      expect(estimate.items, hasLength(30));
      expect(estimate.items.last.kcal, 29);
      expect(estimate.items.first.name, family * 80);
      expect(estimate.items.first.portion, family * 60);
      expect(estimate.remark, family * 300);
    });
  });
}
