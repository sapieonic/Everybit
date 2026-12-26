import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart'
    show DatabaseConnection, OrderingTerm, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/app.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/explain_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/platform/phone_ai.dart';
import 'package:everybit/ui/common.dart';
import 'package:everybit/ui/explain_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';

/// Answers with whatever the test puts in [answers]: words, or a problem.
class FakeAi implements PhoneAi {
  PhoneAiStatus state = .available;
  final answers = <Object>[];
  final prompts = <String>[];
  Completer<String>? waiting;
  StreamController<DownloadProgress> downloading = StreamController();
  int cancels = 0;

  @override
  Future<PhoneAiStatus> status() async => state;
  @override
  Stream<DownloadProgress> download() => downloading.stream;
  @override
  Future<String> generate(String prompt, {int attempt = 0}) async {
    prompts.add(prompt);
    if (waiting != null) return waiting!.future;
    final next = answers.removeAt(0);
    if (next is PhoneAiProblem) throw PhoneAiException(next);
    return next as String;
  }

  @override
  Future<void> cancel() async => cancels++;
}

/// As Trends writes it.
const topic = ExplainTopic(
  question: 'Is there a link between “Coffee after 15:00” and time asleep?',
  facts: [
    (label: 'Result', value: 'You slept 38 min less the night after'),
    (label: 'Difference after “Coffee after 15:00”', value: '38 min shorter'),
    (label: 'Days with “Coffee after 15:00”', value: '11'),
    (label: 'Time asleep after “Coffee after 15:00”', value: '6 h 42 min'),
    (label: 'Days with “No coffee after 15:00”', value: '17'),
    (label: 'Time asleep after “No coffee after 15:00”', value: '7 h 20 min'),
    (label: 'Period', value: '90 days (about 3 months)'),
    (
      label: 'How sure',
      value: 'The gap is bigger than your usual ups and downs.',
    ),
    (label: 'Keep in mind', value: 'A link, not proof'),
  ],
);
const goodAnswer =
    'After a coffee past 15:00 you slept 6 h 42 min, which is 38 min less. '
    'These may be linked, but this isn’t proof.';
const badAnswer = 'After a late coffee you slept 5 h 10 min.';
const noMatch =
    'The AI’s words didn’t match the numbers, so they aren’t shown. Here are '
    'the plain numbers.';

