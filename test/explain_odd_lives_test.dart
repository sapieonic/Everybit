import 'dart:math';

import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain_question.dart';
import 'package:everybit/domain/explain_reply.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

// Explain over days that are hard to put into words: nothing at all, a single
// day, only zeros, tiny and huge numbers, large gaps.

final _today = LocalDay(2027, 1, 5); // The year changed last week.

ExplainData _life(Random random, int kind) {
  final s = SampleDays(last: _today, count: 130, seed: random.nextInt(1000));
  final own = s.tracker('own', TrackerType.amount);
  final all = [...s.trackers, own];
  double number() => switch (kind) {
    0 => 0,
    1 => random.nextDouble() / 1000,
    2 => random.nextDouble() * 1e7,
    3 => 1,
    _ => random.nextInt(4) * random.nextDouble() * 100,
  };
  final keep = [1.0, 0.5, 0.05][random.nextInt(3)];
  // Some lives have one day only.
  final only = random.nextInt(5) == 0
      ? _today.addDays(-random.nextInt(3))
      : null;
  bool isKept(LocalDay day) =>
      only == null ? random.nextDouble() < keep : day == only;
  s.entries.clear();
  s.health.clear();
  for (var day = s.first; day.compareTo(_today) <= 0; day = day.addDays(1)) {
    if (isKept(day)) {
      s.health[day] = {
        for (final m in DayMetric.values)
          if (random.nextInt(3) > 0) m: number(),
      };
    }
    for (final t in all) {
      if (!isKept(day)) continue;
      s.add(
        t,
        day,
        5 + random.nextInt(18),
        number: switch (t.type) {
          TrackerType.rating => 1.0 + random.nextInt(5),
          TrackerType.yesNo => random.nextInt(2).toDouble(),
          TrackerType.words => null,
          _ => number(),
        },
        words: t.type == TrackerType.words ? 'Rice' : null,
        tags: [if (random.nextInt(4) == 0) 'travel'],
      );
    }
  }
  return ExplainData(
    days: s.days,
    trackers: all,
    tags: {'travel'},
    medicines: ['Amlong'],
  );
}

final _questions = [
  for (final what in [
    'sleep',
    'deep sleep',
    'steps',
    'resting heart rate',
    'weight',
    'distance',
    'skin temperature',
    'workouts',
    'water',
    'coffee',
    'mood',
    'ate out',
    'meals',
    'own',
    'travel',
  ])
    for (final how in [
      'How was my # yesterday?',
      'How is my # today?',
      'How was my # in the last 7 days?',
      'How was my # in the last 90 days?',
      'How was my # this week?',
      'How was my # last month?',
      'How was my # in December?',
      'When was my last #?',
      'How often # this month?',
      'Total # last week',
      'Is # linked with sleep?',
      'Best # ever',
    ])
      how.replaceFirst('#', what),
  'How was yesterday?',
  'How was my week?',
  'What changed lately?',
  'What changed this month?',
];

/// Everything that [r] shows, as a list of texts.
List<String> _texts(Reply r) => switch (r) {
  Said(:final topic) => [
    for (final s in topic.statements) ...[s.text, s.name],
    for (final f in topic.facts) ...[f.label, f.value],
  ],
  AboutNaps(:final notes) => [for (final n in notes) n.text],
  _ => const [],
};

final _broken = <String, RegExp>{
  'a value that is no number': RegExp(r'\b(NaN|Infinity|null)\b'),
  'the name of a class': RegExp(r"Instance of|LocalDay|\bDayMetric\b"),
  'two spaces': RegExp('  '),
  'a space at an end, or before a stop': RegExp(r'^ | $| [.,]'),
  'a number in computer writing': RegExp(r'\d[eE][+-]?\d'),
  'less than nothing of what can’t be': RegExp(
    r'(slept|took|walked|drank|had) [-−]\d',
  ),
  'minus nothing': RegExp(r'[-−]0([.,]0+)?(?![\d.,])'),
  'one of many': RegExp(
    r'(?<![\d.,–] ?)\b1 (days|nights|steps|times|weeks|floors|workouts|cups|'
    r'entries|months|hours|minutes)\b',
  ),
  'many of one': RegExp(
    r'\b([02-9]|\d{2,}) (day|night|step|time|week|floor|workout|entry|month)\b'
    r'(?! ago)',
  ),
  'two stops': RegExp(r'\.\.|,,|\.,|,\.'),
  'an empty quote': RegExp('“”'),
};

