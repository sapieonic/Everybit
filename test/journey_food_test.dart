import 'dart:async';

import 'package:everybit/data/energy_store.dart';
import 'package:everybit/platform/food_photo.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_food.dart';
import 'journey.dart';
import 'widget_helpers.dart';

/// Food over the days, with a phone that closes apps behind your back.
void main() {
  setUpAll(loadFont);

  Future<Journey> begin(WidgetTester tester) async {
    final j = Journey(tester);
    await EnergyStore(j.repo).setAgreedHost('food.example.com');
    await j.open();
    return j;
  }

  Future<void> toForm(Journey j) async {
    await j.openAdd();
    await j.tapText('Food and calories');
  }

  testWidgets('a form that Android closed comes back as it was', (
    tester,
  ) async {
    final j = await begin(tester);
    await toForm(j);
    await j.type('Or describe it', 'Dal and roti');
    await j.tapText('Estimate calories');
    await j.type('Portion 1', '3 pieces');
    await j.type('Food 2', 'Sambar');
    await j.closedByAndroid();
    await j.wait(const Duration(hours: 2));
    await j.open();
    await j.tapText('Unfinished: Food');
    expect(find.textContaining('It is as you left it'), findsOneWidget);
    await j.reach(find.text('Sambar'));
    // The portion still takes its calories along.
    await j.type('Portion 1', '1 piece');
    await j.tap(button('Save 300 kcal'));
    final [e] = await j.repo.entriesOn(j.today);
    expect(e.note, 'Roti (1 piece) 120, Sambar (1 bowl) 180');
    // When you were eating, not when you came back.
    expect(e.at.toLocal().hour, 15);
    await j.back();
    expect(find.text('Unfinished: Food'), findsNothing);
  });

  testWidgets(
    'a photo is there when Android closed the app behind the camera',
    (tester) async {
      final j = await begin(tester);
      await toForm(j);
      j.camera.open = Completer<FoodPhoto?>();
      await j.tapText('Take a photo');
      await j.closedByAndroid();
      j.camera
        ..open = null
        ..left = dot;
      await j.open();
      await j.tapText('Unfinished: Food');
      expect(find.byTooltip('Remove the photo'), findsOneWidget);
      await j.tapText('Estimate calories');
      expect(j.foodAi.sent.single.photo, dot);
      await j.tapText('Start over');
      expect(find.byTooltip('Remove the photo'), findsNothing);
      await j.back();
    },
  );

  testWidgets('Calories goes on to the new day by itself', (tester) async {
    final j = await begin(tester);
    await j.tapText('Calories');
    await j.tap(find.byTooltip('Previous day'));
    await j.tap(find.byTooltip('Next day'));
    await j.leave();
    await j.waitUntil(DateTime(2026, 12, 27, 8, 40));
    await j.comeBack();
    await j.tap(button('Log food'));
    await j.tapText('Enter it yourself');
    await j.type('Calories', '300');
    await j.tap(button('Save 300 kcal'));
    expect(await j.repo.entriesOn(j.today), hasLength(1));
  });
}
