import 'package:everybit/ui/period_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// The first days with the app, through the screens only.
void main() {
  setUpAll(loadFont);

  testWidgets('from an empty app to a goal reached, with a slip put right on '
      'the way', (tester) async {
    final me = Journey(tester);
    await me.open();
    expect(find.text('Your day starts here'), findsOneWidget);
    expect(me.tileSays('Water'), '0 ml');

    // The first glass, from the plus on its tile.
    await me.tap(find.byTooltip('Log 250 ml of Water'));
    expect(find.text('Your day starts here'), findsNothing);
    expect(find.text('thing logged today'), findsOneWidget);
    expect(me.tileSays('Water'), '250 ml');

    // A goal, set from where you log it.
    await me.openTile('Water');
    await me.tap(find.byTooltip('Edit tracker'));
    await me.tapText('At least');
    await me.type('At least, each day', '1000');
    await me.tap(button('Save tracker'));
    await me.type('Amount', '7500'); // Meant as 750.
    await me.tap(button('Save'));
    expect(me.tileSays('Water'), '7.75 of 1 L, goal met');

    await me.tapText('Water, 7.5 L');
    await me.type('Amount', '500');
    await me.tap(button('Save'));
    expect(me.tileSays('Water'), '0.75 of 1 L');
    await me.log('Water');
    expect(me.tileSays('Water'), '1 of 1 L, goal met');
    expect(find.text('things logged today'), findsOneWidget);

    // Undo takes back that glass, and only that.
    await me.tapText('Undo');
    expect(me.tileSays('Water'), '0.75 of 1 L');
    expect(
      [for (final e in await me.repo.entriesOn(me.today)) e.number],
      [250, 500],
    );
  });

  testWidgets('a week of use reads the same on every screen', (tester) async {
    // A Sunday, the first day of the week on this phone.
    final me = Journey(tester, at: DateTime(2026, 12, 20, 9));
    await me.open();
    const water = [750, 1000, 500, 1250, 1500, 750, 250];
    const mood = [3, 4, 2, 5, 4, 3, 4];
    for (final (i, ml) in water.indexed) {
      await me.waitUntil(DateTime(2026, 12, 20 + i, 9));
      await me.tap(find.byTooltip('Log 250 ml of Water'));
      if (ml > 250) await me.log('Water', value: '${ml - 250}');
      await me.log('Mood', value: '${mood[i]}');
      if (i.isEven) await me.log('Coffee');
    }

    // The six days that are over: 5.75 L in all is 958 ml a day, and a mood of
    // 21 in all is 3.5. Coffee is counted only on the three days that had it.
    await me.tapText('Week');
    expect(me.words, contains('24 things logged on 7 days so far'));
    Future<void> expectCard(String name, List<String> says) async {
      final card = find.ancestor(
        of: find.text(name),
        matching: find.byType(FigureCard),
      );
      await me.reach(card);
      expect(me.wordsIn(card), containsAll(says));
    }

    await expectCard('Water', ['958 ml', 'a day', 'Today so far: 250 ml']);
    await expectCard('Coffee', ['1 cup', 'a logged day', 'On 3 of 6 days']);
    await expectCard('Mood', ['3.5', 'of 5', 'Today so far: 4 of 5']);

    await me.tapText('Month');
    await me.reach(find.text('24 things logged on 7 days so far'));
    await expectCard('Water', ['958 ml', 'a day', 'Today so far: 250 ml']);
    await expectCard('Coffee', ['1 cup', 'a logged day']);
    await expectCard('Mood', ['3.5', 'of 5']);

    // The best day opens, and shows what it was judged by.
    await me.tapText('Wednesday 23');
    expect(find.text('Wednesday 23 December'), findsOneWidget);
    expect((me.tileSays('Mood'), me.tileSays('Water')), ('5 of 5', '1.25 L'));

    await me.tab('Trends');
    await me.reach(
      find.textContaining('Average 958 ml on days you logged it (6 of 28)'),
    );
    await me.tapText('See every day');
    for (final (day, value) in const [
      ('Fri 25 Dec', '750 ml'),
      ('Thu 24 Dec', '1.5 L'),
      ('Wed 23 Dec', '1.25 L'),
      ('Tue 22 Dec', '500 ml'),
      ('Mon 21 Dec', '1 L'),
      ('Sun 20 Dec', '750 ml'),
      ('Sat 19 Dec', 'Nothing'),
    ]) {
      final row = find.ancestor(
        of: find.text(day),
        matching: find.byType(MergeSemantics),
      );
      await me.reach(row);
      expect(
        find.descendant(of: row, matching: find.text(value)),
        findsOneWidget,
        reason: day,
      );
    }

    await me.tapText('Ask about your numbers');
    for (final (question, answers) in const [
      (
        'How much water did I drink this week?',
        ['5.75 L in all', 'you logged 958 ml', 'Today so far: you logged 250'],
      ),
      ('How much water in December?', ['5.75 L in all', 'you logged 958 ml']),
      ('Water on Thursday', ['On Thursday 24 December you logged 1.5 L']),
      ('How much water yesterday?', ['Yesterday you logged 750 ml']),
      ('Coffee this week', ['3 cups in all', 'on 3 of 6 days this week']),
      ('My mood this week', ['your rating was 3.5 of 5']),
    ]) {
      await me.type('Question', question);
      await me.tap(find.byTooltip('Ask'));
      for (final answer in answers) {
        expect(find.textContaining(answer), findsOneWidget, reason: question);
      }
    }
  });

  testWidgets('an entry on the wrong day moves, on every screen, and back with '
      'Undo', (tester) async {
    final me = Journey(tester, at: DateTime(2026, 12, 25, 21));
    await me.open();
    await me.log('Mood', value: '2');
    await me.waitUntil(DateTime(2026, 12, 26, 8, 30));
    // Written down in the morning for the evening before, on the wrong day.
    await me.log('Mood', value: '4', note: 'After the walk');
    await me.log('Coffee');
    expect(me.tileSays('Mood'), '4 of 5');

    await me.tapText('Mood, 4 of 5');
    await me.tap(find.byTooltip('Change the day'));
    await me.pickDay(25);
    await me.tap(find.byTooltip('Change the time'));
    await me.pickTime('19:45');
    await me.tap(button('Save'));
    expect(find.text('Mood, 4 of 5 saved to yesterday'), findsOneWidget);
    expect(me.tileSays('Mood'), 'Tap to log');
    expect(find.text('thing logged today'), findsOneWidget);

    await me.tap(find.byTooltip('Previous day'));
    expect(me.tileSays('Mood'), '3.0 of 5 on average');
    // In the order of the day, the last one first.
    expect(await me.logged(), [
      ('21:00', 'Mood, 2 of 5'),
      ('19:45', 'Mood, 4 of 5'),
    ]);
    await me.tapText('Week');
    expect(find.text('3 things logged on 2 days so far'), findsOneWidget);

    await me.tapText('Undo');
    await me.tapText('Day');
    expect(me.tileSays('Mood'), '2 of 5');
    await me.tapText('Back to today');
    expect(me.tileSays('Mood'), '4 of 5');
    expect(await me.logged(), [
      ('08:30', 'Coffee, 1 cup'),
      ('08:30', 'Mood, 4 of 5'),
    ]);
  });
}