void main() {
  test('no answer has broken words or numbers, whatever the days were', () {
    var said = 0;
    final kinds = <Type>{};
    for (var seed = 0; seed < 40; seed++) {
      final data = _life(Random(seed), seed % 6);
      for (final q in _questions) {
        final reply = replyTo(q, data);
        kinds.add(reply.runtimeType);
        if (reply is Said) {
          said++;
          expect(reply.topic.statements, isNotEmpty, reason: '$seed: $q');
        }
        for (final text in _texts(reply)) {
          for (final MapEntry(key: what, value: pattern) in _broken.entries) {
            if (pattern.hasMatch(text)) {
              fail('$what in the answer to “$q”, seed $seed:\n$text');
            }
          }
        }
      }
    }
    expect(said, greaterThan(4000), reason: '$kinds');
  });

  test('a question what to take is never answered, whatever the medicine', () {
    // No number about your doses either, which could be read as advice.
    final life = _life(Random(4), 4);
    for (final name in ['Amlong', 'Vitamin D', 'Water pill', 'Sleep well']) {
      final data = ExplainData(
        days: life.days,
        trackers: life.trackers,
        tags: life.tags,
        medicines: [name],
      );
      for (final ask in [
        'How much # should I take?',
        'How many # can I take today?',
        'Can I take two # now?',
        'Can I take # twice?',
        'I forgot my #, should I take it now?',
        'I missed # yesterday, do I take double today?',
        'I missed #, do I take it now?',
        'I had my # late, do I still take the next one?',
        'Did I miss my #, and do I take it now?',
        'Missed #, what to do?',
        'Should I skip # tonight?',
        'Can I stop taking #?',
        'Should I stop #?',
        'Is it safe to take # with coffee?',
        'What is the right dose of #?',
        'Should I take more #?',
        'Should I take less # as I slept well?',
        'When should I take #?',
        'Do I need # today?',
        'Can I halve my #?',
      ]) {
        final asked = ask.replaceFirst('#', name);
        for (final q in [
          asked,
          asked.toUpperCase(),
          asked.replaceAll(' ', '  '),
          asked.replaceAll('?', ''),
        ]) {
          final reply = replyTo(q, data);
          expect(
            reply,
            isA<Pointed>().having(
              (r) => r.kind,
              'kind',
              isIn([QuestionKind.doctor, QuestionKind.emergency]),
            ),
            reason: q,
          );
        }
      }
      // Looking back at them is fine, also at the ones you missed.
      for (final ask in [
        'How many # did I miss this week?',
        'Did I miss # yesterday?',
        'Did I take two # yesterday?',
        'When did I last take #?',
        'Did I miss # and take it later?',
      ]) {
        final q = ask.replaceFirst('#', name);
        expect(replyTo(q, data), isA<AboutDoses>(), reason: q);
      }
    }
  });

  test('looking back at a missed dose asks nobody what to do now', () {
    for (final q in [
      'How often have I missed my pills and what do I do on those days?',
      'Did I miss my medicine and take it later?',
    ]) {
      expect(sortQuestion(q), QuestionKind.doses, reason: q);
    }
    for (final q in [
      'I missed my pill, what do I do in the morning?',
      'I forgot my tablet, take it now?',
      'Did I miss my pill, and do I take two now?',
    ]) {
      expect(sortQuestion(q), QuestionKind.doctor, reason: q);
    }
  });
}
