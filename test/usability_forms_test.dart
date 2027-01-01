import 'package:everybit/data/draft_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Typing into the forms: the right keyboard, what it covers, what is wrong and
// what happens to it when you go back.
void main() {
  setUpAll(loadFont);

  EditableText typing(WidgetTester tester, String label) => tester.widget(
    find.descendant(of: field(label), matching: find.byType(EditableText)),
  );

  /// Every form with a Save at the bottom, by what it is for.
  Future<Map<String, String>> forms(World w) async {
    final all = await w.medicines.medicines();
    final entries = await w.repo.entriesOn(World.today);
    return {
      'an amount': '/log/${(await w.tracker('Weight')).id}',
      'words': '/log/meals',
      'a rating': '/log/mood',
      'an entry': '/entry/${entries.firstWhere((e) => e.note != null).id}',
      'a new tracker': '/tracker',
      'a tracker': '/tracker/water',
      'a new medicine': '/medicine',
      'a medicine': '/medicine/${all.firstWhere((m) => m.name == 'Iron').id}',
    };
  }

  // None of the forms is one that was left before.
  Future<World> open(
    WidgetTester tester, {
    Setting setting = const Setting('phone'),
  }) => World.open(
    tester,
    setting: setting,
    before: (w) async {
      final drafts = DraftStore(w.repo.db, now: () => World.now);
      await drafts.drop('/log/coffee');
      await drafts.drop('/log/meals');
    },
  );

  testWidgets('numbers get a keyboard with digits and a decimal point, and '
      'words get letters', (tester) async {
    final w = await open(tester);
    Future<void> check(String label, {required bool digits}) async {
      await w.reach(field(label));
      expect(
        typing(tester, label).keyboardType,
        digits
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        reason: label,
      );
    }

    await w.go('/log/water');
    await check('Amount', digits: true);
    await check('Note', digits: false);
    await w.home();

    await w.go('/tracker/water');
    await check('Name', digits: false);
    await check('Unit', digits: false);
    await check('Usual amount', digits: true);
    await check('At least, each day', digits: true);
    await w.tapText('New usual');
    await check('Amount', digits: true);
    await w.home();

    await w.go('/medicine');
    // "2 tablets", so not only digits.
    await check('Dose', digits: false);
  });

  testWidgets('from the name, the keyboard goes on to the next field', (
    tester,
  ) async {
    final w = await open(tester);
    for (final path in ['/tracker', '/medicine']) {
      await w.go(path);
      expect(
        typing(tester, 'Name').textInputAction,
        TextInputAction.next,
        reason: path,
      );
      await w.home();
    }

    await w.go('/medicine');
    await tester.enterText(field('Name'), 'Zinc 2');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    expect(typing(tester, 'Dose').focusNode.hasFocus, isTrue);
  });

  for (final text in [1.0, 2.0]) {
    testWidgets(
      'with the keyboard open on a small phone and text of $text, you '
      'see what you type and can save it',
      (tester) async {
        final w = await open(
          tester,
          setting: Setting('small phone', size: Setting.small, text: text),
        );
        for (final MapEntry(key: name, value: path) in (await forms(
          w,
        )).entries) {
          await w.go(path);
          final count = find.byType(TextField, skipOffstage: false);
          for (var i = 0; i < count.evaluate().length; i++) {
            tester.view.viewInsets = FakeViewPadding.zero;
            await tester.pumpAndSettle();
            final f = count.at(i);
            await w.reach(f);
            await tester.tap(f);
            // As high as Android's own keyboard on a phone of this size.
            tester.view.viewInsets = const FakeViewPadding(bottom: 250);
            await tester.pumpAndSettle();
            final where = 'field ${i + 1} of the form for $name';
            final save = find.descendant(
              of: find.byType(BottomButton),
              matching: find.byType(FilledButton),
            );
            expect(save.hitTestable(), findsOneWidget, reason: where);
            expect(
              tester.getBottomLeft(save).dy,
              lessThanOrEqualTo(568 - 250),
              reason: 'Save, at $where',
            );
            final line = tester.getRect(
              find.descendant(of: f, matching: find.byType(EditableText)),
            );
            expect(
              line.bottom,
              lessThanOrEqualTo(tester.getTopLeft(save).dy + .5),
              reason: 'what you type is behind Save, at $where',
            );
            expect(
              line.top,
              greaterThanOrEqualTo(
                tester.getBottomLeft(find.byType(AppBar)).dy,
              ),
              reason: 'what you type is behind the title, at $where',
            );
            expect(tester.takeException(), isNull, reason: where);
          }
          tester.view.viewInsets = FakeViewPadding.zero;
          await w.home();
        }
      },
    );
  }

  testWidgets('Back keeps what you typed until you say it can go', (
    tester,
  ) async {
    final w = await open(tester);
    for (final MapEntry(key: name, value: path) in (await forms(w)).entries) {
      await w.go(path);
      final first = find.byType(TextField).first;
      await tester.enterText(first, 'Half a word');
      await tester.pumpAndSettle();

      await w.back();
      expect(find.text('Leave without saving?'), findsOneWidget, reason: name);
      await w.tapText('Stay');
      expect(find.text('Half a word'), findsOneWidget, reason: name);

      // A second Back closes only the question.
      await w.back();
      await w.back();
      expect(find.text('Leave without saving?'), findsNothing, reason: name);
      expect(find.text('Half a word'), findsOneWidget, reason: name);

      await w.back();
      await w.tapText('Leave');
      expect(find.byType(BottomButton), findsNothing, reason: name);
    }
  });

  testWidgets('Back leaves a form at once when you changed nothing', (
    tester,
  ) async {
    final w = await open(tester);
    for (final MapEntry(key: name, value: path) in (await forms(w)).entries) {
      await w.go(path);
      expect(find.byType(BottomButton), findsOneWidget, reason: name);
      await w.back();
      expect(find.byType(AlertDialog), findsNothing, reason: name);
      expect(find.byType(BottomButton), findsNothing, reason: name);
    }
  });

  group('what is wrong', () {
    /// Whether a screen reader is told of [message] when it shows up.
    bool isAnnounced(WidgetTester tester, String message) => stops(
      tester,
    ).any((d) => d.flagsCollection.isLiveRegion && d.label.contains(message));

    testWidgets('is said at a text field, with the cursor in it', (
      tester,
    ) async {
      final w = await open(tester);
      for (final (path, label, message) in [
        ('/log/${(await w.tracker('Weight')).id}', 'Amount', 'Enter an amount'),
        ('/log/meals', 'What was it?', 'Write'),
        ('/tracker', 'Name', 'name'),
        ('/medicine', 'Name', 'name'),
      ]) {
        await w.go(path);
        await w.tap(find.byType(BottomButton));
        final shown = tester
            .widget<InputDecorator>(
              find.descendant(
                of: field(label),
                matching: find.byType(InputDecorator),
              ),
            )
            .decoration
            .errorText;
        expect(shown, contains(message), reason: path);
        expect(typing(tester, label).focusNode.hasFocus, isTrue, reason: path);
        await w.home();
      }
    });

    testWidgets('is read out where there is no text field', (tester) async {
      final semantics = tester.ensureSemantics();
      final w = await open(tester);
      await w.go('/log/mood');
      await w.tap(button('Save'));
      expect(isAnnounced(tester, 'Choose'), isTrue);
      await w.home();

      await w.go('/medicine');
      await tester.enterText(field('Name'), 'Zinc 2');
      await tester.enterText(field('Dose'), '1 tablet');
      await w.tap(button('Save medicine'));
      expect(isAnnounced(tester, 'time'), isTrue);
      semantics.dispose();
    });

    testWidgets('a time that hasn’t come yet is read out as you choose it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final w = await open(tester);
      final wall = World.today.wallAt(23, 0);
      await w.go('/log/mood');
      final when = tester.widget<WhenField>(find.byType(WhenField));
      expect(isAnnounced(tester, WhenField.notYet), isFalse);
      // What the clock hands over once you pick 23:00 there.
      when.onChanged(wall);
      await tester.pumpAndSettle();
      expect(find.text(WhenField.notYet), findsOneWidget);
      expect(isAnnounced(tester, WhenField.notYet), isTrue);
      semantics.dispose();
    });

    testWidgets('amounts that a new unit would make too large are read out', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final w = await World.open(
        tester,
        before: (w) async {
          await w.repo.createTracker(
            const TrackerDraft(
              name: 'Salt',
              type: TrackerType.amount,
              unit: 'g',
            ),
          );
          await w.log('Salt', 9, number: 9e8);
        },
      );
      await w.go('/tracker/${(await w.tracker('Salt')).id}');
      await w.reach(field('Unit'));
      await tester.enterText(field('Unit'), 'mg');
      await w.tap(button('Save tracker'));
      await w.tap(button('Save'));
      const message = 'Some amounts are too large or too small for that.';
      expect(find.text(message), findsOneWidget);
      expect(isAnnounced(tester, message), isTrue);
      semantics.dispose();
    });
  });

  testWidgets(
    'a form jumps to what is wrong for whoever asked for less motion, '
    'and scrolls there for anyone else',
    (tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final w = await open(
        tester,
        setting: const Setting('small phone', size: Setting.small),
      );

      /// Whether the page still moves a moment after Save.
      Future<bool> glides() async {
        await w.go('/medicine');
        await tester.enterText(field('Name'), 'Zinc 2');
        final list = frontList(tester)!;
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.tap(button('Save medicine'));
        await tester.pump();
        await tester.pump();
        final first = list.position.pixels;
        await tester.pumpAndSettle();
        final moves = list.position.pixels != first;
        await w.home();
        return moves;
      }

      expect(await glides(), isTrue);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pumpAndSettle();
      expect(await glides(), isFalse);
    },
  );
}
