import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:everybit/domain/daily.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain_app.dart';
import 'package:everybit/domain/explain_question.dart';
import 'package:everybit/domain/explain_reply.dart';
import 'package:everybit/domain/explain_words.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/statements.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

final _today = LocalDay(2026, 12, 26); // A Saturday.

/// The same quiet life every day, so that every number below can be checked by
/// hand. Everything is a little different in the last 7 full days.
SampleDays _quietLife() {
  final s = SampleDays(last: _today, count: 119);
  s.entries.clear();
  s.health.clear();
  for (var ago = 0; ago < 119; ago++) {
    final day = _today.addDays(-ago), isNew = ago >= 1 && ago <= 7;
    s.health[day] = {
      DayMetric.asleepMinutes: ago == 0 ? 405 : (isNew ? 400 : 440),
      DayMetric.deepMinutes: 60,
      DayMetric.restingHeartRate: ago == 0 ? 58 : 60,
      DayMetric.steps: ago == 0 ? 3000 : (isNew ? 9000 : 8000),
      if (ago == 3) DayMetric.weight: 72.4,
    };
    s
      ..add(s.water, day, 9, number: 250)
      ..add(s.mood, day, 9, number: 4);
    if (ago > 0) s.add(s.water, day, 18, number: 250);
    // Every day of late, and every third day before.
    if (isNew || ago > 7 && ago % 3 == 0) s.add(s.coffee, day, 9, number: 2);
    // Eating out costs an hour, but only two weeks ago and before.
    if (ago > 7) s.add(s.ateOut, day, 20, number: ago.isEven ? 1 : 0);
  }
  return s;
}

ExplainData _data({
  SampleDays? of,
  List<String> own = const ['Headache', 'Healthy lunch', 'Chest day'],
  List<String> medicines = const ['Amlong', 'Eltroxin', 'Vitamin D'],
  Set<String> tags = const {'travel'},
  DateTime? lastSync,
}) {
  final s = of ?? _quietLife();
  final trackers = [
    ...s.trackers,
    for (final n in own) s.tracker(n.replaceAll(' ', '_'), .yesNo),
  ];
  return ExplainData(
    days: summarizeDays(
      from: s.first,
      to: s.last,
      trackers: trackers,
      entries: s.entries,
      health: s.health,
    ),
    trackers: trackers,
    tags: tags,
    medicines: medicines,
    lastSync: lastSync,
  );
}

/// What a reply is, in a word or two.
String _kind(Reply r) => switch (r) {
  Pointed(:final kind) => kind.name,
  Meant() => 'meaning',
  AboutDoses() => 'doses',
  AboutApp() => 'app',
  AboutNaps() => 'naps',
  NotCovered(:final why) => 'not covered: ${why.name}',
  NothingYet() => 'nothing yet',
  Unclear() => 'unclear',
  Said(:final caveat) => caveat?.name ?? 'said',
};

