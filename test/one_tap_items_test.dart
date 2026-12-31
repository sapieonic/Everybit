import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:everybit/data/database.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/quick_items.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'made_up_log.dart';

// What logs with one tap, on the Add screen and from the home screen.

void main() {
  final water = trackerOf(
    'water',
    TrackerType.amount,
    unit: 'ml',
    usualAmount: 250,
  );
  final coffee = trackerOf('coffee', TrackerType.amount, unit: 'cup');
  final out = trackerOf('out', TrackerType.yesNo, name: 'Ate out');
  final mood = trackerOf('mood', TrackerType.rating);
  final meals = trackerOf('meals', TrackerType.words);
  final trackers = [water, coffee, out, mood, meals];

  var made = 0;
  Usual usual(
    Tracker t,
    String label, {
    double? number,
    String? words,
    List<String> tags = const [],
  }) => Usual(
    id: 'u${made++}',
    trackerId: t.id,
    label: label,
    number: number,
    words: words,
    tags: tags,
    createdAt: DateTime.utc(2026),
  );

  test('come in the order of the trackers, their own amount first', () {
    final items = quickItems(trackers, [
      usual(meals, 'Dosa and chai', words: 'Dosa and chai'),
      usual(mood, '4 of 5', number: 4),
      usual(coffee, 'Double', number: 2),
      usual(water, 'Bottle', number: 750),
      usual(coffee, '1 cup', number: 1),
    ]);
    expect(
      [for (final i in items) (i.title, i.detail)],
      [
        ('Water', '250 ml'),
        ('Ate out', 'Yes'),
        ('Bottle', 'Water, 750 ml'),
        ('Double', 'Coffee, 2 cups'),
        ('1 cup', 'Coffee, 1 cup'),
        ('4 of 5', 'Mood, 4 of 5'),
        ('Dosa and chai', 'Meals'),
      ],
    );
    // Each can be saved as it is.
    for (final i in items) {
      checkValue(i.tracker.type, i.number, i.words);
    }
  });

  test('never come from a deleted tracker, or one that isn’t there', () {
    final hidden = water.copyWith(hidden: true);
    expect(
      quickItems([hidden], [usual(water, 'Bottle', number: 750)]),
      isEmpty,
    );
    expect(quickItems([], [usual(water, 'Bottle', number: 750)]), isEmpty);
  });

  test('long words are cut between letters as you see them', () {
    // A family is one letter to a person, and eleven units to a computer.
    const family = '👨‍👩‍👧‍👦';
    expect(shorten(family * 40), family * 40);
    expect(shorten(family * 41), '${family * 40}…');
    expect(shorten('  Dosa\n\n and   chai '), 'Dosa and chai');
    // No space is left in front of the dots.
    final words = '${'a' * 39} bcd';
    expect(shorten(words), '${'a' * 39}…');
    expect(shorten(''), '');
  });

  test('a long meal shows its words under the name it was given', () {
    final long = 'Dosa, ${'chutney, ' * 10}and chai';
    final [short, named] = quickItems(
      [meals],
      [
        usual(meals, shorten(long), words: long),
        usual(meals, 'Sunday', words: long),
      ],
    );
    expect(short.detail, 'Meals');
    expect(named.detail, long);
    expect(short.words, long);
  });

  group('on the home screen', () {
    HomeScreenContent content(
      List<Tracker> trackers,
      List<Usual> usuals, {
      Map<DayMetric, double> health = const {},
      List<Entry> entries = const [],
    }) => homeScreenContent(
      day: LocalDay(2026, 12, 24),
      trackers: trackers,
      usuals: usuals,
      entries: entries,
      health: health,
    );

    test('the words of a meal stay inside the app', () {
      final log = MadeUpLog()
        ..add(
          meals,
          LocalDay(2026, 12, 24),
          words: 'Secret soup',
          tags: ['hidden tag'],
        );
      final text = content(
        [meals],
        [
          usual(
            meals,
            'Usual lunch',
            words: 'Secret soup',
            tags: ['hidden tag'],
          ),
        ],
        entries: log.entries,
      ).encode();
      expect(text, contains('Usual lunch'));
      expect(text, isNot(contains('Secret')));
      expect(text, isNot(contains('hidden')));
    });

    test('there are at most four buttons and six numbers', () {
      final many = [
        for (var i = 0; i < 9; i++)
          trackerOf('t$i', TrackerType.amount, usualAmount: 1),
      ];
      final c = content(
        many,
        const [],
        health: {DayMetric.asleepMinutes: 434.4, DayMetric.steps: 8213.6},
      );
      expect([for (final b in c.buttons) b.title], ['T0', 'T1', 'T2', 'T3']);
      expect(
        [for (final n in c.numbers) '${n.label} ${n.value}'],
        ['T0 –', 'T1 –', 'T2 –', 'T3 –', 'Slept 7 h 14 min', 'Steps 8,214'],
      );
      // Yesterday's night and steps can't stand for a new day.
      expect(c.numbers.last.empty, isNull);
      expect(content(many, const []).numbers, hasLength(6));
    });

    test('a button has another code as soon as it logs anything else', () {
      final base = usual(coffee, 'Double', number: 2, tags: ['work']);
      String code(Tracker t, Usual u) => tapCode(quickItems([t], [u]).single);
      final codes = {
        code(coffee, base),
        code(coffee, base.copyWith(number: const Value(3))),
        code(coffee, base.copyWith(label: 'Triple')),
        code(coffee, base.copyWith(tags: [])),
        code(coffee, base.copyWith(tags: ['work', 'late'])),
        code(coffee, base.copyWith(tags: ['work, late'])),
        code(coffee, base.copyWith(id: 'another')),
        code(coffee.copyWith(unit: const Value('mug')), base),
        code(coffee.copyWith(name: 'Tea'), base),
      };
      expect(codes, hasLength(9));
      // And the same one for the same, also after a restart.
      expect(code(coffee, base), code(coffee, base.copyWith()));
      final own = quickItems([water], const []).single;
      expect(
        tapCode((
          tracker: own.tracker.copyWith(sortOrder: 7),
          usual: null,
          title: 'Water',
          detail: '250 ml',
          number: 250,
          words: null,
          tags: const [],
        )),
        tapCode(own),
      );
      // It says nothing about what it logs.
      expect(tapCode(own), matches(RegExp(r'^-?[0-9a-f]{1,16}$')));
    });

    test('a request that isn’t whole does nothing', () {
      HomeScreenRequest? parse(String s) =>
          HomeScreenRequest.parse(Uri.parse(s));
      for (final link in [
        'everybit://widget/log',
        'everybit://widget/log?code=a',
        'everybit://widget/log?at=5',
        'everybit://widget/log?at=soon&code=a',
        'everybit://widget/undo',
        'everybit://widget/delete?entry=e1',
        'everybit://widget/',
        'everybit://open/log?at=5&code=a',
        'https://widget/log?at=5&code=a',
      ]) {
        expect(parse(link), isNull, reason: link);
      }
      expect(HomeScreenRequest.parse(null), isNull);
      final log = parse('everybit://widget/log?at=1000&code=a')! as LogUsual;
      expect((log.code, log.at), ('a', DateTime.utc(1970, 1, 1, 0, 0, 1)));
      expect(
        (parse('everybit://widget/undo?entry=e1')! as UndoEntry).entryId,
        'e1',
      );
      expect(parse('everybit://widget/refresh'), isA<RefreshNumbers>());
    });

    test('a link opens a screen only when it is exactly one of ours', () {
      for (final t in HomeScreenTarget.values) {
        expect(HomeScreenTarget.parse(Uri.parse(t.link)), t);
        for (final more in ['/', '?tracker=water', '#x']) {
          expect(
            HomeScreenTarget.parse(Uri.parse('${t.link}$more')),
            isNull,
            reason: '${t.link}$more',
          );
        }
      }
    });

    test('a message tells Android until when, and what Undo removes', () {
      final until = DateTime.utc(2026, 12, 24, 10);
      expect(
        jsonDecode(
          const HomeScreenNote('Added', undo: 'e1').encode(until: until),
        ),
        {'text': 'Added', 'undo': 'e1', 'until': until.millisecondsSinceEpoch},
      );
      expect(
        jsonDecode(const HomeScreenNote.problem('Oh').encode(until: until)),
        {'text': 'Oh', 'problem': true, 'until': until.millisecondsSinceEpoch},
      );
      expect(
        const HomeScreenNote.problem('Oh').stays,
        greaterThan(const HomeScreenNote('Added').stays),
      );
    });
  });
}
