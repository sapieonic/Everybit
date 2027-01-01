import 'package:everybit/platform/phone_ai.dart';
import 'package:flutter_test/flutter_test.dart';

import 'explain_screen_test.dart' show FakeAi, unclear;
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

  group('what Explain says to a question', () {
    Place asked(String question, String says) => (
      'the answer to “$question”',
      (w) async {
        await w.go('/explain');
        await w.tester.enterText(field('Question'), question);
        await w.tap(find.byTooltip('Ask'));
        // Or another answer would be looked at.
        expect(find.textContaining(says), findsWidgets);
      },
    );
    sweep([
      asked('I have chest pain', 'emergency'),
      asked('Should I take more iron?', 'doctor'),
      asked('Am I sleeping enough?', 'Everybit can’t judge that'),
      asked('Did I take my iron yesterday?', 'taken'),
      asked('How do I back up?', 'Open Data'),
      asked('What is REM sleep?', 'REM'),
      asked('How did I sleep this year?', 'nothing about that time'),
      asked('Who won the match?', 'Explain'),
    ]);
  });

  group('the AI of the phone', () {
    late FakeAi ai;
    Future<void> ask(World w) async {
      await w.go('/explain');
      await w.tester.enterText(field('Question'), unclear);
      await w.tap(find.byTooltip('Ask'));
    }

    sweep([
      (
        'its download is offered',
        (w) async {
          ai.state = PhoneAiStatus.downloadable;
          await ask(w);
          expect(find.text('Download'), findsOneWidget);
        },
      ),
      (
        'it is half here',
        (w) async {
          await ask(w);
          await w.reach(find.text('Download'));
          await w.tester.tap(find.text('Download'));
          await w.tester.pump();
          ai.downloading.add((done: 1500000000, total: 3000000000));
          await w.tester.pumpAndSettle();
          expect(find.text('1.5 GB of 3.0 GB'), findsOneWidget);
        },
      ),
      (
        'it chose a topic',
        (w) async {
          ai
            ..state = PhoneAiStatus.available
            ..answers.add('2');
          await ask(w);
          expect(find.textContaining('AI on this phone chose'), findsOneWidget);
        },
      ),
      for (final p in PhoneAiProblem.values)
        (
          'it can’t: ${p.name}',
          (w) async {
            ai
              ..state = PhoneAiStatus.available
              ..answers.add(p);
            await ask(w);
            expect(find.textContaining('Choose one below'), findsOneWidget);
          },
        ),
    ], before: (w) async => w.ai = ai = FakeAi());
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
