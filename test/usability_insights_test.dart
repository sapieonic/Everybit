import 'package:flutter_test/flutter_test.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Trends, nights and answers, looked at on every kind of phone.
// What is looked for is in `Inspector`.
void main() {
  setUpAll(loadFont);

  group('Trends, Explain and nights', () {
    sweep([
      page('/trends'),
      page('/score'),
      page('/sleep/2026-12-26'),
      page('/sleep/2026-12-20'),
      page('/explain'),
      (
        'an answer',
        (w) async {
          await w.go('/explain');
          await w.tapText('How many steps today?');
        },
      ),
    ]);
  });

  group('choices on Trends', () {
    sweep([
      (
        'every day in words',
        (w) async {
          await w.go('/trends');
          await w.tapText('See every day');
        },
      ),
      (
        'what to show',
        (w) async {
          await w.go('/trends');
          await w.tap(find.text('What to show'));
        },
      ),
      (
        'a habit with an amount',
        (w) async {
          await w.go('/trends');
          await w.tap(find.text('Habit'));
          await w.tester.tap(find.text('Coffee').hitTestable().last);
          await w.tester.pumpAndSettle();
        },
      ),
    ], on: tightSettings);
  });
}
