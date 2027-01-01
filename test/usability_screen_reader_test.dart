import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// What someone hears who uses the app with TalkBack.
void main() {
  setUpAll(loadFont);

  SemanticsData stop(WidgetTester tester, Pattern label) {
    final found = [
      for (final d in stops(tester))
        if (d.label.contains(label)) d,
    ];
    expect(found, isNotEmpty, reason: 'nothing says “$label”');
    return found.first;
  }

  testWidgets('every screen says its name as a heading', (tester) async {
    final semantics = tester.ensureSemantics();
    final w = await World.open(tester);
    for (final (path, name) in [
      ('/trends', 'Trends'),
      ('/trackers', 'Trackers'),
      ('/data', 'Your data'),
      ('/add', 'Add to today'),
      ('/log/water', 'Water'),
      ('/tracker', 'New tracker'),
      ('/tracker/water', 'Edit tracker'),
      ('/medicines', 'Medicines'),
      ('/medicine', 'New medicine'),
      ('/open-doses', 'Not marked'),
      ('/sleep/2026-12-26', 'Sleep'),
      ('/score', 'Your own score'),
      ('/explain', 'Explain'),
      ('/connect', 'Connect Fitbit'),
      ('/evening', 'Evening reminder'),
      ('/health-privacy', 'Your health data'),
    ]) {
      await w.go(path);
      expect(
        stops(tester)
            .where((d) => d.flagsCollection.isHeader)
            .map((d) => d.label),
        contains(name),
        reason: path,
      );
      await w.home();
    }
    semantics.dispose();
  });

  testWidgets(
    'what you choose is said to be chosen, and the one before not any '
    'more',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final w = await World.open(tester);
      Future<void> choose(String from, String to) async {
        Tristate chosen(String label) => stops(tester)
            .firstWhere((d) => d.label.split('\n').contains(label) && canTap(d))
            .flagsCollection
            .isSelected;
        await w.reach(find.text(to));
        expect(chosen(from), Tristate.isTrue, reason: from);
        expect(chosen(to), Tristate.isFalse, reason: to);
        await w.tap(find.text(to));
        expect(chosen(from), Tristate.isFalse, reason: '$from, after $to');
        expect(chosen(to), Tristate.isTrue, reason: '$to, once tapped');
      }

      await choose('Day', 'Week');
      await choose('Today', 'Trends');
      await choose('28 days', '7 days');
      await w.home();
      await w.go('/log/ate_out');
      await w.tapText('Yes');
      await choose('Yes', 'No');
      await w.home();
      await w.go('/log/mood');
      await w.tapText('4');
      await choose('4', '2');
      await w.home();
      await w.go('/tracker/water');
      await choose('Amount', 'Words');
      await w.home();
      semantics.dispose();
    },
  );

  testWidgets('a switch says whether it is on', (tester) async {
    final semantics = tester.ensureSemantics();
    final w = await World.open(tester);
    for (final (path, label, before) in [
      ('/tracker/water', 'Show on Today', true),
      ('/evening', 'Remind me to log', true),
      ('/score', 'Show my score on Trends', true),
      ('/log/water', 'Keep as a usual', false),
      ('/medicine', 'Remind me', true),
    ]) {
      await w.go(path);
      await w.reach(find.text(label));
      Tristate on() => stop(tester, label).flagsCollection.isToggled;
      expect(on(), before ? Tristate.isTrue : Tristate.isFalse, reason: label);
      await w.tap(find.text(label));
      expect(on(), before ? Tristate.isFalse : Tristate.isTrue, reason: label);
      await w.home();
    }
    semantics.dispose();
  });

  testWidgets('a button that does nothing yet says so', (tester) async {
    final semantics = tester.ensureSemantics();
    await World.open(tester);
    SemanticsData next() =>
        stops(tester).firstWhere((d) => d.tooltip == 'Next day');
    expect(next().flagsCollection.isEnabled, Tristate.isFalse);
    expect(canTap(next()), isFalse);
    await tester.tap(find.byTooltip('Previous day'));
    await tester.pumpAndSettle();
    expect(next().flagsCollection.isEnabled, Tristate.isTrue);
    expect(canTap(next()), isTrue);
    semantics.dispose();
  });

  testWidgets('buttons that look alike say what they are for', (tester) async {
    final semantics = tester.ensureSemantics();
    final w = await World.open(tester);
    Future<void> hear(List<String> expected) async {
      final said = <String>{};
      final list = frontList(tester);
      list?.position.jumpTo(0);
      while (true) {
        await tester.pumpAndSettle();
        said.addAll(stops(tester).where(canTap).map(saidAt));
        final p = list?.position;
        if (p == null || p.pixels >= p.maxScrollExtent) break;
        p.jumpTo((p.pixels + 200).clamp(0, p.maxScrollExtent));
      }
      expect(said, containsAll(expected));
    }

    await hear(['Coffee | Throw away', 'Meals | Throw away']);
    await w.tap(find.text('2 deleted entries'));
    await hear([
      'Bring back Water, 300 ml, at 11:00',
      'Bring back Water, 150 ml, at 12:00',
    ]);
    await w.home();
    await w.go('/explain');
    await hear([
      'How did you sleep last night? | Delete this answer',
      'How many steps today? | Delete this answer',
    ]);
    await w.home();
    await w.go('/trends');
    await hear(['Explain: Time asleep', 'Explain: Your own score']);
    await w.home();
    semantics.dispose();
  });

  testWidgets('the doses of the last week are a button that says how many you '
      'took', (tester) async {
    final semantics = tester.ensureSemantics();
    final w = await World.open(tester);
    await w.go('/medicines');
    await w.reach(find.text('Last 7 days'));
    final week = stop(tester, 'Last 7 days');
    expect(week.flagsCollection.isButton, isTrue);
    expect(week.hasAction(SemanticsAction.tap), isTrue);
    expect(week.label, matches(RegExp(r'\d+ of \d+ doses taken')));
    expect(week.label, contains('not marked'));
    semantics.dispose();
  });

  testWidgets('a list is read one row at a time', (tester) async {
    final semantics = tester.ensureSemantics();
    final w = await World.open(tester);
    Future<void> check(String path, List<String> rows) async {
      await w.go(path);
      await w.reach(find.textContaining(rows.first));
      final heard = <String>{};
      for (final d in stops(tester)) {
        final inIt = rows.where(d.label.contains).toList();
        expect(inIt.length, lessThan(2), reason: '$path: “${d.label}”');
        heard.addAll(inIt);
      }
      expect(heard, containsAll(rows), reason: path);
      await w.home();
    }

    await check('/medicines', ['2 drops, 14:00', '1 tablet, 12:00']);
    await check('/open-doses', ['2 drops, 14:00', '1 tablet, 12:00']);
    await check('/score', ['Full points from 7 h', 'Full points from 8,000']);
    semantics.dispose();
  });

  testWidgets('the arc of your day is said in words, with what it shows', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final w = await World.open(tester);
    final arc = stop(tester, RegExp('^7 h 14 min'));
    expect(arc.label, contains('From 23:10 to 06:52'));
    expect(arc.label, contains('6 things logged'));
    expect(arc.label, contains('Next dose at 21:00'));
    // With a day that has other numbers, it says those.
    await w.tap(find.byTooltip('Previous day'));
    final before = stops(tester).firstWhere((d) => d.label.contains('asleep'));
    expect(before.label, isNot(contains('7 h 14 min')));
    expect(before.label, isNot(contains('Next dose')));
    semantics.dispose();
  });
}