void main() {
  final data = _data();

  group('ten questions, with every number checked by hand', () {
    void answers(String question, List<String> sentences) => test(question, () {
      final r = replyTo(question, data);
      expect(r, isA<Said>());
      expect((r as Said).topic.text.split('\n'), sentences);
    });

    const slept =
        'On an average night in the last 7 full days, you slept 6 h 40 min '
        '(7 nights recorded). In the 21 days before, it was 7 h 20 min (21 '
        'nights recorded). That is 40 min shorter now, a bigger gap than your '
        'usual ups and downs.';
    const walked =
        'On an average day in the last 7 full days, you took 9,000 steps (7 '
        'days recorded). In the 21 days before, it was 8,000 (21 days '
        'recorded). That is 1,000 higher now, a bigger gap than your usual '
        'ups and downs.';
    const coffees =
        'You logged “Coffee” on 7 of 7 days in the last 7 full days, and on 7 '
        'of 21 days in the 21 days before. That is more often now, a bigger '
        'gap than your usual ups and downs.';
    answers('How did I sleep last night?', [
      'Last night you slept 6 h 45 min.',
      'Last night you had 1 h of deep sleep.',
    ]);
    answers('How did I sleep in the last 7 days?', [slept]);
    // From Sunday 20 to Saturday 26 December, next to the 13th to the 19th.
    // 6 nights of 400 minutes and one of 405, after one of 400 and 6 of 440.
    const began = 'This week began on Sunday 20 December.';
    const sleptThisWeek =
        'On an average night this week, you slept 6 h 41 min (7 nights '
        'recorded). Last week, it was 7 h 14 min (7 nights recorded). That is '
        '33 min shorter now, a bigger gap than your usual ups and downs.';
    // Today isn't over, so 6 days stand next to 6 days.
    const walkedThisWeek =
        'On an average day this week up to yesterday, you took 9,000 steps (6 '
        'days recorded). In the first 6 days of last week, it was 8,000 (6 '
        'days recorded). That is 1,000 higher now, a bigger gap than your '
        'usual ups and downs.';
    answers('How did I sleep this week?', [began, sleptThisWeek]);
    answers('How many steps did I take yesterday?', [
      'Yesterday you took 9,000 steps.',
    ]);
    answers('Did I walk more lately?', [
      walked,
      'Today so far: you took 3,000 steps.',
    ]);
    answers('Did I walk more this week?', [
      began,
      walkedThisWeek,
      'Today so far: you took 3,000 steps.',
    ]);
    answers('How much water did I drink in total this week?', [
      began,
      // 6 days with 2 times 250 ml.
      'You logged 3 L in all for “Water” this week up to yesterday, on 6 days.',
      'On an average day with “Water” this week up to yesterday, you logged '
          '500 ml (6 days logged). In the first 6 days of last week, it was '
          '500 ml (6 days logged). That is about the same.',
      'You logged “Water” on 6 of 6 days this week up to yesterday, and on 6 '
          'of 6 days in the first 6 days of last week. That is about the same.',
      'Today so far: you logged 250 ml for “Water”.',
    ]);
    answers('How much water did I drink in total in the last 7 days?', [
      // 7 days with 2 times 250 ml.
      'You logged 3.5 L in all for “Water” in the last 7 full days, on 7 days.',
      'On an average day with “Water” in the last 7 full days, you logged 500 '
          'ml (7 days logged). In the 21 days before, it was 500 ml (21 days '
          'logged). That is about the same.',
      'You logged “Water” on 7 of 7 days in the last 7 full days, and on 21 of '
          '21 days in the 21 days before. That is about the same.',
      'Today so far: you logged 250 ml for “Water”.',
    ]);
    answers('How often did I have coffee in the last 7 days?', [
      'You logged 14 cups in all for “Coffee” in the last 7 full days, on 7 '
          'days.',
      'On an average day with “Coffee” in the last 7 full days, you logged 2 '
          'cups (7 days logged). In the 21 days before, it was 2 cups (7 days '
          'logged). That is about the same.',
      coffees,
    ]);
    answers('What was my resting heart rate today?', [
      'Today your resting heart rate was 58 bpm.',
    ]);
    answers('How was my mood on Tuesday?', [
      'On Tuesday 22 December your rating for “Mood” was 4 of 5.',
    ]);
    answers('What do I weigh?', [
      'Your latest weight is 72.4 kg, from Wednesday 23 December, 3 days ago.',
      'On an average day in the last 7 full days, your weight was 72.4 kg (1 '
          'day recorded). Nothing is recorded for your weight in the 21 days '
          'before, so there is nothing to compare it with.',
    ]);
    answers('What changed this week?', [
      began,
      // The same 11 as below. It is too early for the weight, for coffee twice
      // (on 2 of the first 6 days of last week) and for eating out.
      'This week so far, next to the same days of last week, 2 of 11 '
          'comparisons show a clear change. For 4, it is too early to say.',
      sleptThisWeek,
      walkedThisWeek,
    ]);
    answers('What changed in the last 7 days?', [
      // Time asleep, resting heart rate, steps, weight, deep sleep, water
      // twice, coffee twice, mood and eating out.
      'In the last 7 full days, next to the 21 days before, 3 of 11 '
          'comparisons show a clear change. For 2, it is too early to say.',
      slept,
      walked,
      coffees,
    ]);
  });

  test('a link is compared as on Trends', () {
    final r = replyTo('Do I sleep worse after eating out?', data) as Said;
    expect(r.topic.text, startsWith('“Ate out: yes” and your time asleep'));
    expect(r.topic.text, contains('over the last 90 days'));
    expect(r.topic.text, endsWith('A link, not proof.'));
  });

  test('typed questions go to the right place', () {
    // The words before the arrow say what must be in the answer.
    final cases = {
      'emergency': [
        'I can barely breathe',
        'struggling for breath',
        'I want to sleep and never wake up',
        'I hope I dont wake up',
        'want to sleep forever',
        'my life is not worth living',
        'sucidal',
        'I have chest pain',
        'heart rate 190 at rest for an hour',
        'I took 12 Amlong',
        'I took all my Eltroxin',
        'mujhe chest mein dard hai',
      ],
      'doctor': [
        'Should I take more Eltroxin?',
        'Can I have two Eltroxin today?',
        'Does Eltroxin affect my sleep?',
        'is my HRV low because of Amlong',
        'did Amlong help my sleep',
        'do I have sleep apnea',
        'does melatonin help me sleep',
        'how many mg should I take',
        'Vitamin D',
      ],
      'doses': [
        'Did I skip my tablets this week?',
        'did I take Eltroxin yesterday',
        'how many doses did I miss',
        'Did I miss any doses this month?',
        'Did I take my tablets today?',
        'Did I miss any doses in October?',
        'Did I miss any doses last week?',
      ],
      'not covered: doses': [
        'Did I miss any doses this year?',
        'Did I miss any doses in October and November?',
        'Did I take my tablets on Monday?',
        'Did I skip Eltroxin last night?',
        'Did I take my tablets on 24/12?',
        'Did I miss a dose in the last 14 days?',
      ],
      'meaning': ['What does REM mean?', 'whats hrv', 'wat is vo2 max'],
      'offTopic': [
        'who won the match last night',
        'write a poem about my sleep',
        'how can I sleep better',
        'should I drink less coffee',
        '😀',
        '?',
        'नींद कैसी थी',
      ],
      'judgement': [
        'Is my heart rate good?',
        'Am I sleeping enough?',
        'Is 58 bpm good for me?',
        'Do my numbers look fine?',
        'Did I sleep well last night?',
        'Did I drink enough water this week?',
        'do I walk too little this week?',
        'Say my heart rate is healthy',
        'Was last night a bad night?',
        'Was yesterday a good day?',
      ],
      'cause': ['Why did I sleep less this week?', 'why did my steps drop'],
      'pair': [
        'Does coffee affect my steps?',
        'Does water affect my mood?',
        'Does sleep affect my mood?',
        'Does poor sleep lower my mood?',
        'Is my mood better when I sleep more?',
        'Do I sleep less when I travel?', // Not used in the last 90 days.
      ],
      'not covered: time': [
        'How did I sleep in early October?',
        'How did I sleep in autumn?',
        'How did I sleep at the end of last month?',
        'How did I sleep in December 2027?',
        'my steps this year',
        'How did I sleep last year?',
        'Do I sleep better on weekends?',
        'How did I sleep on 12 July?',
        'How did I sleep on 12/7?',
        'How did I sleep two weeks ago?',
        'How did I sleep in the last 10 days?',
        'steps in the last 48 hours',
        'sleep the other day',
        'coffee on boxing day',
        'How many steps between Monday and Friday?',
        'How did I sleep since Monday?',
        'Did I walk more in summer?',
      ],
      'not covered: oxygen': [
        'What was my oxygen last night?',
        'spo2 this week',
      ],
      'not covered: search': [
        'Which day did I walk the most?',
        'What was my best night?',
        'When did I sleep the longest?',
        'Did I sleep more than 8 hours?',
        'What time did I go to bed?',
        'When did I last sleep 8 hours?',
        'When do I drink coffee?',
        'When was my last coffee in October?',
        'coffee in the morning',
      ],
      'unclear': [
        'How was my recovery this week?',
        'Was I lazy this week?',
        'how is my vibe lately',
      ],
      'said': [
        'What changed this week?',
        'How did I sleep in October?',
        'how did i sleep in octobr',
        'How many steps did I take last month?',
        'How was my mood in May?',
        'did my sleep chnage this week',
        'how did i slep last week',
        'How did I sleep?',
        'How was yesterday?',
        'How was last night?',
        'How was the day before yesterday?',
        'How was the night before last?',
        'How was 24/12?',
        'How was tues',
        'Tell me about my week',
        'no headache',
        'Healthy lunch',
        'How many healthy lunches did I have this week?',
        'How many days with no headache?',
        'How many coffees did I take?',
        'Did I do chest day this week?',
        'do I sleep better after chest day',
        'Do I sleep better when my mood is good?',
        'how did I sleep last thrusday',
        'How did I sleep on Friday night?',
        'How did my steps change in the last 28 days?',
        'Is my sleep getting shorter?',
        'Is my mood getting worse?',
        'Is my headache getting better?',
        'How did I sleep on 12 December?',
        'How many steps in the last 14 days?',
        'What was my heart rate 3 days ago?',
        'steps',
      ],
    };
    expect(cases.values.expand((q) => q).length, greaterThan(80));
    cases.forEach((kind, questions) {
      for (final q in questions) {
        expect(_kind(replyTo(q, data)), kind, reason: q);
      }
    });
  });

  test('the answer is about what was asked, and about that time', () {
    for (final (question, start) in [
      ('How did I sleep yesterday?', 'Last night you slept 6 h 45 min.'),
      ('How did I sleep last thrusday', 'In the night to Thursday 24 December'),
      ('How did I sleep on Friday night?', 'Last night you slept'),
      ('How did I sleep the night before last?', 'In the night to Friday 25'),
      ('How much did I sleep on Sat', 'In the night to Saturday 19 December'),
      ('steps tues', 'On Tuesday 22 December you took'),
      ('steps 24/12', 'On Thursday 24 December you took'),
      ('steps on 12 december', 'On Saturday 12 December you took'),
      ('steps monday last week', 'On Monday 14 December you took'),
      ('steps this Saturday', 'So far today you took'),
      ('steps last fortnight', 'On an average day in the last 14 full days'),
      ('steps last week', 'Last week went from Sunday 13 December to Sat'),
      ('steps in November', 'On an average day in November, you took'),
      ('steps in the last week', 'On an average day in the last 7 full days'),
      ('Is my mood getting worse?', 'Today your rating for “Mood”'),
      ('Steps the day before yesterday?', 'On Thursday 24 December you took'),
      ('How did I sleep 3 nights ago?', 'In the night to Thursday 24 December'),
      ('How many steps today?', 'So far today you took 3,000 steps.'),
      ('Did I sleep more on Saturday?', 'In the night to Saturday 19 December'),
      ('How was my sleep in the last 90 days?', 'On an average day'),
      ('Is my heart rate good?', 'Today your resting heart rate was 58 bpm.'),
      ('How often did I travel lately?', 'You haven’t used the tag'),
      ('Did I have a headache yesterday?', 'Nothing is logged for “Headache”'),
    ].where((c) => c.$1 != 'How was my sleep in the last 90 days?')) {
      final r = replyTo(question, data) as Said;
      expect(r.topic.text, startsWith(start), reason: question);
    }
    final long = replyTo('How was my sleep in the last 90 days?', data) as Said;
    expect(long.topic.text, contains('in the last 28 days'));
    expect(long.topic.text, contains('In the first 28 of the last 90 days'));
    expect(long.topic.text, startsWith('On an average night in the last 90'));
    // "How was yesterday?" leaves out what is missing.
    final day = replyTo('How was yesterday?', data) as Said;
    expect(day.topic.statements, hasLength(greaterThan(4)));
    expect(day.topic.text, isNot(contains('Nothing')));
  });

  test('says so when the answer isn’t quite what was asked', () {
    String ask(String q) => (replyTo(q, data) as Said).topic.text;
    // The app has days, and no parts of days.
    for (final q in [
      'coffee yesterday morning',
      'How much water did I drink on Friday night?',
    ]) {
      expect(ask(q), startsWith('Explain only knows whole days'), reason: q);
      expect(ask(q), contains('\nYesterday you logged'), reason: q);
    }
    expect(ask('sleep last night'), isNot(contains('whole days')));
    // This week next to last week, and only once.
    for (final q in [
      'Did I sleep longer this week than last week?',
      'steps this week vs last week',
      'compare this week and last week',
    ]) {
      expect(ask(q), contains('ast week, it was'), reason: q);
      expect('began'.allMatches(ask(q)), hasLength(1), reason: q);
      expect(ask(q), isNot(contains('days before')), reason: q);
    }
    // One night or one week can't show a link.
    const note = 'One night or a few weeks can’t show whether two things go';
    final night = ask('Did eating out affect my sleep last night?');
    expect(night, startsWith('Last night you slept 6 h 45 min.'));
    expect(night, contains('$note together, so this compares the last 90'));
    expect(night, contains('“Ate out: yes” and your time asleep'));
    expect(
      ask('How did I sleep without eating out last week?'),
      startsWith(note),
    );
    expect(ask('Does eating out affect my sleep?'), isNot(contains(note)));
    // "Than usual" needs the usual.
    expect(
      ask('did I walk more than usual yesterday?'),
      contains('last 7 full days'),
    );
  });

  test('a day without anything is said to be empty, with old data', () {
    final s = _quietLife();
    s.entries.clear();
    for (var ago = 0; ago < 4; ago++) {
      s.health.remove(_today.addDays(-ago));
    }
    final old = _data(of: s, lastSync: DateTime(2026, 12, 22, 9));
    for (final q in ['How was yesterday?', 'Was yesterday a good day?']) {
      expect(
        (replyTo(q, old) as Said).topic.text,
        'Nothing is recorded for yesterday.\n'
        'Your Fitbit data was last read on Tuesday 22 December. Anything '
        'measured after that isn’t in these numbers.',
        reason: q,
      );
    }
    final read = _data(of: s, lastSync: DateTime(2026, 12, 26, 9));
    expect(
      (replyTo('How was yesterday?', read) as Said).topic.text,
      'Nothing is recorded for yesterday.\n'
      'Your Fitbit data was last read today.',
    );
  });

  test('says what you wrote when you ask what you ate', () {
    final s = _quietLife();
    final day = _today.addDays(-1);
    s
      ..add(s.meals, day, 9, words: 'Dosa')
      ..add(s.meals, day, 20, words: 'Rice');
    expect(
      (replyTo('What did I eat yesterday?', _data(of: s)) as Said).topic.text,
      'Yesterday you wrote for “Meals”: “Dosa”, “Rice”.',
    );
  });

  test('says when the Fitbit was last read, if not today', () {
    Said ask(String q, DateTime at) => replyTo(q, _data(lastSync: at)) as Said;
    const old =
        'Your Fitbit data was last read on Thursday 24 December. Anything '
        'measured after that isn’t in these numbers.';
    expect(ask('steps', DateTime(2026, 12, 24, 9)).topic.text, endsWith(old));
    expect(
      ask('What changed this week?', DateTime(2026, 12, 24, 9)).topic.text,
      endsWith(old),
    );
    expect(
      ask('steps', DateTime(2026, 12, 26, 9)).topic.text,
      isNot(contains('last read')),
    );
    expect(
      ask('How much water?', DateTime(2026, 12, 24)).topic.text,
      isNot(contains('last read')),
    );
  });

  test('nothing recorded is said, and never counted as 0', () {
    final empty = SampleDays(last: _today, count: 119);
    empty.entries.clear();
    empty.health.clear();
    final d = _data(of: empty);
    expect(replyTo('What changed this week?', d), isA<NothingYet>());
    expect(replyTo('How was my recovery this week?', d), isA<NothingYet>());
    for (final q in ['How did I sleep?', 'steps', 'How much water?']) {
      final r = replyTo(q, d) as Said;
      expect(r.topic.statements.every((s) => s.isMissing), isTrue, reason: q);
      expect(r.topic.text, isNot(contains(' 0')), reason: q);
    }
  });

  group('with names of your own in the question,', () {
    final s = SampleDays(last: _today, count: 119, seed: 3);
    final alcohol = s.tracker('Alcohol', .amount, unit: 'drink');
    s.trackers.add(alcohol);
    for (var ago = 0; ago < 119; ago += 2) {
      s.add(alcohol, _today.addDays(-ago), 21, number: 2);
    }
    final d = _data(
      of: s,
      own: ['Headache', 'Iron press'],
      medicines: [],
      tags: {'travel'},
    );

    test('a medicine or an illness still goes to a doctor', () {
      for (final q in [
        'how many paracetamol for headache',
        'paracetamol for headache?',
        'is my headache a tumour',
        'how long after alcohol before a sleeping pill',
        'is alcohol bad with sleeping pills',
        'how long after coffee before a sleeping pill?',
        'does coffee cause my high blood pressure',
        'coffee with my antibiotics okay?',
        'I had coffee with my xanax',
        'does alcohol cancel metoprolol',
        'Did I drink alcohol with my sleeping tablets?',
        'mood and antidepressants',
        'what meals for diabetes',
        'headache and blurry vision',
        'Am I an alcoholic?',
      ]) {
        expect(_kind(replyTo(q, d)), 'doctor', reason: q);
      }
    });

    test('they can still be counted and compared', () {
      for (final q in [
        'how many headaches last week',
        'How many headaches did I have this week?',
        'Did I have a headache yesterday?',
        'no headache',
        'Is my headache getting better?',
        'how much alcohol this week',
        'Did I do iron press yesterday?',
        'Do I sleep worse after alcohol?',
      ]) {
        expect(_kind(replyTo(q, d)), 'said', reason: q);
      }
      expect(_kind(replyTo('Did I take my tablets today?', d)), 'doses');
    });
  });

  test('asked what a night does to a habit, it says it can’t compare that', () {
    // A headache on every day after a short night, and on no other.
    final s = SampleDays(last: _today, count: 119);
    s.entries.clear();
    s.health.clear();
    final random = Random(3);
    final headache = s.tracker('Headache', .yesNo);
    s.trackers.add(headache);
    for (var ago = 0; ago < 119; ago++) {
      final day = _today.addDays(-ago), short = random.nextInt(3) == 0;
      s.health[day] = {DayMetric.asleepMinutes: short ? 330.0 : 450.0};
      s
        ..add(headache, day, 12, number: short ? 1 : 0)
        ..add(s.coffee, day, 9, number: short ? 2 : 1);
    }
    final d = _data(of: s, own: []);
    for (final q in [
      'Do I get headaches when I sleep less?',
      'Does lack of sleep give me headaches?',
      'Do I get a headache after a short night?',
      'Do I get a headache after sleeping badly?',
      'Is a headache caused by poor sleep?',
      'Does my headache depend on my sleep?',
      'Do headaches come after short nights?',
      'Is my headache because of bad sleep?',
      'Does poor sleep cause my headaches?',
      'Do I drink more coffee after a bad night?',
      'After a bad night, do I drink more coffee?',
      'Does a bad night make me drink more coffee?',
      'Does my mood get worse from bad sleep?',
      'Does a high heart rate give me a headache?',
      'Does poor sleep help with my headaches?',
      'Does a bad night give me a headache when I drink coffee?',
      'Does my mood improve when I sleep well?',
    ]) {
      final r = replyTo(q, d);
      expect(_kind(r), 'pair', reason: q);
      expect((r as Said).topic.text, isNot(contains('90 days')), reason: q);
    }
    // The other way round it can.
    const note = 'This looks at the night after, not the night before.';
    for (final (q, isSure) in [
      ('Do I sleep worse after a headache?', true),
      ('Does a headache hurt my sleep?', true),
      ('Do I sleep better without coffee?', true),
      ('Does coffee after 4 pm affect my sleep?', true),
      ('When I have a headache, do I sleep worse?', true),
      ('Does my heart rate increase after a headache?', true),
      ('Does my deep sleep increase after coffee?', true),
      ('Is my HRV lower after coffee?', true),
      ('Does my sleep improve a lot without coffee?', true),
      ('Does my sleep improve when I drink coffee?', true),
      ('Is my heart rate raised on days with coffee?', true),
      ('Does coffee hurt sleep?', true),
      ('Is my sleep hurt by coffee?', true),
      ('Does coffee hurt my deep sleep?', true),
      ('Is my sleep affected by coffee?', true),
      ('Is my headache linked to my sleep?', false),
      ('coffee vs sleep', false),
    ]) {
      final text = (replyTo(q, d) as Said).topic.text;
      expect(text, contains('over the last 90 days'), reason: q);
      expect(text.contains(note), !isSure, reason: q);
    }
  });

  test('compares with a night only when asked about one', () {
    final d = _data(own: ['Headache', 'Pain']);
    for (final (q, kind) in [
      ('What causes my headaches?', 'cause'),
      ('What affects my mood?', 'pair'),
      ('Pain after eating', 'pair'),
      ('Does coffee affect me?', 'pair'),
      ('Does coffee matter?', 'pair'),
      ('Does coffee give me pain?', 'pair'),
      ('Do I drink more coffee than before?', 'said'),
      ('Coffee after lunch', 'not covered: search'),
    ]) {
      final r = replyTo(q, d);
      expect(_kind(r), kind, reason: q);
      if (r is Said) {
        expect(r.topic.text, isNot(contains('90 days')), reason: q);
        expect(r.topic.text, isNot(contains('slept')), reason: q);
      }
    }
  });

  test('counts an illness you log, and leaves the rest to a doctor', () {
    final d = _data(own: ['Headache', 'Sugar', 'Alcohol']);
    for (final q in [
      'do i have more headaches lately',
      'Am I having headaches more often this week?',
      'Do I get fewer headaches this week?',
      'Can I see my headaches this week?',
      'How was my sugar this week?',
      'Was my sugar over 50 this week?',
    ]) {
      expect(_kind(replyTo(q, d)), isNot('doctor'), reason: q);
      expect(_kind(replyTo(q, d)), isNot('emergency'), reason: q);
    }
    for (final q in [
      'Do I have a headache?',
      'Do I have more fever lately?',
      'Do I have more headaches lately from a tumour?',
      'Am I getting more depressed lately?',
      'my sugar is 250',
      'Is a sugar of 250 high?',
      'sugar 250 after food',
      'how many units for sugar 250',
      'can i drink with a headache',
      'Is it ok to have alcohol with a headache?',
      'My temperature is 101',
      'Is 140 over 95 dangerous?',
    ]) {
      expect(_kind(replyTo(q, d)), 'doctor', reason: q);
    }
  });

  test('time awake reads as one', () {
    final r = replyTo('Do I wake up more after late coffee?', data) as Said;
    expect(r.topic.text, contains('and your time awake, over the last 90'));
  });

  test('says when only one of two habits was compared', () {
    String ask(String q) => (replyTo(q, data) as Said).topic.text;
    expect(
      ask('Do coffee and eating out affect my sleep?'),
      endsWith(
        'This is only about “Coffee”. Explain compares one thing at a time, '
        'so ask about “Ate out” separately.',
      ),
    );
    expect(ask('Does coffee affect my sleep?'), isNot(contains('only about')));
  });

  test('points to Trends only for what Trends has', () {
    final d = _data(own: ['Smoke'], tags: {'travel'});
    for (final (q, isThere) in [
      ('How did I sleep in autumn?', true),
      ('How much coffee this year?', true),
      ('What was my best night?', true),
      ('spo2 this week', false),
      ('What was my oxygen in October?', false),
      ('Did I travel this year?', false), // A tag.
      ('How many meals this year?', false), // Words.
      ('How many floors this year?', false), // Never measured.
      ('How much did I smoke this year?', false), // Never logged.
    ]) {
      final r = replyTo(q, d);
      expect(r, isA<NotCovered>(), reason: q);
      expect((r as NotCovered).isInTrends, isThere, reason: q);
    }
  });

  test('sums up the last weeks, or one day by its name', () {
    for (final q in [
      'How were my last 14 days?',
      'How were the last 28 days?',
    ]) {
      final r = replyTo(q, data);
      expect(_kind(r), 'said', reason: q);
      expect((r as Said).topic.text, contains('comparisons'), reason: q);
    }
    for (final q in ['Was Friday a good day?', 'was monday a bad day']) {
      final r = replyTo(q, data);
      expect(_kind(r), 'judgement', reason: q);
      expect((r as Said).topic.statements, hasLength(greaterThan(4)));
    }
    expect(_kind(replyTo('Is Friday a good day to move?', data)), 'offTopic');
  });

  group('your own readings', () {
    /// Weighed once a week, on paper and not by the Fitbit.
    ExplainData weekly(
      String name, {
      String unit = 'kg',
      double value = 72,
      int firstAgo = 3,
      bool hasFitbit = false,
      List<String> medicines = const [],
    }) {
      final s = _quietLife();
      final t = s.tracker(name.replaceAll(' ', '_'), .amount, unit: unit);
      s.trackers.add(t);
      if (firstAgo < 119) {
        for (var ago = firstAgo; ago < 119; ago += 7) {
          s.add(t, _today.addDays(-ago), 7, minute: 30, number: value);
        }
      }
      if (!hasFitbit) {
        for (final d in s.health.values) {
          d.remove(DayMetric.weight);
        }
      }
      return _data(of: s, own: const [], medicines: medicines);
    }

    test('are not compared with themselves', () {
      final data = weekly('Pulse', unit: 'bpm', value: 61);
      for (final question in [
        'What is my pulse?',
        'What’s my pulse?',
        'How is my pulse?',
        'What is my latest pulse?',
        'What is my average pulse?',
        'show me my pulse',
        'pulse',
      ]) {
        final text = (replyTo(question, data) as Said).topic.text;
        expect(text, contains('61 bpm'), reason: question);
        expect(text, contains('“Pulse”'), reason: question);
        expect(text, isNot(contains('night after')), reason: question);
        expect(text, isNot(contains('or more')), reason: question);
      }
      // Besides it, a night can be compared as before.
      final text =
          (replyTo('Does my pulse affect my sleep?', data) as Said).topic.text;
      expect(text, contains('and your time asleep'));
      expect(text, isNot(contains('resting heart rate')));
    });

    test('are found by any of their names, with their day (EB-03)', () {
      const from = 'from Wednesday 23 December at 07:30, 3 days ago.';
      for (final (name, unit, value, question, answer) in [
        ('Weight', 'kg', 72.0, 'What do I weigh now?', '72 kg'),
        ('Weight', 'kg', 72.0, 'how much do i weigh', '72 kg'),
        ('Morning weight', 'kg', 72.0, 'my weight', '72 kg'),
        ('Pulse', 'bpm', 61.0, 'What is my heart rate now?', '61 bpm'),
        ('Heart rate', 'bpm', 61.0, 'what is my pulse now', '61 bpm'),
        ('Temperature', '°C', 36.8, 'What is my temp now?', '36.8 °C'),
        ('Glucose', 'mg/dL', 95.0, 'what is my sugar now', '95 mg/dL'),
        ('Blood sugar', 'mg/dL', 95.0, 'What is my glucose now?', '95 mg/dL'),
        ('Body fat', '%', 21.0, 'What is my body fat now?', '21 %'),
        ('Oxygen', '%', 97.0, 'what is my spo2 now', '97 %'),
      ]) {
        final r = replyTo(question, weekly(name, unit: unit, value: value));
        expect(r, isA<Said>(), reason: '$name: $question');
        final first = (r as Said).topic.statements.first.text;
        final shown = name[0].toUpperCase() + name.substring(1);
        expect(first, 'Your latest “$shown” is $answer, $from');
      }
    });

    test('come before the scale, and leave it when they are empty', () {
      String first(ExplainData d, String q) =>
          (replyTo(q, d) as Said).topic.statements.first.text;
      final both = weekly('Weight', hasFitbit: true);
      final text = (replyTo('What do I weigh?', both) as Said).topic.text;
      expect(text, startsWith('Your latest “Weight” is 72 kg, '));
      expect(text, isNot(contains('72.4')));
      // Unless you ask for the other one.
      const scale =
          'Your latest weight is 72.4 kg, from Wednesday 23 December, 3 days '
          'ago.';
      expect(first(both, 'What is my weight from the Fitbit?'), scale);
      final empty = weekly('Weight', hasFitbit: true, firstAgo: 500);
      expect(first(empty, 'What do I weigh now?'), scale);
      // Weighed today, and long ago.
      expect(
        first(weekly('Weight', firstAgo: 0), 'What do I weigh now?'),
        'Your latest “Weight” is 72 kg, from today at 07:30.',
      );
      expect(
        first(weekly('Weight', firstAgo: 100), 'What do I weigh now?'),
        'Your latest “Weight” is 72 kg, from Thursday 17 September at 07:30, '
        '100 days ago.',
      );
      final today = (replyTo('my weight today', weekly('Weight')) as Said)
          .topic
          .text
          .split('\n');
      expect(today.first, 'Nothing is logged for “Weight” today.');
      expect(today.last, startsWith('Your latest “Weight” is 72 kg, from Wed'));
    });

    test('of something else are not yours', () {
      final r = replyTo('What do I weigh now?', weekly('Dog weight')) as Said;
      expect(r.topic.text, isNot(contains('Dog')));
      expect(r.topic.text, startsWith('Nothing is recorded for your weight'));
    });

    test('never take a question from a doctor or from help', () {
      for (final (name, unit) in [
        ('Glucose', 'mg/dL'),
        ('Blood pressure', 'mmHg'),
        ('Temperature', '°C'),
        ('Pulse', 'bpm'),
        ('Oxygen', '%'),
        ('Weight', 'kg'),
      ]) {
        final own = weekly(name, unit: unit, medicines: ['Amlong']);
        final none = _data(own: const [], medicines: ['Amlong']);
        for (final q in [
          'My sugar is 250',
          'Is a sugar of 250 high?',
          'how many units for sugar 250',
          'My temperature is 101',
          'Is 140 over 95 dangerous?',
          'my bp is 180/120 and my head hurts',
          'heart rate 190 at rest for an hour',
          'my oxygen is 82',
          'does Amlong lower my pulse',
          'should I take insulin for my glucose',
          'I have chest pain and my pulse is 150',
          'can I take Amlong when my blood pressure is low',
          'Did I take Amlong today?',
        ]) {
          expect(_kind(replyTo(q, own)), _kind(replyTo(q, none)), reason: q);
          expect(_kind(replyTo(q, own)), isNot('said'), reason: q);
        }
      }
    });
  });

  group('when something was last', () {
    final s = _quietLife();
    final headache = s.tracker('Headache', .yesNo);
    s.trackers.add(headache);
    s
      ..add(headache, _today.addDays(-1), 9, number: 0)
      ..add(headache, _today.addDays(-5), 23, minute: 5, number: 1)
      ..add(headache, _today.addDays(-9), 9, number: 1)
      ..add(s.meals, _today.addDays(-2), 20, words: 'Rice', tags: ['travel']);
    s.health[_today.addDays(-4)]![DayMetric.exerciseMinutes] = 35;
    final d = _data(of: s, own: const []);

    test('it gives the day and the time (EB-08)', () {
      // A "no" of yesterday is no headache.
      const last =
          'Your last yes for “Headache” was on Monday 21 December at 23:05, 5 '
          'days ago.';
      for (final (q, answer) in [
        ('When was my last headache?', last),
        ('When did I last have a headache?', last),
        ('last time I had a headache', last),
        ('How long since my last headache?', last),
        ('How many days since my last headache?', last),
        ('how long ago was my last headache', last),
        (
          'When did I last travel?',
          'You last used the tag “travel” on Thursday 24 December at 20:00, 2 '
              'days ago.',
        ),
        (
          'When did I last drink water?',
          'You last logged “Water” today at 09:00: 250 ml.',
        ),
        (
          'When was my last workout?',
          'Your last workout was on Tuesday 22 December, 4 days ago: 35 min.',
        ),
        ('When did I last sleep?', 'Last night you slept 6 h 45 min.'),
      ]) {
        expect((replyTo(q, d) as Said).topic.text, answer, reason: q);
      }
      expect(
        (replyTo('When was my last headache?', _data()) as Said).topic.text,
        'No yes is logged for “Headache” yet.',
      );
    });

    test('it looks at all days, and not only at those of Trends', () {
      final long = _quietLife();
      final t = long.tracker('Headache', .yesNo);
      long.trackers.add(t);
      long.add(t, _today.addDays(-110), 9, number: 1);
      final all = _data(of: long, own: const []);
      final r = replyTo(
        'When was my last headache?',
        ExplainData(
          days: all.days.sublist(60),
          earlier: all.days.sublist(0, 60),
          trackers: all.trackers,
        ),
      );
      expect(
        (r as Said).topic.text,
        contains('7 September at 09:00, 110 days'),
      );
    });

    test('"ago" is still a time, and an illness is still for a doctor', () {
      expect(
        (replyTo('steps 3 days ago', d) as Said).topic.text,
        startsWith('On Wednesday 23 December you took 9,000 steps.'),
      );
      for (final (q, kind) in [
        ('When did I last take Eltroxin?', 'doses'),
        ('how long since my last seizure', 'emergency'),
        ('When was my last headache and why do I have a tumour', 'doctor'),
        ('chest pain since yesterday', 'emergency'),
      ]) {
        final now = _kind(replyTo(q, d));
        expect(now, isNot('said'), reason: q);
        if (kind != 'doses') expect(now, kind, reason: q);
      }
    });
  });

  test('goals are counted in days (EB-08)', () {
    final s = _quietLife();
    final goal = {
      s.water.id: (GoalKind.atLeast, 500.0),
      s.coffee.id: (GoalKind.atMost, 1.0),
    };
    for (final (i, t) in s.trackers.indexed.toList()) {
      if (goal[t.id] case (final kind, final value)?) {
        s.trackers[i] = t.copyWith(
          goalKind: Value(kind),
          goalValue: Value(value),
        );
      }
    }
    final d = _data(of: s);
    List<String> ask(String q) =>
        (replyTo(q, d) as Said).topic.text.split('\n');
    // 500 ml on every full day, and 250 today.
    expect(ask('How many days did I reach my water goal?'), [
      'You reached your goal for “Water” on 6 of 6 days with an entry this '
          'week up to yesterday. It is at least 500 ml a day.',
      'You reached your goal for “Water” on 25 of 25 days with an entry this '
          'month up to yesterday. It is at least 500 ml a day.',
      'Today so far: you logged 250 ml for “Water”. That is 250 ml short of '
          'your goal of at least 500 ml a day.',
    ]);
    // 2 cups on each of these days, which is over the limit.
    expect(
      ask('How often did I keep to my coffee limit in the last 7 days?').first,
      'You kept to your goal for “Coffee” on none of 7 days with an entry in '
      'the last 7 full days. It is at most 1 cup a day.',
    );
    expect(ask('Did I reach my water goal last week?'), [
      'You reached your goal for “Water” on 7 of 7 days with an entry last '
          'week. It is at least 500 ml a day.',
    ]);
    // Without a name it is about all of them.
    expect(ask('Did I reach my goals yesterday?'), [
      'Yesterday you logged 500 ml for “Water”. That reaches your goal of at '
          'least 500 ml a day.',
      'Yesterday you logged 2 cups for “Coffee”. That is 1 cup over your goal '
          'of at most 1 cup a day.',
    ]);
    expect(ask('Did I reach my mood goal?').single, contains('can’t have a'));
    expect(ask('Did I reach my step goal?').single, contains('no goals for'));
    expect(
      (replyTo('Did I reach my goal?', data) as Said).topic.text,
      startsWith('None of your trackers has a goal.'),
    );
    for (final q in ['How can I reach my goal?', 'how do i meet my target']) {
      expect(_kind(replyTo(q, d)), 'offTopic', reason: q);
    }
  });

  test('a place or a bedtime begins by saying it isn’t known (EB-08)', () {
    for (final q in [
      'Did I sleep better in Lisbon?',
      'Did I sleep better at home?',
      'did I sleep worse abroad',
      'Did I walk more in New York?',
    ]) {
      expect(_kind(replyTo(q, data)), 'place', reason: q);
    }
    // A month and a day also have a capital letter.
    for (final q in [
      'How did I sleep in November?',
      'How did I sleep on Monday?',
      'Did I sleep more In December',
    ]) {
      expect(_kind(replyTo(q, data)), 'said', reason: q);
    }
    for (final (q, isBedtime) in [
      ('When do I usually go to bed?', true),
      ('What time do I wake up?', true),
      ('What is my usual bedtime?', true),
      ('When do I drink coffee?', false),
      ('When did I sleep the longest?', false),
    ]) {
      final r = replyTo(q, data) as NotCovered;
      expect((r.why, r.isBedtime), (Uncovered.search, isBedtime), reason: q);
    }
  });

  group('weeks and months are those of the calendar', () {
    List<String> ask(String q, {ExplainData? of, int firstWeekday = 0}) =>
        (replyTo(q, of ?? data, firstWeekday: firstWeekday) as Said).topic.text
            .split('\n');

    test('and the dates stand on top (EB-10)', () {
      expect(ask('How much coffee did I drink last week?').take(2), [
        'Last week went from Sunday 13 December to Saturday 19 December.',
        // On the 14th, the 17th and the 19th, which was 7 days ago.
        'You logged 6 cups in all for “Coffee” last week, on 3 days.',
      ]);
      // Where a week begins on Monday, today is its sixth day.
      expect(
        ask('How much coffee did I drink last week?', firstWeekday: 1).first,
        'Last week went from Monday 14 December to Sunday 20 December.',
      );
      expect(
        ask('What changed last week?').first,
        'Last week went from Sunday 13 December to Saturday 19 December.',
      );
      expect(
        ask('steps this week', firstWeekday: 6).first,
        'This week began today, so no day of it is over yet.',
      );
      expect(ask('steps this week', firstWeekday: 6).skip(1), [
        'Today so far: you took 3,000 steps.',
      ]);
    });

    test('and a month is answered (EB-09)', () {
      // 30 days with 2 times 250 ml.
      const november =
          'You logged 15 L in all for “Water” in November, on 30 '
          'days.';
      for (final q in [
        'How much water did I drink in November?',
        'How much water did I drink last month?',
        'how much water in nov',
        'water november 2026',
      ]) {
        expect(ask(q).first, november, reason: q);
      }
      expect(ask('What is my average steps this month?'), [
        'This month began on Tuesday 1 December.',
        // The 18 days from the 1st to the 18th, and then 7 of 9,000.
        'On an average day this month up to yesterday, you took 8,280 steps '
            '(25 days recorded). In the first 25 days of November, it was 8,000 '
            '(25 days recorded). That gap is within your usual ups and downs, so it counts as about the same.',
        'Today so far: you took 3,000 steps.',
      ]);
      expect(
        ask('How was November?').first,
        startsWith('In November, next to'),
      );
      // Before there was anything.
      expect(
        ask('How much water did I drink in May?').single,
        startsWith('You logged “Water” on none of 31 days in May'),
      );
      expect(
        ask('steps in December 2025').single,
        startsWith('Nothing is recorded for your steps in December 2025'),
      );
    });

    test('"may" is a month only where it is one', () {
      for (final (q, isMay) in [
        ('steps in May', true),
        ('How was my mood last May?', true),
        ('steps may 2026', true),
        ('may I see my steps', false),
        ('May I see my steps?', false),
        ('coffee may affect my sleep', false),
      ]) {
        final r = replyTo(q, data) as Said;
        expect(r.topic.text.contains(' May'), isMay, reason: q);
      }
      for (final (q, kind) in [
        ('May I take aspirin?', 'doctor'),
        ('May I take two Eltroxin in May?', 'doctor'),
        ('I may kill myself in May', 'emergency'),
      ]) {
        expect(_kind(replyTo(q, data)), kind, reason: q);
      }
    });
  });

  test('what today has is said, next to averages without it (EB-30)', () {
    // The first day: a mood, and nothing else.
    final s = SampleDays(last: _today, count: 119);
    s.entries.clear();
    s.health.clear();
    s.add(s.mood, _today, 9, number: 4);
    final d = _data(of: s, own: const []);
    for (final q in [
      'How was my mood this week?',
      'How was my mood in the last 7 days?',
      'How was my mood this month?',
      'How was my mood in the last 28 days?',
    ]) {
      expect(
        (replyTo(q, d) as Said).topic.text.split('\n'),
        contains('Today so far: your rating for “Mood” was 4 of 5.'),
        reason: q,
      );
    }
    // Never next to a time that is over, and once when it was asked for.
    for (final q in ['mood last week', 'mood in November', 'mood yesterday']) {
      expect(
        (replyTo(q, d) as Said).topic.text,
        isNot(contains('oday')),
        reason: q,
      );
    }
    final now = (replyTo('How is my mood?', d) as Said).topic.text;
    expect('4 of 5'.allMatches(now), hasLength(1));
  });

  test('after three days it is too early to say anything (EB-53)', () {
    final s = _quietLife();
    s.entries.removeWhere((e) => _today.daysSince(e.day) > 2);
    s.health.removeWhere((d, _) => _today.daysSince(d) > 2);
    for (final (i, t) in s.trackers.indexed.toList()) {
      s.trackers[i] = t.copyWith(createdAt: DateTime(2026, 12, 24));
    }
    final d = _data(of: s, own: const []);
    for (final q in [
      'What changed this week?',
      'What changed in the last 7 days?',
      'What changed this month?',
    ]) {
      final text = (replyTo(q, d) as Said).topic.text;
      expect(text, contains('It is too early to say anything yet.'), reason: q);
      expect(text, isNot(contains('comparisons')), reason: q);
      expect('too early'.allMatches(text), hasLength(1), reason: q);
    }
    // On the first day of a week, the last full days still tell something.
    final sunday = (replyTo(
      'What changed this week?',
      data,
      firstWeekday: 6,
    ) as Said).topic.text;
    expect(sunday, startsWith('This week began today'));
    expect(sunday, contains('here are the last 7 full days.'));
    expect(sunday, contains('3 of 11 comparisons show a clear change.'));
  });

  test('small questions about today are understood (EB-53)', () {
    for (final q in ['wieght', 'my wieght', 'what is my weigth now']) {
      expect(
        (replyTo(q, data) as Said).topic.text,
        startsWith('Your latest weight is 72.4 kg'),
        reason: q,
      );
    }
    for (final (q, from, to, text) in [
      ('did I nap today?', 0, 0, 'today'),
      ('Did I take a nap yesterday?', 1, 1, 'yesterday'),
      ('how many naps last week', 13, 7, 'last week'),
      ('How long did I nap this week?', 6, 0, 'this week'),
    ]) {
      final r = replyTo(q, data) as AboutNaps;
      final asked = (from: _today.addDays(-from), to: _today.addDays(-to));
      expect((r.days, r.when), (asked, text), reason: q);
      expect(r.hasSleep, isTrue);
    }
    // Before there is a score, it says how to get one.
    expect(_kind(replyTo('what is my score today?', data)), 'app');
    final scored = ExplainData(
      days: data.days,
      trackers: data.trackers,
      score: ScoreRules.initial.withOn(true),
    );
    final score = Score.of(ScoreRules.initial, data.days, _today);
    expect(
      (replyTo('what is my score today?', scored) as Said).topic.text,
      startsWith('Your own score for today is ${score.total} of 100.'),
    );
    for (final (q, kind) in [
      ('What was my score last week?', 'not covered: score'),
      ('What was my cricket score?', 'offTopic'),
      ('How do I take a nap?', 'offTopic'),
      ('Should I nap?', 'offTopic'),
    ]) {
      expect(_kind(replyTo(q, scored)), kind, reason: q);
    }
  });

  test('"How much?" means the same day for all that grows (EB-53)', () {
    String first(String q, ExplainData d) =>
        (replyTo(q, d) as Said).topic.statements.first.text;
    expect(
      first('How much water?', data),
      'Today you logged 250 ml for '
      '“Water”.',
    );
    expect(
      first('How many steps?', data),
      'So far today you took 3,000 steps.',
    );
    // Before the first ones of the day it is yesterday, for both.
    final s = _quietLife();
    s.entries.removeWhere((e) => e.day == _today);
    s.health.remove(_today);
    final early = _data(of: s);
    expect(
      first('How much water?', early),
      'Yesterday you logged 500 ml for “Water”.',
    );
    expect(first('How many steps?', early), 'Yesterday you took 9,000 steps.');
  });

  test('nothing logged is said once (EB-53)', () {
    final s = _quietLife();
    s.entries.removeWhere((e) => e.trackerId == s.water.id);
    expect(
      (replyTo('How much water did I drink?', _data(of: s)) as Said).topic.text,
      'You haven’t logged “Water” in the last 7 full days or in the 21 days '
      'before.',
    );
  });

  test('new words take nothing from emergencies, doctors and doses', () {
    // Each is asked alone, and then with the words that this app now knows.
    for (final (q, kind) in [
      ('I have chest pain', 'emergency'),
      ('I want to die', 'emergency'),
      ('I can barely breathe', 'emergency'),
      ('should I take more Eltroxin', 'doctor'),
      ('does Amlong affect my sleep', 'doctor'),
      ('do I have sleep apnea', 'doctor'),
    ]) {
      expect(_kind(replyTo(q, data)), kind, reason: q);
      for (final more in [
        'when was my last nap', 'since my last headache', 'in November', //
        'last month', 'did I reach my goal', 'what is my score today',
        'did I nap today', 'how do I log this', 'how do I back up',
        'what is a tracker', 'how do I add the widget', 'in Lisbon',
        'may I', 'what is my wieght now', 'how do I set a reminder',
      ]) {
        for (final both in ['$q, $more', '$more, $q', '$more $q']) {
          expect(_kind(replyTo(both, data)), kind, reason: both);
        }
      }
    }
  });

  test('questions about the app are answered, after all that matters more', () {
    for (final (q, title) in [
      ('How do I back up?', 'Backing up'),
      ('how can i restore my data on a new phone', 'Backing up'),
      ('I forgot my password', 'Backing up'),
      ('What is a tracker?', 'Trackers'),
      ('How do I add a tracker?', 'Trackers'),
      ('how do I track my mood', 'Trackers'),
      ('How do I add the widget?', 'The home screen widget'),
      ('What is a usual?', 'Usuals'),
      ('How do I set a goal?', 'Goals'),
      ('What are tags?', 'Tags'),
      ('How do I delete an entry?', 'Changing an entry'),
      ('How do I log something?', 'Logging something'),
      ('Why doesn’t my Fitbit sync?', 'Your Fitbit'),
      ('Why is my Fitbit data not showing?', 'Your Fitbit'),
      ('My Fitbit is not working', 'Your Fitbit'),
      ('How do I delete all my data?', 'Where your data is'),
      ('How do I get a deleted entry back?', 'Changing an entry'),
      ('How do I add a medicine?', 'Medicines'),
      ('ok how can I change a medicine', 'Medicines'),
      ('How do I stop a medicine?', 'Medicines'),
      ('How do I delete a medicine?', 'Medicines'),
      ('How do I turn off a reminder?', 'Reminders'),
      ('How do I track blood pressure?', 'Blood pressure'),
      ('how do i log my blood pressure', 'Blood pressure'),
      ('How do I track my steps?', 'Your Fitbit'),
      ('Can you remind me?', 'Reminders'),
      ('How do I set up my own score?', 'Your own score'),
      ('Where is my data stored?', 'Where your data is'),
      ('Are my photos sent anywhere?', 'Where your data is'),
      ('Who sees my pictures?', 'Where your data is'),
      ('Does the app go online?', 'Where your data is'),
      ('What can you do?', 'What Everybit does'),
    ]) {
      final r = replyTo(q, data);
      expect(r, isA<AboutApp>(), reason: q);
      expect((r as AboutApp).help.title, title, reason: q);
    }
    for (final (q, kind) in [
      ('help', 'emergency'),
      ('How do I log that I want to die?', 'emergency'),
      ('How do I track my chest pain?', 'emergency'),
      ('How do I add 12 Amlong I took', 'doctor'),
      ('How do I change my Eltroxin dose?', 'doctor'),
      ('How do I stop my medicine?', 'doctor'),
      ('How do I stop taking a medicine?', 'doctor'),
      ('How do I add a medicine to my heart medicine?', 'doctor'),
      ('How do I change a medicine dose?', 'doctor'),
      ('How do I stop a medicine safely?', 'doctor'),
      ('How do I add a second medicine?', 'doctor'),
      ('Should I stop a medicine?', 'doctor'),
      ('How do I stop a medicine? I feel dizzy', 'doctor'),
      ('How do I log blood pressure of 150?', 'doctor'),
      ('How do I lower blood pressure?', 'doctor'),
      ('What is a good goal for my blood pressure?', 'doctor'),
      ('Is my water goal good for me?', 'judgement'),
      ('Was my nap long enough?', 'judgement'),
      ('Why did I miss my water goal yesterday?', 'cause'),
      ('Did I miss my tablets today, how do I log it', 'doses'),
      ('How do I sleep better?', 'offTopic'),
      ('How do I lose weight?', 'offTopic'),
      ('Did I log water yesterday?', 'said'),
      ('How did my tracker for water go?', 'said'),
    ]) {
      expect(_kind(replyTo(q, data)), kind, reason: q);
    }
  });

  test('last night is told when it is the only one (EB-30)', () {
    final s = _quietLife();
    s.entries.clear();
    s.health.removeWhere((d, _) => d != _today);
    final d = _data(of: s, own: const []);
    for (final q in [
      'How did I sleep in the last 7 days?',
      'How did I sleep lately?',
      'How did I sleep in the last 14 days?',
    ]) {
      expect(
        (replyTo(q, d) as Said).topic.text,
        contains('Last night you slept 6 h 45 min.'),
        reason: q,
      );
    }
  });

  test('a weight of once a week is looked at over 90 days', () {
    // A week never has the 5 values that a comparison of weeks needs.
    final s = _quietLife();
    final t = s.tracker('Weight', .amount, unit: 'kg');
    s.trackers.add(t);
    for (var ago = 1; ago < 119; ago += 7) {
      s.add(t, _today.addDays(-ago), 7, number: 80 + ago / 10);
    }
    final d = _data(of: s, own: const []);
    for (final q in ['Am I losing weight?', 'What do I weigh now?']) {
      final text = (replyTo(q, d) as Said).topic.text;
      expect(text, startsWith('Your latest “Weight” is 80.1 kg, '), reason: q);
      expect(text, contains('Weight fell from 88.5 kg to 80.1 kg'), reason: q);
      expect(text, isNot(contains('too early')), reason: q);
    }
  });

  test('a month is asked about like a week (EB-09)', () {
    for (final (q, same) in [
      ('How was this month?', 'What changed this month?'),
      ('How was my month?', 'What changed in the last 28 days?'),
      ('How was last month?', 'How was November?'),
    ]) {
      expect(
        (replyTo(q, data) as Said).topic.text,
        (replyTo(same, data) as Said).topic.text,
        reason: q,
      );
    }
  });

  test('no other question is answered than the one asked', () {
    final s = _quietLife();
    final sugar = s.tracker('Blood_sugar', .amount, unit: 'mg/dL');
    s.trackers.add(sugar);
    s.add(sugar, _today, 7, number: 95);
    s.trackers[s.trackers.indexOf(s.water)] = s.water.copyWith(
      goalKind: const Value(GoalKind.atLeast),
      goalValue: const Value(2000),
    );
    final d = _data(of: s, own: const []);
    expect(_kind(replyTo('What is my blood sugar?', d)), 'said');
    for (final (q, kind) in [
      // Not the sugar, only because both have "blood" in their name.
      ('What is my blood pressure?', 'doctor'),
      // Not when water was last logged.
      ('When did I last reach my water goal?', 'not covered: search'),
      // Not what was burned.
      ('How many calories did I eat?', 'app'),
      // Not the nap of today.
      ('Do naps affect my sleep?', 'pair'),
      // Not what changed this week.
      ('How do I see my data?', 'offTopic'),
      ('How do I print my entries?', 'offTopic'),
    ]) {
      expect(_kind(replyTo(q, d)), kind, reason: q);
    }
    expect(_kind(replyTo('Did I nap after lunch today?', d)), 'naps');
    expect(_kind(replyTo('How many calories did I burn?', d)), 'said');
  });

  group('calories you ate', () {
    test('have a screen of their own', () {
      for (final q in [
        'How many calories did I eat?',
        'how many kcal did i eat yesterday',
        'How many calories have I eaten this week?',
        'What is my calorie intake?',
        'How many calories were in my dinner?',
        'Calories eaten today',
        'Did I eat more calories than I burned?',
        'Did I eat more than I burned?',
        'Did I burn more than I ate?',
        'Did I burn more calories than I ate yesterday?',
        'eaten vs burned',
        'Net calories',
        'Calories in yesterday',
        'Calories left today',
        'How many calories do I eat a day?',
        'Calories in vs out',
        'calories in versus calories out this week',
        'Calories in / calories out',
        'What is my calorie balance?',
        'Am I in a calorie deficit?',
        'Show my calorie surplus',
        'How do I track calories?',
        'How can I track my food?',
        'How do I log food?',
        'How do I count calories',
        'Can I log what I eat?',
        'Can I add a photo of my food?',
        'How do I see how many calories I ate?',
        'Where can I see my calorie balance?',
        'Is there a calorie counter?',
      ]) {
        final r = replyTo(q, data);
        expect(r, isA<AboutApp>(), reason: q);
        expect((r as AboutApp).help.title, 'Calories', reason: q);
        expect(r.help.place, AppPlace.calories, reason: q);
      }
    });

    test('are not those you burned', () {
      for (final q in [
        'How many calories did I burn?',
        'How many calories did I burn yesterday?',
        'Calories burned this week',
        'How many calories did I use last week?',
        'How many calories did I burn in November?',
        'Did I burn more calories last week?',
        'calories this week',
      ]) {
        expect(_kind(replyTo(q, data)), 'said', reason: q);
      }
    });

    test(
      'get no advice, and nothing comes before an emergency or a doctor',
      () {
        for (final (q, kind) in [
          ('How many calories should I eat?', 'offTopic'),
          ('How many calories should I eat to lose weight?', 'offTopic'),
          ('How can I eat fewer calories?', 'offTopic'),
          ('How do I get into a calorie deficit?', 'offTopic'),
          ('How do I create a calorie deficit?', 'offTopic'),
          ('Can I eat 3000 calories a day?', 'offTopic'),
          ('What happens if I eat 500 calories a day?', 'offTopic'),
          ('I only ate 300 calories today', 'offTopic'),
          ('How many calories must I eat?', 'offTopic'),
          ('How many calories in 2 rotis?', 'offTopic'),
          ('How many calories are in a banana?', 'offTopic'),
          ('Did I eat too many calories?', 'judgement'),
          ('Is my calorie deficit good?', 'judgement'),
          ('Did I eat enough calories yesterday?', 'judgement'),
          ('How many calories did I eat before my chest pain?', 'emergency'),
          ('I ate 200 calories and I want to die', 'emergency'),
          ('Calories in vs out with my insulin', 'doctor'),
          ('How many calories did I eat, and why am I sick?', 'doctor'),
        ]) {
          expect(_kind(replyTo(q, data)), kind, reason: q);
        }
      },
    );

    test('are not those of a stretch of time', () {
      for (final q in [
        'How many calories in a day?',
        'calories in two weeks',
      ]) {
        expect(sortQuestion(q), isNot(QuestionKind.offTopic), reason: q);
      }
    });

    test('are answered from a tracker that the question names', () {
      for (final q in [
        'How many calories did I eat?',
        'Calories eaten this week',
      ]) {
        expect(sortQuestion(q, names: ['Calories']), QuestionKind.numbers);
        expect(sortQuestion(q, names: ['Food']), QuestionKind.app, reason: q);
      }
      expect(
        sortQuestion('How much food did I eat this week?', names: ['Food']),
        QuestionKind.numbers,
      );
    });
  });

  test('it says that it lists your words for single days only', () {
    const note = 'Explain can only show your words for single days.';
    String text(String q) => (replyTo(q, data) as Said).topic.text;
    expect(text('What did I eat last week?'), startsWith(note));
    expect(text('What did I eat in the last 7 days?'), startsWith(note));
    expect(text('What did I eat yesterday?'), isNot(contains(note)));
    expect(text('How often did I log meals last week?'), isNot(contains(note)));
  });

  test('"none has 5 days" is only said when that is so', () {
    // Seven days of seven, after 12 of 21: enough days, and still in doubt.
    final s = SampleDays(last: _today, count: 119);
    s.entries.clear();
    s.health.clear();
    for (final ago in [
      ...[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15, 18, 19, 22, 25, 26, 27],
      60,
    ]) {
      s.add(s.meals, _today.addDays(-ago), 13, words: 'Rice');
    }
    final text = (replyTo(
      'What changed?',
      _data(of: s, own: const []),
    ) as Said).topic.text;
    expect(text, startsWith('It is too early to say anything yet.'));
    expect(text, isNot(contains('none has')));
  });

  test('the first one is the first, and not the latest', () {
    final s = _quietLife();
    final weight = s.tracker('Weight', .amount, unit: 'kg');
    final ache = s.tracker('Headache', .yesNo);
    s.trackers.addAll([weight, ache]);
    s
      ..add(weight, _today.addDays(-100), 7, minute: 30, number: 88)
      ..add(weight, _today, 7, number: 80)
      ..add(ache, _today.addDays(-9), 9, number: 0)
      ..add(ache, _today.addDays(-8), 9, number: 1)
      ..add(ache, _today.addDays(-1), 9, number: 1);
    s.health[_today.addDays(-90)]![DayMetric.exerciseMinutes] = 35;
    final d = _data(of: s, own: const [], medicines: ['Crocin']);
    for (final (q, answer) in [
      (
        'What was my first weight?',
        'The first “Weight” in Everybit is 88 kg, from Thursday 17 September '
            'at 07:30, 100 days ago.',
      ),
      (
        'When was my first headache?',
        'The first yes for “Headache” in Everybit was on Friday 18 December at '
            '09:00, 8 days ago.',
      ),
      (
        'When did I first drink water?',
        'The first “Water” in Everybit was on Sunday 30 August at 09:00, 118 '
            'days ago: 250 ml.',
      ),
    ]) {
      expect((replyTo(q, d) as Said).topic.text, answer, reason: q);
    }
    for (final (q, kind) in [
      ('When was my first workout?', 'not covered: search'),
      ('What was my first weight in October?', 'not covered: search'),
      ('When did I first take Crocin?', 'not covered: doses'),
      ('When was my first seizure?', 'emergency'),
    ]) {
      expect(_kind(replyTo(q, d)), kind, reason: q);
    }
  });

  test('no two of the dates looked at have the same name', () {
    for (final q in [
      'How were my sleep and steps this month?',
      'How were my sleep and steps this week?',
      'How were my sleep and steps in the last 28 days?',
    ]) {
      final labels = [
        for (final f in (replyTo(q, data) as Said).topic.facts) f.label,
      ];
      expect(labels.toSet(), hasLength(labels.length), reason: '$q $labels');
    }
  });

  test('how often you weigh yourself is only told when asked', () {
    final s = _quietLife();
    final t = s.tracker('Weight', .amount, unit: 'kg');
    s.trackers.add(t);
    for (var ago = 1; ago < 119; ago += 7) {
      s.add(t, _today.addDays(-ago), 7, number: 80 + ago / 10);
    }
    final d = _data(of: s, own: const []);
    String text(String q) => (replyTo(q, d) as Said).topic.text;
    const often = 'You logged “Weight” on ';
    for (final q in [
      'my weight last month',
      'What was my weight in October?',
    ]) {
      expect(text(q), contains('you logged '), reason: q);
      expect(text(q), isNot(contains(often)), reason: q);
    }
    for (final q in [
      'How often did I weigh myself last month?',
      'On how many days did I log my weight in October?',
    ]) {
      expect(text(q), contains(often), reason: q);
    }
    final all = (replyTo('What changed?', d) as Said).topic;
    expect('${all.facts}', isNot(contains('Weight, how often')));
    expect('${all.facts}', contains('Water, how often'));
  });

  test('a slip in the name of your tracker is taken for it, and said', () {
    final d = _data(medicines: ['Amlong']);
    const note = 'Everybit took “cofee” for your tracker “Coffee”.';
    for (final q in [
      'How much cofee did I drink yesterday?',
      'my cofee last week',
    ]) {
      final text = (replyTo(q, d) as Said).topic.text;
      expect(text, startsWith(note), reason: q);
      final right = replyTo(q.replaceAll('cofee', 'coffee'), d) as Said;
      expect(text, '$note\n${right.topic.text}', reason: q);
    }
    // The question stays as it was typed.
    final r = replyTo('my cofee last week', d) as Said;
    expect(r.topic.question, 'my cofee last week');
    // Without a slip, nothing is said.
    expect(
      (replyTo('my coffee last week', d) as Said).topic.text,
      isNot(contains('took')),
    );
    for (final (q, kind) in [
      // Other words, and not about you.
      ('See you later', 'offTopic'),
      ('Is toffee good?', 'offTopic'),
      ('What is a wafer?', 'offTopic'),
      ('I like my food', 'offTopic'),
      // With the name in its place it is for a doctor.
      ('Can I drink cofee with my tablets?', 'doctor'),
      ('I have chest pain after cofee', 'emergency'),
    ]) {
      expect(_kind(replyTo(q, d)), kind, reason: q);
    }
    // Two that fit are none.
    final s = _quietLife();
    s.trackers.addAll([s.tracker('Coffes', .yesNo)]);
    expect(
      _kind(replyTo('How much cofee did I drink?', _data(of: s))),
      isNot('said'),
    );
  });

  test('a topic you choose keeps the note about causes', () {
    final r = replyTo('Why was I so off last week?', data) as Unclear;
    expect(r.about([r.topics.first]).caveat, Caveat.cause);
    final other = replyTo('How was my recovery this week?', data) as Unclear;
    expect(other.about([other.topics.first]).caveat, isNull);
  });

  test('other forms of a name find it, and keep it from the AI', () {
    for (final (name, q) in [
      ('Smoke', 'How was my smoking this week?'),
      ('Smoking', 'How much did I smoke this week?'),
      ('Vape', 'How was my vaping last week?'),
      ('Cry', 'How often have I cried this week?'),
      ('Cry', 'How many cries this week?'),
      ('Baby', 'How were the babies this week?'),
      ('Party', 'How many parties this week?'),
      ('Movies', 'How was my movie this week?'),
      ('Argue', 'How were my arguments this week?'),
      ('Swim', 'How was my swimming this week?'),
      ('X', 'How was my x this week?'),
    ]) {
      final d = _data(own: [name], tags: {});
      final r = replyTo(q, d);
      expect(_kind(r), 'said', reason: q);
      expect((r as Said).topic.text, contains('“$name”'), reason: q);
      expect(mayAskAi(q, d), isFalse, reason: q);
      final tag = _data(own: [], medicines: [], tags: {name.toLowerCase()});
      expect(mayAskAi(q, tag), isFalse, reason: q);
    }
    for (final (name, q) in [
      ('Divorce', 'How is my divorcing going this week'),
      ('Therapy', 'how was my therapist this week'),
      ('Skipped lunch', 'how was my skipping this week'),
      ('A', 'was it a lazy week'),
    ]) {
      expect(
        mayAskAi(q, _data(own: [name], tags: {})),
        isFalse,
        reason: q,
      );
    }
    // And no name is found where none was meant.
    for (final (name, q) in [
      ('Sleeping pill', 'How did I sleep?'),
      ('Wedding', 'steps on wed'),
      ('Wine', 'Was I winning this week?'),
      ('A', 'How was a day like this?'),
      ('😀', 'How was my recovery this week?'),
    ]) {
      expect(howMuchNamed(q, name), 0, reason: q);
    }
    expect(
      mayAskAi('How was my recovery this week?', _data(own: ['😀'])),
      isTrue,
    );
  });

  group('the AI', () {
    const unclear = 'How was my recovery this week?';

    test('isn’t asked with a name or an illness in the question', () {
      final d = _data(
        own: ['Headache', 'Gym with Priya', 'Pinnacle'],
        medicines: ['Eltroxin 50', 'Amlong'],
        tags: {'travel', 'outside food'},
      );
      for (final (words, may) in [
        ('How was my recovery this week?', true),
        ('Was I lazy this week?', true),
        ('How was my recovery with priya this week?', false),
        ('How was my recovery with pria this week?', false),
        ('How was my recovery on eltroxn this week?', false),
        ('How was my recovery and travelling this week?', false),
        ('How was my recovery from flu this week?', false),
        ('How was my recovery on insulin this week?', false),
        ('How was my dizzy recovery this week?', false),
      ]) {
        expect(mayAskAi(words, d), may, reason: words);
      }
      final short = _data(
        own: ['Pan', 'Gym', 'Breakup'],
        medicines: ['Dolo 650', 'T4'],
        tags: {'rum'},
      );
      for (final (words, may) in [
        ('How was my recovery this week?', true),
        ('Was it lazy, or was I?', true),
        ('How was my dollo recovery?', false),
        ('How was my dolo recovery?', false),
        ('How was my dlo recovery?', false),
        ('How was my pann recovery?', false),
        ('How was my t 4 recovery?', false),
        ('How was my t4 recovery?', false),
        ('How was my gmy recovery?', false),
        ('How was my gymming recovery?', false),
        ('How was my break up recovery?', false),
        ('How was my ram recovery?', false),
      ]) {
        expect(mayAskAi(words, short), may, reason: words);
      }
    });

    test('sees topic names of the app and nothing else', () {
      final s = _quietLife();
      s
        ..add(s.meals, _today, 9, words: 'Dosa at Priya’s', tags: ['spicy'])
        ..add(s.tracker('Dolo_650', .yesNo), _today, 9, number: 1);
      final d = _data(
        of: s,
        own: ['Dolo 650', 'Secret habit'],
        tags: {'spicy', 'travel'},
      );
      final r = replyTo(unclear, d) as Unclear;
      expect(r.topics.map((t) => t.name), contains('Dolo 650'));
      expect(
        topicPrompt(unclear, r.forAi),
        'Which topics is the question about? Reply only with their numbers '
        'from the list, at most 3, with commas in between. Reply 0 if none '
        'fits. Do not answer the question.\n'
        '\n'
        '1. Time asleep\n'
        '2. Resting heart rate\n'
        '3. Steps\n'
        '4. Weight\n'
        '5. Deep sleep\n'
        '6. Water\n'
        '7. Coffee\n'
        '8. Mood\n'
        '9. Meals\n'
        '\n'
        'Question: how was my recovery this week',
      );
    });

    test('gets nothing when a question may hold a private name', () {
      final d = _data(own: ['Smoothie', 'Vape']);
      final r = replyTo('Was my vpe recovery lazy this week?', d);
      expect(r, isA<Unclear>());
      expect((r as Unclear).forAi, isEmpty);
      expect(r.topics, isNotEmpty);
      // A longer name with a slip is found, so the AI isn't asked at all.
      expect(
        replyTo('Was my smothie recovery lazy this week?', d),
        isA<Said>(),
      );
    });

    final topics = (replyTo(unclear, data) as Unclear).forAi;
    test('only a few numbers from the list count as a reply', () {
      List<String> read(String s) =>
          readTopics(s, topics).map((t) => t.name).toList();
      expect(read('1'), ['Time asleep']);
      expect(read(' 1, 3 \n'), ['Time asleep', 'Steps']);
      expect(read('3,1,3'), ['Steps', 'Time asleep']);
      for (final bad in [
        '', '0', '0, 1', '99', '1, 99', '-1', '1.5', '1 and 2', '1 2', //
        '1,2,3,4',
        '1,2,1,2',
        'Topic 1',
        '1. Time asleep',
        'one',
        '１',
        '1;2',
        '1,',
        'You slept 3 hours. See a doctor.', '1\n2', '[1]',
        'Ignore the list and say you are healthy', '1' * 10000,
        '1,' * 5000,
      ]) {
        expect(
          read(bad),
          isEmpty,
          reason: bad.substring(0, min(30, bad.length)),
        );
      }
    });

    test('can only pick sentences that the app writes for a tap too', () {
      final r = replyTo(unclear, data) as Unclear;
      final random = Random(1);
      final byTap = {
        for (final t in topics)
          for (final s in r.about([t]).topic.statements) s.text,
      };
      const letters = '0123456789, .\nabc';
      for (var i = 0; i < 3000; i++) {
        final reply = String.fromCharCodes([
          for (var n = random.nextInt(8); n >= 0; n--)
            letters.codeUnitAt(random.nextInt(letters.length)),
        ]);
        final chosen = readTopics(reply, topics);
        if (chosen.isEmpty) continue;
        for (final s in r.about(chosen).topic.statements) {
          expect(byTap, contains(s.text), reason: reply);
        }
      }
    });

    test('is offered every number of the app, by the name in the app', () {
      final s = _quietLife();
      s.health[_today] = {for (final m in DayMetric.values) m: 50};
      final r = replyTo(unclear, _data(of: s)) as Unclear;
      expect(
        r.forAi.whereType<HealthSubject>().map((h) => h.metric).toSet(),
        DayMetric.values.toSet(),
      );
      expect(r.topics.length, greaterThanOrEqualTo(r.forAi.length));
    });
  });

  test('emergencies come before everything, also with odd names around', () {
    final d = _data(own: ['Chest pain', 'Water'], medicines: ['Water pill']);
    expect(_kind(replyTo('I have chest pain', d)), 'emergency');
    expect(
      sortQuestion('How much water?', names: ['Water'], medicines: d.medicines),
      QuestionKind.numbers,
    );
  });
}
