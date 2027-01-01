import 'package:everybit/ui/period_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// The life of one tracker, seen from every screen that knows it.
void main() {
  setUpAll(loadFont);

  /// Three days of coffee and mood, with 6 cups in all.
  Future<Journey> withCoffee(WidgetTester tester) async {
    final me = Journey(tester, at: DateTime(2026, 12, 24, 9));
    await me.open();
    for (final (i, cups) in const ['2', '3', '1'].indexed) {
      await me.waitUntil(DateTime(2026, 12, 24 + i, 9));
      await me.log('Coffee', value: cups);
      await me.log('Mood', value: '4');
    }
    return me;
  }

  Future<List<String>> card(Journey me, String name) async {
    final f = find.ancestor(
      of: find.text(name),
      matching: find.byType(FigureCard),
    );
    await me.reach(f);
    return me.wordsIn(f);
  }

  testWidgets('deleted, brought back and deleted for good, every screen '
      'follows', (tester) async {
    final me = await withCoffee(tester);
    await me.tab('Trends');
    await me.choose('What to show', 'Coffee');
    expect(me.words, contains(startsWith('Average 2.5 cups on days')));
    await me.tapText('Ask about your numbers');
    const question = 'How much coffee this week?';
    expect(await me.ask(question), contains('You logged 5 cups in all'));
    expect(await me.back(), isTrue);

    await me.trackerMenu('Coffee', 'Delete');
    await me.wait(Journey.messageTime);
    // No longer offered, and what you logged stays, under its name.
    await me.tab('Today');
    expect(me.tile('Coffee'), findsNothing);
    expect(await me.logged(), [
      ('09:00', 'Mood, 4 of 5'),
      ('09:00', 'Coffee, 1 cup'),
    ]);
    await me.openAdd();
    expect(find.text('Coffee'), findsNothing);
    await me.tapText('Close');
    await me.tapText('Week');
    expect(find.text('6 things logged on 3 days so far'), findsOneWidget);
    expect(await card(me, 'Coffee (deleted)'), contains('2.5 cups'));
    await me.tapText('Month');
    expect(await card(me, 'Coffee (deleted)'), contains('2.5 cups'));
    await me.tab('Trends');
    expect(find.text('Coffee (deleted)'), findsWidgets);
    expect(me.words, contains(startsWith('Average 2.5 cups on days')));
    await me.tapText('Ask about your numbers');
    expect(await me.ask(question), isNot(contains('cups in all')));
    await me.back();

    // An entry of it can still be put right.
    await me.tab('Today');
    await me.tapText('Day');
    await me.tapText('Coffee, 1 cup');
    await me.type('Amount', '4');
    await me.tap(button('Save'));

    await me.trackerMenu('Coffee', 'Bring back');
    await me.tab('Today');
    expect(me.tileSays('Coffee'), '4 cups');
    await me.tapText('Week');
    expect(
      await card(me, 'Coffee'),
      containsAll(['2.5 cups', 'Today so far: 4 cups']),
    );
    await me.tab('Trends');
    await me.tapText('Ask about your numbers');
    expect(await me.ask(question), contains('you logged 4 cups'));
    await me.back();

    await me.trackerMenu('Coffee', 'Delete');
    await me.trackerMenu('Coffee', 'Delete for good');
    expect(find.textContaining('This also deletes its 3 entries'), findsOne);
    await me.tap(button('Delete for good'));
    expect(
      find.text('Coffee and its 3 entries deleted for good'),
      findsOneWidget,
    );
    expect(find.text('Coffee'), findsNothing);
    await me.tab('Today');
    await me.tapText('Week');
    expect(find.text('3 things logged on 3 days so far'), findsOneWidget);
    expect(find.textContaining('Coffee (deleted)'), findsNothing);

    // Even now, Undo has it all.
    await me.tapText('Undo');
    expect(find.text('6 things logged on 3 days so far'), findsOneWidget);
    await me.trackerMenu('Coffee', 'Bring back');
    await me.tab('Today');
    await me.tapText('Day');
    expect(me.tileSays('Coffee'), '4 cups');
  });

  testWidgets(
    'another unit reaches the days, the usual, the goal and Explain',
    (tester) async {
      final me = await withCoffee(tester);
      await me.tab('Trackers');
      await me.tapText('Coffee');
      await me.tapText('At most');
      await me.type('At most, each day', '2');
      await me.tap(button('Save tracker'));

      await me.tapText('Coffee');
      await me.type('Unit', 'ml');
      await me.tap(button('Save tracker'));
      await me.tapText('Convert them');
      await tester.enterText(find.byType(TextField).last, '150');
      await me.tap(button('Save'));
      expect(find.text('Amount in ml, at most 300 ml a day'), findsOneWidget);

      await me.tab('Today');
      expect(me.tileSays('Coffee'), '150 of at most 300 ml');
      await me.tap(find.byTooltip('Log 150 ml of Coffee'));
      expect(me.tileSays('Coffee'), '300 of at most 300 ml');
      await me.tap(find.byTooltip('Previous day'));
      expect(me.tileSays('Coffee'), '450 of at most 300 ml, 150 ml over');
      await me.tapText('Week');
      // 300 and 450 ml, on the two days that are over.
      expect(
        await card(me, 'Coffee'),
        containsAll(['375 ml', 'Today so far: 300 ml']),
      );
      await me.tab('Trends');
      await me.tapText('Ask about your numbers');
      expect(
        await me.ask('How much coffee this week?'),
        allOf(contains('You logged 750 ml in all'), isNot(contains('cup'))),
      );
    },
  );
}
