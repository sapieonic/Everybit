import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/common.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'widget_helpers.dart';

/// The form that logs one entry, in the whole app.
void main() {
  late Repository repo;
  var now = DateTime(2026, 12, 26, 15, 40);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(360, 780),
    double text = 1,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    now = DateTime(2026, 12, 26, 15, 40);
    repo = widgetRepo(now: () => now);
    await repo.addStarters();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<Tracker> tracker(String name) async =>
      (await repo.trackers()).singleWhere((t) => t.name == name);
  Future<Entry> only(LocalDay day) async => (await repo.entriesOn(day)).single;
  String shown(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;

  Future<void> pickClock(WidgetTester tester, int hour, int minute) async {
    await tap(tester, find.byTooltip('Change the time'));
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, '$hour');
    await tester.enterText(inputs.last, '$minute');
    await tap(tester, find.text('OK'));
  }

  Future<void> changeUnit(WidgetTester tester, String unit) async {
    await tap(tester, find.byTooltip('Edit tracker'));
    await tester.scrollUntilVisible(
      field('Unit'),
      150,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.enterText(field('Unit'), unit);
    await tap(tester, button('Save tracker'));
  }

  group('an amount that is not one number', () {
    for (final (typed, why) in [
      ('120/80', 'Only one number fits here.'),
      ('120-80', 'Only one number fits here.'),
      ('-5', 'Enter an amount above zero.'),
      ('250 ml', 'Write only the number, such as 1500 or 1.5.'),
      ('1,500', 'Enter an amount with up to two decimals'),
      ('', 'Enter an amount'),
    ]) {
      testWidgets('“$typed” stays, and Save says why', (tester) async {
        await start(tester);
        await tap(tester, find.text('Water'));
        await tester.enterText(field('Amount'), typed);
        await tap(tester, button('Save'));
        expect(shown(tester, 'Amount'), typed);
        expect(find.textContaining(why), findsOneWidget);
        // At the field, so it doesn't go by itself.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: field('Amount'),
            matching: find.textContaining(why),
          ),
          findsOneWidget,
        );
        expect(await repo.entriesOn(today), isEmpty);
        // Gone once you put it right.
        await tester.enterText(field('Amount'), '120');
        await tester.pump();
        expect(find.textContaining(why), findsNothing);
        await tap(tester, button('Save'));
        expect((await only(today)).number, 120);
      });
    }

    testWidgets('and the way to log blood pressure is named', (tester) async {
      await start(tester);
      await tap(tester, find.text('Water'));
      await tester.enterText(field('Amount'), '120/80');
      await tap(tester, button('Save'));
      expect(
        find.textContaining('blood pressure, make two trackers'),
        findsOneWidget,
      );
    });
  });

  testWidgets('what is missing is said at its place, and stays', (
    tester,
  ) async {
    await start(tester);
    for (final (name, why) in [
      ('Meals', 'Write a few words first.'),
      ('Mood', 'Choose a rating from 1 to 5.'),
    ]) {
      await tap(tester, find.text(name));
      await tap(tester, button('Save'));
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text(why), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a name for a usual that is too long is said there', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dosa');
    await tap(tester, find.text('Keep as a usual'));
    await tester.enterText(field('Name for the usual'), 'very ' * 20);
    await tap(tester, button('Save'));
    expect(
      find.descendant(
        of: field('Name for the usual'),
        matching: find.text('Use a shorter name for the usual.'),
      ),
      findsOneWidget,
    );
    expect(await repo.entriesOn(today), isEmpty);
  });

  testWidgets('putting a wrong time right goes back to the day you meant', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dal');
    await pickClock(tester, 1, 40);
    expect(find.text('Yesterday'), findsOneWidget);
    await pickClock(tester, 13, 40);
    expect(find.text('Today'), findsOneWidget);
    await tap(tester, button('Save'));
    expect(find.text('Meals, Dal added'), findsOneWidget);
    await only(today);
  });

  testWidgets('a day you chose yourself stays through every time', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Coffee'));
    await tap(tester, find.byTooltip('Change the day'));
    await tap(tester, find.text('20'));
    await tap(tester, find.text('OK'));
    await pickClock(tester, 1, 40);
    expect(find.text('Sun 20 Dec'), findsOneWidget);
    expect(find.textContaining('01:40 on Mon 21 Dec counts'), findsOneWidget);
    await pickClock(tester, 13, 40);
    expect(find.text('Sun 20 Dec'), findsOneWidget);
    // Yesterday, once you agree to it, is your choice too.
    await tap(tester, find.byTooltip('Change the day'));
    await tap(tester, find.text('26'));
    await tap(tester, find.text('OK'));
    await pickClock(tester, 1, 40);
    await tap(tester, find.byTooltip('Change the day'));
    await tap(tester, find.text('OK'));
    await pickClock(tester, 13, 40);
    expect(find.text('Yesterday'), findsOneWidget);
  });

  testWidgets('the time of a dose goes back to its day too', (tester) async {
    // As the question "When did you take it?" uses it.
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    now = DateTime(2026, 12, 26, 8);
    const abroad = Duration(hours: 5, minutes: 30);
    var moment = Moment.fromWall(DateTime.utc(2026, 12, 25, 22), abroad);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) => WhenField(
              moment: moment,
              now: now,
              onChanged: (wall) =>
                  setState(() => moment = Moment.fromWall(wall, abroad)),
            ),
          ),
        ),
      ),
    );
    await pickClock(tester, 1, 30);
    expect(moment.wall, DateTime.utc(2026, 12, 26, 1, 30));
    await pickClock(tester, 21, 30);
    expect(moment.wall, DateTime.utc(2026, 12, 25, 21, 30));
    // A day that comes from elsewhere is where the next one starts.
    moment = Moment.fromWall(DateTime.utc(2026, 12, 24, 22), abroad);
    tester.element(find.byType(StatefulBuilder)).markNeedsBuild();
    await tester.pump();
    await pickClock(tester, 21, 0);
    expect(moment.wall, DateTime.utc(2026, 12, 24, 21));
  });

  testWidgets('the line about the day follows the clock at 04:00', (
    tester,
  ) async {
    await start(tester);
    now = DateTime(2026, 12, 27, 3, 59);
    await tap(tester, find.text('Coffee'));
    expect(find.textContaining('counts towards Sat 26 Dec'), findsOneWidget);
    now = DateTime(2026, 12, 27, 4, 2);
    await tester.pump(const Duration(hours: 12, minutes: 25));
    await tester.pumpAndSettle();
    expect(find.textContaining('counts towards'), findsNothing);
    await tap(tester, button('Save'));
    expect(find.text('Coffee, 1 cup added'), findsOneWidget);
    await only(today.addDays(1));
  });

  group('a tracker that changes while you log', () {
    testWidgets('keeps the amount you typed, and says which unit it had', (
      tester,
    ) async {
      await start(tester);
      await tap(tester, find.text('Coffee'));
      await tester.enterText(field('Amount'), '3');
      await changeUnit(tester, 'mug');
      expect(shown(tester, 'Amount'), '3');
      expect(find.text('mug'), findsOneWidget);
      expect(
        find.text('You typed this when the unit was cup. Now it is mug.'),
        findsOneWidget,
      );
      await tap(tester, button('Save'));
      expect((await only(today)).number, 3);
    });

    testWidgets('is followed when you undo the change', (tester) async {
      await start(tester);
      await tap(tester, find.text('Coffee'));
      await tester.enterText(field('Amount'), '3');
      await tester.enterText(field('Note'), 'strong');
      await changeUnit(tester, 'mug');
      await tap(tester, find.text('Undo'));
      expect(find.text('cup'), findsOneWidget);
      expect(find.textContaining('You typed this'), findsNothing);
      await tap(tester, button('Save'));
      final e = await only(today);
      expect((e.number, e.note), (3, 'strong'));
      expect((await tracker('Coffee')).unit, 'cup');
    });

    testWidgets('gives the new usual amount for one you left alone', (
      tester,
    ) async {
      await start(tester);
      await tap(tester, find.text('Water'));
      await tester.enterText(field('Note'), 'cold');
      await changeUnit(tester, 'L');
      expect(shown(tester, 'Amount'), '0.25');
      await tap(tester, find.text('Undo'));
      expect(shown(tester, 'Amount'), '250');
      expect(shown(tester, 'Note'), 'cold');
    });

    testWidgets('moves your words to the note when they have no field', (
      tester,
    ) async {
      await start(tester);
      await tap(tester, find.text('Meals'));
      await tester.enterText(field('What was it?'), 'Dal rice');
      await tester.enterText(field('Note'), 'at home');
      await tap(tester, find.byTooltip('Edit tracker'));
      await tap(tester, find.text('Yes or no'));
      await tap(tester, button('Save tracker'));
      expect(shown(tester, 'Note'), 'Dal rice · at home');
      await tap(tester, button('Save'));
      final e = await only(today);
      expect((e.number, e.words, e.note), (1, null, 'Dal rice · at home'));
    });

    testWidgets('and one that goes and comes back brings your words along', (
      tester,
    ) async {
      await start(tester);
      await tap(tester, find.text('Meals'));
      await tester.enterText(field('What was it?'), 'Dal rice');
      final (kept: _, :undo) = await repo.deleteTracker(await tracker('Meals'));
      await tester.pumpAndSettle();
      expect(find.text('This entry is no longer here.'), findsOneWidget);
      await undo.undo();
      await tester.pumpAndSettle();
      expect(shown(tester, 'What was it?'), 'Dal rice');
    });

    testWidgets('an open entry follows too', (tester) async {
      await start(tester, size: const Size(390, 1600));
      final w = await tracker('Water');
      final (e, _) = await repo.addEntry(
        w,
        at: Moment.fromLocal(now),
        number: 500,
      );
      final undo = await repo.updateTracker(
        w,
        const TrackerDraft(
          name: 'Water',
          type: TrackerType.amount,
          unit: 'L',
          usualAmount: 250,
        ),
        factor: .001,
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Water, 0.5 L'));
      expect(shown(tester, 'Amount'), '0.5');
      await undo.undo();
      await tester.pumpAndSettle();
      expect(shown(tester, 'Amount'), '500');
      await tester.enterText(field('Note'), 'cold');
      await tap(tester, button('Save'));
      expect((await repo.entry(e.id))!.number, 500);
    });
  });

  testWidgets('a usual like the usual amount makes no second button', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Water'));
    await tap(tester, find.text('Keep as a usual'));
    await tap(tester, button('Save'));
    await tap(tester, find.widgetWithText(AddButton, 'Add'));
    expect(find.text('250 ml'), findsOneWidget);
    expect(find.text('Water, 250 ml'), findsNothing);
  });

  testWidgets('a tag finishes the word you began, and replaces no other', (
    tester,
  ) async {
    await start(tester);
    await repo.addEntry(
      await tracker('Meals'),
      at: Moment.fromLocal(now),
      words: 'Dosa',
      tags: ['outside food', 'travel', 'travel light'],
    );
    await tap(tester, find.text('Meals'));
    Future<String> after(String typed, String tag) async {
      await tester.enterText(field('Tags'), typed);
      await tap(tester, find.widgetWithText(ActionChip, tag));
      return shown(tester, 'Tags');
    }

    expect(await after('Out', 'outside food'), 'outside food');
    expect(await after('late, tra', 'travel'), 'late, travel');
    expect(await after('late', 'travel'), 'late, travel');
    expect(await after('late, ', 'travel'), 'late, travel');
    expect(await after('travel', 'travel'), 'travel');
    // A whole tag is no beginning.
    expect(await after('travel', 'travel light'), 'travel, travel light');
  });

  testWidgets('dates in the calendar read as in the rest of the app', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Coffee'));
    await tap(tester, find.byTooltip('Change the day'));
    expect(find.text('Sat 26 Dec'), findsOneWidget);
    expect(find.text('Sat, Dec 26'), findsNothing);
    await tap(tester, find.text('5'));
    expect(find.text('Sat 5 Dec'), findsOneWidget);
  });

  testWidgets('no word above the calendar is cut by large text', (
    tester,
  ) async {
    for (final size in const [Size(320, 700), Size(740, 360)]) {
      await start(tester, size: size, text: 2);
      final coffee = await tracker('Coffee');
      tester.element(find.byType(Scaffold).first).push('/log/${coffee.id}');
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip('Change the day'));
      final calendar = find.byType(DatePickerDialog);
      // To September, the longest there is.
      for (var i = 0; i < 3; i++) {
        await tap(tester, find.byTooltip('Previous month'));
      }
      final words = tester.renderObjectList<RenderParagraph>(
        find.descendant(of: calendar, matching: find.byType(RichText)),
      );
      expect(
        [
          for (final p in words)
            if (p.didExceedMaxLines) p.text.toPlainText(),
        ],
        isEmpty,
        reason: '$size',
      );
      expect(find.text('September 2026'), findsOneWidget);
      expect(find.text('Which day?'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the example for tags is whole with large text', (tester) async {
    await start(tester, size: const Size(320, 700), text: 2);
    final meals = await tracker('Meals');
    tester.element(find.byType(Scaffold).first).push('/log/${meals.id}');
    await tester.pumpAndSettle();
    await tap(tester, field('Tags'));
    expect(isCut(tester, 'late, travel'), isFalse);
  });

  testWidgets('the clock grows no further than its numbers fit', (
    tester,
  ) async {
    late BuildContext dialog;
    for (final (width, scale) in [(390.0, 13), (320.0, 10)]) {
      await start(tester, size: Size(width, 1600), text: 2);
      await tap(tester, find.text('Coffee'));
      await tap(tester, find.byTooltip('Change the time'));
      dialog = tester.element(find.byType(TimePickerDialog));
      expect(MediaQuery.textScalerOf(dialog).scale(10), scale);
      if (width == 390) await tester.pumpWidget(const SizedBox());
    }
    final colours = Theme.of(dialog).timePickerTheme;
    for (final (back, on) in [
      (colours.hourMinuteColor, colours.hourMinuteTextColor),
      (colours.dayPeriodColor, colours.dayPeriodTextColor),
      (colours.dialBackgroundColor, colours.dialTextColor),
    ]) {
      expect(back, isNotNull);
      expect(on, isNotNull);
    }
  });

  testWidgets('a long name is whole at the top', (tester) async {
    for (final (size, text) in [
      (const Size(360, 2000), 1.0),
      (const Size(360, 2000), 1.3),
      (const Size(320, 3000), 2.0),
    ]) {
      await start(tester, size: size, text: text);
      const name = 'Blood pressure, the lower number at night';
      final t = await repo.createTracker(
        TrackerDraft(name: name.substring(0, 40), type: TrackerType.amount),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text(t.name, skipOffstage: false));
      final title = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.byType(AppBar), matching: find.text(t.name)),
      );
      expect(title.didExceedMaxLines, isFalse, reason: '$size $text');
      expect(
        title.size.width,
        greaterThanOrEqualTo(title.getMinIntrinsicWidth(1e9)),
        reason: '$size $text',
      );
      expect(
        title.size.height,
        lessThanOrEqualTo(tester.getSize(find.byType(AppBar)).height),
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no word on Add is broken in two', (tester) async {
    await start(tester, size: const Size(390, 780), text: 1.3);
    await repo.createTracker(
      const TrackerDraft(name: 'Headache', type: TrackerType.rating),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(AddButton, 'Add'));
    final words = tester.renderObject<RenderParagraph>(find.text('Headache'));
    expect(
      words.size.width,
      greaterThanOrEqualTo(words.getMinIntrinsicWidth(1e9)),
    );
  });
}