void main() {
  late FakeAi ai;
  late Repository repo;
  late ExplainStore store;
  final now = DateTime(2026, 12, 26, 15, 40);

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final font = FontLoader('Lexend')
      ..addFont(
        File('assets/fonts/Lexend.ttf')
            .readAsBytes()
            .then((b) => ByteData.sublistView(b)),
      );
    await font.load();
  });

  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(360, 1400),
    double scale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    ai = FakeAi();
    repo = Repository(
      EverybitDatabase(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      ),
      now: () => now,
    );
    store = ExplainStore(repo.db, now: () => now);
    await repo.addStarters();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWithValue(() => now),
          phoneAiProvider.overrideWithValue(ai),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Opens Explain as a tap on Explain in Trends will.
  Future<void> open(WidgetTester tester, [ExplainTopic? topic]) async {
    unawaited(
      GoRouter.of(tester.element(find.text('Today').first))
          .push('/explain', extra: topic),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> ask(WidgetTester tester, String question) async {
    await tester.enterText(find.byType(TextField), question);
    await tap(tester, find.byTooltip('Ask'));
  }

  void showsFacts() {
    for (final f in topic.facts) {
      expect(find.text(f.label), findsOneWidget);
      expect(find.text(f.value), findsOneWidget);
    }
  }

  Future<List<Explanation>> saved() => (repo.db.select(
    repo.db.explanations,
  )..orderBy([(x) => OrderingTerm(expression: x.question)])).get();

  testWidgets('answers a topic, shows its numbers, and keeps the answer', (
    tester,
  ) async {
    await start(tester);
    ai.answers.add(goodAnswer);
    await open(tester, topic);
    expect(find.text(topic.question), findsOneWidget);
    expect(find.text(goodAnswer), findsOneWidget);
    expect(find.text('Looked at daily numbers only'), findsOneWidget);
    expect(find.text('Answered on this phone'), findsOneWidget);
    expect(find.text('Ask something else'), findsOneWidget);
    showsFacts();
    final x = (await saved()).single;
    expect((x.question, x.answer), (topic.question, goodAnswer));
    expect(decodeFacts(x.facts), topic.facts);
  });

  testWidgets('the AI runs only when asked', (tester) async {
    await start(tester);
    await open(tester);
    expect(find.text('Ask something'), findsOneWidget);
    await ask(tester, '  ');
    expect(find.text('Write a question first.'), findsOneWidget);
    expect(ai.prompts, isEmpty);
  });

  testWidgets('a wrong number gets one more try, then the plain facts', (
    tester,
  ) async {
    await start(tester);
    ai.answers.addAll([badAnswer, goodAnswer]);
    await open(tester, topic);
    expect(find.text(goodAnswer), findsOneWidget);
    expect(ai.prompts, hasLength(2));
    expect(ai.prompts.last, contains('had a wrong number'));

    await tester.pageBack();
    await tester.pumpAndSettle();
    ai.answers.addAll([badAnswer, badAnswer]);
    await open(tester, topic);
    expect(find.text(noMatch), findsOneWidget);
    expect(find.text(badAnswer), findsNothing);
    showsFacts();
    expect(await saved(), hasLength(1)); // Only the good one.

    ai.answers.add(goodAnswer);
    await tap(tester, find.text('Try again'));
    expect(find.text(goodAnswer), findsOneWidget);
  });

  testWidgets('a phone without AI shows the facts and what to do', (
    tester,
  ) async {
    await start(tester);
    ai.state = .unsupported;
    await open(tester, topic);
    expect(
      find.text(
        'This phone has no AI that can put this into words. Here are the '
        'plain numbers.',
      ),
      findsOneWidget,
    );
    showsFacts();
    expect(find.text('Try again'), findsNothing);
    // What a word means was written by hand, so it works here too.
    await tap(tester, find.text('What does heart rate variability mean?'));
    expect(find.text('Heart rate variability'), findsOneWidget);
    expect(ai.prompts, isEmpty);
  });

  testWidgets('every problem has its own words and keeps the facts', (
    tester,
  ) async {
    await start(tester);
    final seen = <String>{};
    for (final p in PhoneAiProblem.values) {
      ai.answers
        ..clear()
        ..addAll([for (var i = 0; i < 9; i++) p]);
      await open(tester, topic);
      showsFacts();
      final words = tester
          .widgetList<Text>(find.textContaining('Here are the plain numbers.'))
          .single
          .data!;
      seen.add(words);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    // Only an answer that is cut off twice has words of its own as well.
    expect(seen, hasLength(PhoneAiProblem.values.length));
    expect(await saved(), isEmpty);
  });

  testWidgets('too much for the AI is cut down until it fits', (tester) async {
    await start(tester);
    ai.answers.addAll([PhoneAiProblem.tooLong, goodAnswer]);
    await open(
      tester,
      ExplainTopic(
        question: topic.question,
        facts: [
          ...topic.facts,
          for (var i = 1; i <= 100; i++) (label: 'Fact $i', value: '$i ' * 90),
        ],
      ),
    );
    expect(ai.prompts.last.length, lessThanOrEqualTo(promptBudget ~/ 2));
    expect(find.text('Fact 1'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('less important facts didn’t fit'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
  });

  testWidgets('stopping leaves the facts, and a late answer is ignored', (
    tester,
  ) async {
    await start(tester);
    ai.waiting = Completer();
    unawaited(
      GoRouter.of(tester.element(find.text('Today').first))
          .push('/explain', extra: topic),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Putting it into words…'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(ai.cancels, 1);
    ai.waiting!.complete(goodAnswer);
    await tester.pumpAndSettle();
    expect(find.textContaining('Stopped.'), findsOneWidget);
    expect(find.text(goodAnswer), findsNothing);
    expect(await saved(), isEmpty);
    showsFacts();
  });

  testWidgets('leaving the screen stops the AI', (tester) async {
    await start(tester);
    ai.waiting = Completer();
    unawaited(
      GoRouter.of(tester.element(find.text('Today').first))
          .push('/explain', extra: topic),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(ai.cancels, 1);
    ai.waiting!.complete(goodAnswer);
    await tester.pumpAndSettle();
    expect(await saved(), isEmpty);
  });

  testWidgets('offers the download, then waits for a tap', (tester) async {
    await start(tester);
    ai.state = .downloadable;
    await open(tester, topic);
    expect(find.textContaining('Android’s own AI service'), findsOneWidget);
    showsFacts();
    await tester.tap(find.text('Download'));
    await tester.pump();
    expect(find.text('Starting the download'), findsOneWidget);
    ai.downloading.add((done: 150000000, total: null));
    await tester.pump();
    await tester.pump();
    expect(find.text('150 MB downloaded'), findsOneWidget);
    ai.downloading.add((done: 1500000000, total: 3000000000));
    await tester.pump();
    await tester.pump();
    expect(find.text('1.5 GB of 3.0 GB'), findsOneWidget);
    await ai.downloading.close();
    await tester.pumpAndSettle();
    expect(find.text('The AI on this phone is ready.'), findsOneWidget);
    expect(ai.prompts, isEmpty);
    ai
      ..state = .available
      ..answers.add(goodAnswer);
    await tap(tester, find.text('Put it into words'));
    expect(find.text(goodAnswer), findsOneWidget);
  });

  testWidgets('a failed download says why and can be tried again', (
    tester,
  ) async {
    await start(tester);
    ai.state = .downloadable;
    await open(tester, topic);
    await tester.tap(find.text('Download'));
    await tester.pump();
    ai.downloading.addError(const PhoneAiException(.noSpace));
    await tester.pumpAndSettle();
    expect(find.textContaining('enough free space'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);

    ai.state = .downloading;
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open(tester, topic);
    expect(find.textContaining('already downloading'), findsOneWidget);
    ai
      ..state = .available
      ..answers.add(goodAnswer);
    await tap(tester, find.text('Check again'));
    expect(find.text(goodAnswer), findsOneWidget);
  });

  testWidgets('questions for a doctor or for help never reach the AI', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    await ask(tester, 'Should I change my medicine?');
    expect(find.text('This is a question for a doctor'), findsOneWidget);
    await ask(tester, 'I have chest pain');
    expect(find.text('Get help now'), findsOneWidget);
    expect(ai.prompts, isEmpty);
    expect(await saved(), isEmpty);
  });

  testWidgets('a typed question gets facts from the saved numbers', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    await tap(tester, find.widgetWithText(Tile, 'What changed this week?'));
    expect(find.textContaining('nothing recorded in the last'), findsOne);
    expect(ai.prompts, isEmpty);

    final today = LocalDay(2026, 12, 26);
    for (final (ago, steps) in [(1, 9000.0), (8, 8000.0)]) {
      await repo.db
          .into(repo.db.healthDays)
          .insert(
            HealthDay(
              day: today.addDays(-ago),
              metric: DayMetric.steps,
              value: steps,
            ),
          );
    }
    await repo.addEntry(
      (await repo.trackers()).firstWhere((t) => t.name == 'Meals'),
      at: Moment.fromPhoneWall(DateTime(2026, 12, 25, 20)),
      words: 'Dosa',
      note: 'travel day',
    );
    const answer = 'You walked 1,000 more steps a day this week.';
    ai.answers.add(answer);
    await tap(tester, find.widgetWithText(Tile, 'What changed this week?'));
    expect(find.text(answer), findsOneWidget);
    expect(
      find.text(
        '9,000 this week (1 day), 8,000 before (1 day), 1,000 more this week',
      ),
      findsOneWidget,
    );
    // Your own words are shown, but never handed to the AI.
    expect(find.text('Kept from the AI'), findsOneWidget);
    expect(find.textContaining('travel day'), findsOneWidget);
    expect(ai.prompts.single, isNot(contains('travel')));
    expect((await saved()).single.facts, isNot(contains('travel')));
  });

  testWidgets('what a word means comes from the app, not the AI', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    await ask(tester, 'What is REM sleep?');
    expect(find.text('REM sleep'), findsOneWidget);
    expect(find.textContaining('not about your numbers'), findsOneWidget);
    expect(find.text('The numbers'), findsNothing);
    expect(ai.prompts, isEmpty);
    expect(await saved(), isEmpty);
  });

  testWidgets('anything else is turned away with a hint', (tester) async {
    await start(tester);
    await open(tester);
    for (final q in ['Who won the cup?', 'Give me tips for better sleep']) {
      await ask(tester, q);
      expect(
        find.text('Explain can only talk about what you track'),
        findsOneWidget,
      );
      // The suggestions are right below.
      expect(find.widgetWithText(Tile, 'What changed this week?'), findsOne);
    }
    expect(ai.prompts, isEmpty);
  });

  /// Marks yes or no for eating out on [days] days before today, with a shorter
  /// sleep after a yes.
  Future<void> eatOut(int days, {bool Function(LocalDay day)? out}) async {
    final today = LocalDay(2026, 12, 26);
    final t = await repo.createTracker(
      const TrackerDraft(name: 'Ate out', type: .yesNo),
    );
    for (var i = 1; i <= days; i++) {
      final day = today.addDays(-i);
      final yes = out?.call(day) ?? const {2, 4, 6}.contains(i % 7);
      await repo.addEntry(
        t,
        at: Moment.fromPhoneWall(day.date.copyWith(hour: 20, isUtc: false)),
        number: yes ? 1 : 0,
      );
      await repo.db
          .into(repo.db.healthDays)
          .insert(
            HealthDay(
              day: day.addDays(1),
              metric: DayMetric.asleepMinutes,
              value: (yes ? 350 : 440) + i % 3,
            ),
          );
    }
  }

  testWidgets('a question about a habit compares it as Trends does', (
    tester,
  ) async {
    await start(tester);
    await eatOut(42);
    await open(tester);
    const answer =
        'After eating out you slept less than after other days. This isn’t '
        'proof.';
    ai.answers.addAll(['No, it makes no difference.', answer]);
    await ask(tester, 'Do I sleep worse after outside food?');
    expect(find.text(answer), findsOneWidget);
    expect(find.text('Days with “Ate out: yes”'), findsOneWidget);
    expect(find.text('You slept 1 h 30 min less the night after'), findsOne);
    expect(ai.prompts, hasLength(2));
  });

  testWidgets('too few days says how many are missing, without the AI', (
    tester,
  ) async {
    await start(tester);
    await eatOut(14);
    await open(tester);
    await ask(tester, 'Do I sleep worse after outside food?');
    expect(find.text('Too early to say'), findsOneWidget);
    expect(
      find.textContaining('Still needed: 4 more for “Ate out: yes”'),
      findsOneWidget,
    );
    expect(find.text('Days with “Ate out: yes”'), findsOneWidget);
    expect(ai.prompts, isEmpty);
    expect(await saved(), isEmpty);
  });

  testWidgets('days that can’t be compared say why, without the AI', (
    tester,
  ) async {
    await start(tester);
    await eatOut(
      80,
      out: (d) => const {5, 6}.contains(d.date.weekday), // Friday, Saturday.
    );
    await open(tester);
    await ask(tester, 'Do I sleep worse after outside food?');
    expect(find.text('Can’t be compared fairly'), findsOneWidget);
    expect(find.textContaining('mostly at weekends'), findsOneWidget);
    expect(ai.prompts, isEmpty);
  });

  testWidgets('a tracker’s name never sends its numbers to a doctor', (
    tester,
  ) async {
    await start(tester);
    ExplainTopic about(String name) => ExplainTopic(
      question: topic.question.replaceAll('Coffee after 15:00', name),
      facts: [
        for (final f in topic.facts)
          (
            label: f.label
                .replaceAll('No coffee after 15:00', '$name: no')
                .replaceAll('Coffee after 15:00', '$name: yes'),
            value: f.value,
          ),
      ],
    );
    for (final name in ['Chest pain', 'Paracetamol']) {
      await open(tester, about(name));
      expect(find.textContaining('isn’t asked about symptoms'), findsOneWidget);
      expect(find.text('Days with “$name: yes”'), findsOneWidget);
      expect(find.text('6 h 42 min'), findsOneWidget);
      expect(find.text('Get help now'), findsNothing);
      expect(ai.prompts, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    const answer = 'You slept 6 h 42 min after a healthy lunch.';
    ai.answers.add(answer);
    await open(tester, about('Healthy lunch'));
    expect(find.text(answer), findsOneWidget);
  });

  testWidgets('doses are counted without the AI', (tester) async {
    await start(tester);
    await open(tester);
    await ask(tester, 'Did I miss any doses this week?');
    expect(find.textContaining('no medicines in Everybit yet'), findsOne);
    expect(find.text('Open Medicines'), findsOneWidget);

    final medicines = MedicineStore(repo.db, now: () => now);
    await medicines.create(
      MedicineDraft(name: 'Iron', dose: '1 tablet', times: [ClockTime(9, 0)]),
    );
    final iron = (await medicines.medicines()).single;
    await medicines.answer(
      iron.id,
      LocalDay(2026, 12, 26),
      ClockTime(9, 0),
      .taken,
    );
    await ask(tester, 'Did I miss any doses this week?');
    expect(find.text('Last 7 days, up to now'), findsOneWidget);
    expect(find.text('1 taken, 0 skipped, 0 not marked'), findsOneWidget);
    expect(find.textContaining('may still have been taken'), findsOneWidget);
    await tap(tester, find.text('Open Medicines'));
    expect(find.widgetWithText(AppBar, 'Medicines'), findsOneWidget);
    expect(ai.prompts, isEmpty);
    expect(await saved(), isEmpty);
  });

  testWidgets('earlier answers can be read, deleted and put back', (
    tester,
  ) async {
    await start(tester, size: const Size(360, 2000));
    for (var i = 1; i <= 7; i++) {
      await store.add(question: 'Q$i?', answer: 'A$i.', facts: topic.facts);
    }
    await open(tester);
    expect(find.byTooltip('Delete this answer'), findsNWidgets(5));
    await tap(tester, find.text('Show all 7'));
    expect(find.byTooltip('Delete this answer'), findsNWidgets(7));
    await tap(tester, find.text('Q3?'));
    expect(find.text('A3.'), findsOneWidget);
    showsFacts();
    expect(ai.prompts, isEmpty);
    // The open one is not in the list as well.
    expect(find.byTooltip('Delete this answer'), findsNWidgets(6));

    final before = fields(await saved());
    await tap(
      tester,
      find.descendant(
        of: find.widgetWithText(ListTile, 'Q5?'),
        matching: find.byTooltip('Delete this answer'),
      ),
    );
    expect(find.text('Q5?'), findsNothing);
    expect(await saved(), hasLength(6));
    await tap(tester, find.text('Undo'));
    expect(find.text('Q5?'), findsOneWidget);
    expect(fields(await saved()), before);
  });

  for (final brightness in Brightness.values) {
    testWidgets('fits a narrow screen with large text, ${brightness.name}', (
      tester,
    ) async {
      await start(
        tester,
        size: const Size(320, 640),
        scale: 2,
        brightness: brightness,
      );
      Future<void> scrollThrough() async {
        for (var i = 0; i < 12; i++) {
          await tester.drag(find.byType(ListView).last, const Offset(0, -500));
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await store.add(
        question: 'A rather long question about sleep and coffee?',
        answer: 'Yes.',
        facts: const [],
      );
      ai.answers.addAll([
        goodAnswer,
        PhoneAiProblem.busy,
        badAnswer,
        badAnswer,
      ]);
      for (var i = 0; i < 3; i++) {
        await open(tester, topic);
        await scrollThrough();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await open(
        tester,
        ExplainTopic(question: 'Chest pain?', facts: topic.facts),
      );
      await scrollThrough();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await eatOut(14);
      for (final (q, shows) in [
        ('Am I ill?', 'This is a question for a doctor'),
        ('I want to die', 'Get help now'),
        ('Tell me a joke', 'Explain can only talk about what you track'),
        ('What is heart rate variability?', 'Heart rate variability'),
        ('Do I sleep worse after outside food?', 'Too early to say'),
        ('Did I miss any doses?', 'Open Medicines'),
        ('How much water did I drink?', 'You asked'),
      ]) {
        await open(tester);
        await ask(tester, q);
        expect(find.text(shows), findsOneWidget, reason: q);
        await scrollThrough();
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      ai.state = .downloadable;
      await open(tester, topic);
      await tester.ensureVisible(find.text('Download'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Download'));
      await tester.pump();
      ai.downloading.add((done: 1500000000, total: 3000000000));
      await tester.pump();
      await tester.pump();
      expect(find.text('1.5 GB of 3.0 GB'), findsOneWidget);
    });
  }

  test('the channel turns replies and errors into plain results', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = binding.defaultBinaryMessenger;
    const channel = MethodChannel('everybit/phone_ai');
    Object? reply;
    MethodCall? call;
    messenger.setMockMethodCallHandler(channel, (c) async {
      call = c;
      return reply is PlatformException ? throw reply : reply;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Matcher fails(PhoneAiProblem p) =>
        throwsA(isA<PhoneAiException>().having((e) => e.problem, 'problem', p));
    final nano = GeminiNano();
    for (final s in PhoneAiStatus.values) {
      reply = s.name;
      expect(await nano.status(), s);
    }
    reply = 'Hello.';
    expect(await nano.generate('Say hello', attempt: 1), 'Hello.');
    expect(call!.arguments, {
      'prompt': 'Say hello',
      'maxOutputTokens': 256,
      'seed': 2,
    });
    for (final p in PhoneAiProblem.values) {
      reply = PlatformException(code: p.name);
      await expectLater(nano.generate('x'), fails(p));
    }
    reply = PlatformException(code: 'new in a later version');
    await expectLater(nano.status(), fails(.failed));
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(nano.status(), fails(.unsupported));
    await nano.cancel();
  });

  test('the download channel reports bytes, and the size once known', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    const channel = EventChannel('everybit/phone_ai/download');
    void send(void Function(MockStreamHandlerEventSink) events) =>
        binding.defaultBinaryMessenger.setMockStreamHandler(
          channel,
          MockStreamHandler.inline(onListen: (_, sink) => events(sink)),
        );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockStreamHandler(channel, null),
    );
    send(
      (e) => e
        ..success({'total': 0})
        ..success({'done': 5})
        ..success({'total': 10})
        ..success({'done': 10})
        ..endOfStream(),
    );
    expect(await GeminiNano().download().toList(), [
      (done: 0, total: null),
      (done: 5, total: null),
      (done: 5, total: 10),
      (done: 10, total: 10),
    ]);
    send((e) => e.error(code: 'noSpace'));
    await expectLater(
      GeminiNano().download(),
      emitsError(
        isA<PhoneAiException>().having(
          (e) => e.problem,
          'problem',
          PhoneAiProblem.noSpace,
        ),
      ),
    );
  });

  test('the period is the same for saved numbers and entries', () async {
    final repo = memoryRepo(now: ticking());
    final store = ExplainStore(repo.db);
    final water = await repo.createTracker(waterDraft);
    for (final day in [26, 25]) {
      await repo.addEntry(water, at: at(2026, 12, day, 9), number: 250);
    }
    // 00:30 on the 26th still counts towards the 25th.
    await repo.addEntry(water, at: at(2026, 12, 26, 0, 30), number: 250);
    final found = await store.factsFor('Water?', LocalDay(2026, 12, 26));
    expect(
      found.facts.map((f) => f.value),
      contains(startsWith('500 ml this week')),
    );
    await repo.db.close();
  });
}

const waterDraft = water;
