import 'package:everybit/data/energy_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/energy.dart';
import 'package:everybit/domain/food_estimate.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/platform/food_ai.dart';
import 'package:everybit/platform/food_photo.dart';
import 'package:everybit/ui/calories_screen.dart';
import 'package:everybit/ui/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_food.dart';
import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Calories, logging food and the facts about your body, as you use them.
void main() {
  setUpAll(loadFont);

  Future<void> eat(
    World w,
    double kcal, {
    int daysAgo = 0,
    String name = 'Dal',
  }) => EnergyStore(w.repo).addFood(
    at: Moment.fromPhoneWall(World.today.addDays(-daysAgo).wallAt(13, 0)),
    items: [FoodItem(name: name, portion: '1 bowl', kcal: kcal)],
  );

  Future<void> burn(World w, double kcal, {int daysAgo = 0}) => saveNumbers(
    w.repo,
    World.today.addDays(-daysAgo),
    {DayMetric.calories: kcal},
  );

  Future<void> tell(World w) => InsightsStore(w.repo.db).setPreference(
    BodyFacts.key,
    const BodyFacts(
      heightCm: 170,
      birthYear: 1986,
      weightKg: 70,
      sex: Sex.male,
    ).encode(),
  );

  Future<World> open(
    WidgetTester tester, {
    Future<void> Function(World)? before,
  }) => World.open(tester, contents: Contents.empty, before: before);

  Future<void> type(World w, String label, String text) async {
    await w.reach(field(label));
    await w.tester.enterText(field(label), text);
    await w.tester.pumpAndSettle();
  }

  group('Today', () {
    for (final (name, eaten, burned, says) in [
      ('nothing', null, null, 'What you eat, next to what you burn'),
      ('only food', 420.0, null, 'Eaten 420 kcal'),
      (
        'only what was burned',
        null,
        1200.0,
        'Burned 1,200 kcal so far. No food logged.',
      ),
      ('both', 420.0, 1200.0, 'Eaten 420 kcal, burned 1,200 kcal so far'),
    ]) {
      testWidgets('shows $name', (tester) async {
        final w = await open(
          tester,
          before: (w) async {
            if (eaten != null) await eat(w, eaten);
            if (burned != null) await burn(w, burned);
          },
        );
        await w.reach(find.text('Calories'));
        expect(find.text(says), findsOneWidget);
        await w.tapText('Calories');
        expect(find.byType(CaloriesScreen), findsOneWidget);
      });
    }
  });

  testWidgets('Calories stands below your trackers until you log food', (
    tester,
  ) async {
    final w = await open(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    await w.reach(find.text('Calories'));
    expect(top('Calories'), greaterThan(top('Mood')));
    await eat(w, 420);
    await tester.pumpAndSettle();
    await w.reach(find.text('Calories'));
    expect(top('Calories'), lessThan(top('Mood')));
  });

  group('Calories', () {
    testWidgets('compares a day that is over, and only that', (tester) async {
      final w = await open(
        tester,
        before: (w) async {
          await eat(w, 1900, daysAgo: 1);
          await burn(w, 2210, daysAgo: 1);
          await eat(w, 500);
          await burn(w, 1300);
        },
      );
      await w.go('/calories');
      expect(find.text('Burned so far'), findsOneWidget);
      expect(find.textContaining('Today isn’t over'), findsOneWidget);
      expect(find.textContaining('than you burned'), findsNothing);

      await w.tap(find.byTooltip('Previous day'));
      expect(
        find.text('You ate 310 kcal less than you burned.'),
        findsOneWidget,
      );
      expect(find.text('From your Fitbit, rest included'), findsOneWidget);
      expect(find.text('Dal (1 bowl)'), findsOneWidget);
      // A day of the list opens it.
      await w.tap(find.text('Fri 25 Dec').last);
      expect(
        find.text('You ate 310 kcal less than you burned.'),
        findsOneWidget,
      );
    });

    testWidgets('averages the days that have both numbers', (tester) async {
      final w = await open(
        tester,
        before: (w) async {
          for (final (ago, eaten, burned) in [
            (1, 2000.0, 2200.0),
            (2, 2400.0, 2200.0),
            (3, 2500.0, 2200.0),
          ]) {
            await eat(w, eaten, daysAgo: ago);
            await burn(w, burned, daysAgo: ago);
          }
          // Without food, so it doesn't count as a day of fasting.
          await burn(w, 9000, daysAgo: 4);
        },
      );
      await w.go('/calories');
      await w.reach(find.text('Last 7 days'));
      expect(
        find.text(
          'On 3 days with both numbers, you ate 2,300 kcal a day on average: '
          '100 kcal more than you burned.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('asks for your body when nothing was measured, and then '
        'estimates', (tester) async {
      final w = await open(
        tester,
        before: (w) async {
          await eat(w, 1900, daysAgo: 1);
          await saveNumbers(w.repo, World.today.addDays(-1), {
            DayMetric.steps: 10000,
          });
        },
      );
      await w.go('/calories');
      await w.tap(find.byTooltip('Previous day'));
      await w.tapText('Nothing burned to show');

      await type(w, 'Height', '17');
      await w.tap(button('Save'));
      expect(find.textContaining('in centimetres'), findsOneWidget);
      await type(w, 'Height', '170');
      await type(w, 'Weight', '70,5');
      await type(w, 'Year of birth', '86');
      await w.tap(button('Save'));
      expect(find.textContaining('four digits'), findsOneWidget);
      await type(w, 'Year of birth', '1986');
      await w.tapText('Male');
      await w.tap(button('Save'));

      expect(find.text('Nothing burned to show'), findsNothing);
      expect(find.textContaining('An estimate from your body'), findsOneWidget);
      await w.tapText('Your body');
      expect(find.text('70.5'), findsOneWidget);
      await type(w, 'Height', '180');
      await w.back();
      expect(find.text('Leave without saving?'), findsOneWidget);
      await w.tapText('Leave');
      expect(find.byType(CaloriesScreen), findsOneWidget);
    });

    testWidgets('logs food for the day it shows', (tester) async {
      final w = await open(tester);
      await w.go('/calories');
      await w.tap(find.byTooltip('Previous day'));
      await w.tap(button('Log food'));
      await w.tapText('Enter it yourself');
      await type(w, 'Calories', '300');
      await w.tap(button('Save 300 kcal'));
      expect(find.text('Food, 300 kcal added to yesterday'), findsOneWidget);
      final [e] = await w.repo.entriesOn(World.today.addDays(-1));
      expect(e.number, 300);
    });

    test('says how two numbers compare', () {
      expect(lessOrMore(-310), '310 kcal less than you burned');
      expect(lessOrMore(1310), '1,310 kcal more than you burned');
      expect(lessOrMore(-49), 'about as much as you burned');
    });
  });

  group('Logging food', () {
    FakeFoodAi aiOf(World w) => w.foodAi! as FakeFoodAi;
    FakeFoodCamera cameraOf(World w) => w.camera as FakeFoodCamera;
    Finder estimate() => find.text('Estimate calories');

    testWidgets('sends nothing before you agree, and asks once', (
      tester,
    ) async {
      final w = await open(tester);
      await w.go('/add');
      await w.tapText('Food and calories');
      await w.tap(estimate());
      expect(find.text('Add a photo or a few words first.'), findsOneWidget);

      await w.tapText('Take a photo');
      expect(find.byType(Image), findsOneWidget);
      await type(w, 'In words', ' In ghee ');
      await w.tap(estimate());
      expect(find.textContaining('food.example.com'), findsWidgets);
      await w.tapText('Cancel');
      expect(aiOf(w).sent, isEmpty);

      await w.tap(estimate());
      await w.tapText('Agree and send');
      expect(aiOf(w).sent, [(photo: dot, words: 'In ghee')]);
      await w.reach(field('Food 2'));
      expect(find.text('The ghee is a guess.'), findsOneWidget);

      // You had three, and no dal.
      await w.tap(find.byTooltip('Remove food 2'));
      await type(w, 'Portion', '3 pieces');
      await type(w, 'Calories', '360');
      await w.tap(button('Save 360 kcal'));
      final [e] = await w.repo.entriesOn(World.today);
      expect((e.number, e.note), (360, 'Roti (3 pieces)'));
      await w.tapText('Undo');
      expect(await w.repo.entriesOn(World.today), isEmpty);

      await w.go('/food');
      await type(w, 'Or describe it', 'Dal');
      await w.tap(estimate());
      expect(find.text('Agree and send'), findsNothing);
      expect(aiOf(w).sent.last, (photo: null, words: 'Dal'));
    });

    testWidgets('asks again when the service is another one', (tester) async {
      final w = await open(
        tester,
        before: (w) => EnergyStore(w.repo).setAgreedHost('old.example.com'),
      );
      await w.go('/food');
      await type(w, 'Or describe it', 'Dal');
      await w.tap(estimate());
      expect(find.text('Agree and send'), findsOneWidget);
      expect(aiOf(w).sent, isEmpty);
    });

    Future<World> agreed(
      WidgetTester tester, [
      void Function(World)? change,
    ]) async {
      final w = await open(
        tester,
        before: (w) async {
          await EnergyStore(w.repo).setAgreedHost('food.example.com');
          change?.call(w);
        },
      );
      await w.go('/food');
      return w;
    }

    testWidgets('a new estimate replaces the last one, and keeps what you '
        'added', (tester) async {
      final w = await agreed(tester);
      await type(w, 'Or describe it', 'Dal and roti');
      await w.tap(estimate());
      await w.tapText('Add another');
      await type(w, 'Food 3', 'Tea');
      await type(w, 'Calories 3', '40');
      aiOf(w).answer = const FoodEstimate([FoodItem(name: 'Dosa', kcal: 200)]);
      await w.tap(estimate());
      expect(find.text('Roti'), findsNothing);
      await w.tap(button('Save 240 kcal'));
      final [e] = await w.repo.entriesOn(World.today);
      expect(e.note, 'Dosa 200, Tea 40');
    });

    for (final (problem, says) in [
      (FoodAiProblem.offline, 'can’t be reached'),
      (FoodAiProblem.setup, 'refused the request'),
      (FoodAiProblem.busy, 'is busy'),
      (FoodAiProblem.unreadable, 'made no sense'),
      (FoodAiProblem.failed, 'didn’t work'),
    ]) {
      testWidgets('says what to do when it is ${problem.name}', (tester) async {
        final w = await agreed(tester, (w) => aiOf(w).problem = problem);
        await type(w, 'Or describe it', 'Dal');
        await w.tap(estimate());
        expect(find.textContaining(says), findsOneWidget);
        // And what you wrote is still there.
        expect(find.text('Dal'), findsOneWidget);
      });
    }

    testWidgets('says when there was no food', (tester) async {
      final w = await agreed(
        tester,
        (w) => aiOf(w).answer = const FoodEstimate([]),
      );
      await type(w, 'Or describe it', 'A chair');
      await w.tap(estimate());
      expect(find.textContaining('No food was found'), findsOneWidget);
    });

    testWidgets('can be stopped, and stops when you leave', (tester) async {
      final w = await agreed(tester, (w) => aiOf(w).answer = null);
      await type(w, 'Or describe it', 'Dal');
      Future<void> start() async {
        await w.reach(estimate());
        await tester.tap(estimate());
        // The ring never stands still.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Estimating…'), findsOneWidget);
      }

      await start();
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(find.text('Estimating…'), findsNothing);
      await start();
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(aiOf(w).cancelled, 2);
      expect(estimate(), findsNothing);
    });

    testWidgets('a photo can be chosen, removed, or be no picture', (
      tester,
    ) async {
      final w = await agreed(tester);
      await w.tapText('Choose a photo');
      await w.tap(find.byTooltip('Remove the photo'));
      cameraOf(w).problem = PhotoProblem.unreadable;
      await w.tapText('Choose a photo');
      expect(find.textContaining('can’t be read'), findsOneWidget);
      cameraOf(w).problem = PhotoProblem.noCamera;
      await w.tapText('Take a photo');
      expect(find.textContaining('camera can’t be opened'), findsOneWidget);
      cameraOf(w)
        ..problem = null
        ..photo = null;
      await w.tapText('Take a photo');
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('brings back a photo that Android closed the app on', (
      tester,
    ) async {
      await agreed(tester, (w) => cameraOf(w).left = dot);
      expect(find.byTooltip('Remove the photo'), findsOneWidget);
    });

    testWidgets('works without an AI, and shows nothing of it', (tester) async {
      final w = await agreed(tester, (w) => w.foodAi = null);
      expect(estimate(), findsNothing);
      expect(find.text('Take a photo'), findsNothing);
      await w.tap(button('Save'));
      expect(find.textContaining('Add what you ate'), findsOneWidget);
      await type(w, 'Food', 'Poha');
      await w.tap(button('Save'));
      expect(find.text('Enter its calories.'), findsOneWidget);
      await type(w, 'Calories', '25x');
      await w.tap(button('Save'));
      expect(find.textContaining('whole number'), findsOneWidget);
      await type(w, 'Calories', '250');
      await w.tapText('Keep as a usual');
      await w.tap(button('Save 250 kcal'));
      expect(find.text('Give the usual a name.'), findsOneWidget);
      await type(w, 'Name for the usual', 'Breakfast');
      await w.tap(button('Save 250 kcal'));
      await w.go('/add');
      // The food tracker itself opens the same form, so it isn't there twice.
      expect(find.text('Food'), findsNothing);
      await w.tapText('Breakfast');
      final all = await w.repo.entriesOn(World.today);
      expect([for (final e in all) e.number], [250, 250]);
    });

    testWidgets('not for a time to come', (tester) async {
      final w = await agreed(tester, (w) => w.foodAi = null);
      await w.home();
      await w.go(
        '/food',
        extra: Moment.fromPhoneWall(World.today.wallAt(22, 0)),
      );
      await type(w, 'Calories', '250');
      await w.tap(button('Save 250 kcal'));
      expect(find.text(WhenField.notYet), findsWidgets);
      expect(await w.repo.entriesOn(World.today), isEmpty);
    });
  });

  group('The screens', () {
    Future<void> estimated(World w) async {
      await w.go('/food');
      await w.tapText('Take a photo');
      await w.tap(find.text('Estimate calories'));
    }

    sweep(
      [
        page('/calories'),
        (
          'calories of yesterday',
          (w) async {
            await w.go('/calories');
            await w.tap(find.byTooltip('Previous day').last);
          },
        ),
        page('/body'),
        (
          'a body with something wrong',
          (w) async {
            await w.go('/body');
            await type(w, 'Height', '1');
            await w.tap(button('Save'));
          },
        ),
        page('/food'),
        ('an estimate', estimated),
        (
          'an estimate with something wrong',
          (w) async {
            await estimated(w);
            await type(w, 'Calories 2', '');
            await w.tapText('Keep as a usual');
            await w.tester.tap(find.byType(FilledButton).last);
            await w.tester.pumpAndSettle();
          },
        ),
      ],
      before: (w) async {
        await EnergyStore(w.repo).setAgreedHost('food.example.com');
        await tell(w);
        for (var ago = 0; ago < 6; ago++) {
          await eat(w, 1500.0 + 200 * ago, daysAgo: ago);
        }
      },
    );

    sweep(
      [
        page('/calories'),
        (
          'what you agree to',
          (w) async {
            await w.go('/food');
            await w.tapText('Take a photo');
            await w.tap(find.text('Estimate calories'));
          },
        ),
      ],
      on: tightSettings,
      contents: Contents.empty,
    );
  });
}
