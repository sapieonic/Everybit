import 'package:everybit/domain/home_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'journey.dart';
import 'widget_helpers.dart';

/// What the app does outside itself, on the lock screen and the home screen,
/// while it is open or closed. It has to agree with what the app shows.
void main() {
  setUpAll(loadFont);

  Finder pick(String tracker) => find.widgetWithText(CheckboxListTile, tracker);

  testWidgets(
    'the evening reminder asks for what was picked, also after one of '
    'them is deleted and is back',
    (tester) async {
      final me = Journey(tester);
      int cameSoFar() => me.evenings.came.length;
      await me.open();
      await me.tab('Trackers');
      await me.tapText('Evening reminder');
      await me.tapText('Remind me to log');
      await me.tap(pick('Coffee'));
      await me.tap(pick('Mood'));
      await me.back();

      // Water was not picked, so it changes nothing. Coffee alone isn't enough.
      await me.tab('Today');
      await me.log('Water');
      await me.log('Coffee');
      await me.waitUntil(DateTime(2026, 12, 26, 21, 1));
      expect(cameSoFar(), 1);
      expect(me.evenings.screen, hasLength(1));
      // Logging the rest takes it off the screen.
      await me.log('Mood', value: '4');
      expect(me.evenings.screen, isEmpty);

      // Without Coffee, Mood is all there is to wait for.
      await me.waitUntil(DateTime(2026, 12, 27, 12));
      await me.trackerMenu('Coffee', 'Delete');
      await me.tab('Today');
      await me.log('Mood', value: '3');
      await me.waitUntil(DateTime(2026, 12, 27, 22));
      expect(cameSoFar(), 1);

      // Back, it is asked about again, as it was picked.
      await me.waitUntil(DateTime(2026, 12, 28, 12));
      await me.trackerMenu('Coffee', 'Bring back');
      await me.tapText('Evening reminder');
      expect(tester.widget<CheckboxListTile>(pick('Coffee')).value, isTrue);
      await me.back();
      await me.tab('Today');
      await me.log('Mood', value: '3');
      await me.waitUntil(DateTime(2026, 12, 28, 21, 1));
      expect(cameSoFar(), 2);

      // Only Coffee is left to log, so a tap opens that.
      me.evenings.tapped.add(me.evenings.screen.keys.single);
      await me.settle();
      expect(me.path, startsWith('/log/'));
      expect(find.text('Coffee'), findsWidgets);
      await me.tap(button('Save'));
      expect(me.tileSays('Coffee'), '1 cup');
      expect(me.evenings.screen, isEmpty);
    },
  );

  testWidgets('a tap on the widget shows in the open app, and the widget '
      'follows the app', (tester) async {
    final me = Journey(tester);
    HomeScreenContent widget() => me.homeScreen.shown.last;
    Map<String, String> numbers() => {
      for (final n in widget().numbers) n.label: n.value,
    };
    String link(String button) {
      final b = widget().buttons.firstWhere((b) => b.title == button);
      return 'everybit://widget/log?code=${b.code}'
          '&at=${me.now.millisecondsSinceEpoch}';
    }

    await me.open();
    expect(numbers()['Water'], '–');
    await me.tapWidget(link('Water'));
    expect(me.tileSays('Water'), '250 ml');
    expect(numbers()['Water'], '250 ml');
    expect(await me.logged(), [('15:40', 'Water, 250 ml')]);

    final note = me.homeScreen.notes.last;
    expect(note.text, 'Water, 250 ml added');
    await me.tapWidget('everybit://widget/undo?entry=${note.undo}');
    expect(me.tileSays('Water'), '0 ml');
    expect(numbers()['Water'], '–');

    // The button on the home screen still says 250 ml when the usual amount
    // changes, so an old one saves nothing.
    final old = link('Water');
    await me.tab('Trackers');
    await me.tapText('Water');
    await me.type('Usual amount', '300');
    await me.tap(button('Save tracker'));
    expect(widget().buttons.first.detail, '300 ml');
    await me.tapWidget(old);
    await me.tab('Today');
    expect(me.tileSays('Water'), '0 ml');
    await me.tapWidget(link('Water'));
    expect(me.tileSays('Water'), '300 ml');

    // The next day begins on both.
    await me.waitUntil(DateTime(2026, 12, 27, 9));
    expect(me.tileSays('Water'), '0 ml');
    expect(numbers()['Water'], '–');
  });

  testWidgets('a tap on the widget opens Add, and never drops what is being '
      'typed', (tester) async {
    final me = Journey(tester);
    await me.open();
    await me.openTile('Meals');
    await me.type('What was it?', 'Lentil soup');
    me.homeScreen.taps.add(HomeScreenTarget.add);
    await me.settle();
    expect(me.path, '/add');
    await me.tapText('Close');
    expect(find.text('Lentil soup'), findsOneWidget);
    await me.tap(button('Save'));
    expect(await me.logged(), [('15:40', 'Meals, Lentil soup')]);
  });
}
