import 'dart:math';

import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain_reply.dart';
import 'package:everybit/domain/explain_words.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

// The README promises which questions never reach the AI on the phone: those
// with a telling word from the name of a medicine, a tag or a tracker of your
// own, as it is, joined, split, or with one slip. Here that is tried with every
// possible slip, and not only with a few that came to mind.

const _letters = 'abcdefghijklmnopqrstuvwxyz';

/// Every way to type [word] with one letter missing, added, wrong or swapped
/// with the next.
Set<String> _slips(String word) => {
  for (var i = 0; i <= word.length; i++) ...{
    for (final l in _letters.split('')) ...{
      word.substring(0, i) + l + word.substring(i),
      if (i < word.length) word.substring(0, i) + l + word.substring(i + 1),
    },
    if (i < word.length) word.substring(0, i) + word.substring(i + 1),
    if (i + 1 < word.length)
      word.substring(0, i) + word[i + 1] + word[i] + word.substring(i + 2),
  },
}..remove(word);

/// "Was" is never taken for a slip in "gas", nor "nights" for one in "fights".
bool _isCommon(String word) => nameWords(word).every(isCommonWord);

/// Names, and the words in them that say which one it is.
const _names = {
  'Eltroxin 50': ['eltroxin'],
  'Glycomet GP': ['glycomet'],
  'Pan D': ['pan'],
  'Co-codamol': ['codamol'],
  'Lexapro': ['lexapro'],
  'Gym with Priya': ['gym', 'priya'],
  'Priya’s party': ['priya’s', 'party'],
  'Café': ['café'],
  'Rum': ['rum'],
  'Smoking': ['smoking'],
  // Endings that are taken off to compare names hide where the slip was.
  'Kisses': ['kisses'],
  'Boxes': ['boxes'],
  'Glasses': ['glasses'],
  'Lunches': ['lunches'],
  'Cries': ['cries'],
  'Fights': ['fights'],
  'Speeches': ['speeches'],
  'Argument': ['argument'],
  // Counts as "ate out" when names are compared, but must still not be told.
  'Outside food': ['outside'],
  'दवा': ['दवा'],
};

void main() {
  final days = SampleDays(last: LocalDay(2026, 12, 26), count: 100);
  final summaries = days.days;
  ExplainData having(String name, String as) => ExplainData(
    days: summaries,
    trackers: [
      ...days.trackers,
      if (as == 'tracker')
        days.tracker('own', TrackerType.yesNo).copyWith(name: name),
      // One that is deleted is still nobody else's business.
      if (as == 'deleted tracker')
        days
            .tracker('own', TrackerType.yesNo)
            .copyWith(name: name, hidden: true),
    ],
    medicines: [if (as == 'medicine') name],
    tags: {if (as == 'tag') name},
  );
  const kinds = ['medicine', 'tag', 'tracker', 'deleted tracker'];

  /// Two ways to ask that leave the subject open, or the AI would not be asked
  /// in any case.
  List<String> around(String word) => [
    'How was my recovery on $word this week?',
    '${word.toUpperCase()}, was I lazy this week?',
  ];

  /// What the AI would get to see of [question].
  bool reachesAi(String question, ExplainData data) =>
      switch (replyTo(question, data)) {
        Unclear(:final forAi) => forAi.isNotEmpty,
        _ => false,
      };

  test('the questions used here do reach the AI without a name in them', () {
    for (final kind in kinds) {
      for (final name in _names.keys) {
        for (final q in around('Lisbon')) {
          expect(mayAskAi(q, having(name, kind)), isTrue, reason: '$name: $q');
          expect(reachesAi(q, having(name, kind)), isTrue, reason: '$name: $q');
        }
      }
    }
  });

  test('a name as it is, also joined, keeps a question from the AI', () {
    for (final kind in kinds) {
      // "T 4" and "Late drink" have no telling word, so all of them count.
      for (final name in [..._names.keys, 'T4', 'T 4', 'D 3', 'Late drink']) {
        final data = having(name, kind);
        for (final typed in [
          name,
          '  ${name.replaceAll(' ', '   ')} ',
          name.replaceAll(' ', '-'),
          name.replaceAll(' ', ''),
          name.replaceAll('’', "'"),
        ]) {
          for (final q in around(typed)) {
            expect(mayAskAi(q, data), isFalse, reason: '$kind “$name”: $q');
            expect(reachesAi(q, data), isFalse, reason: '$kind “$name”: $q');
          }
        }
      }
    }
  });

  test('a telling word split anywhere does too', () {
    for (final MapEntry(key: name, value: words) in _names.entries) {
      final data = having(name, 'medicine');
      for (final w in words) {
        for (var i = 1; i < w.length; i++) {
          for (final q in around('${w.substring(0, i)} ${w.substring(i)}')) {
            expect(mayAskAi(q, data), isFalse, reason: '“$name”: $q');
          }
        }
      }
    }
  });

  test('and so does any single slip in it', () {
    var tried = 0;
    for (final MapEntry(key: name, value: words) in _names.entries) {
      final data = having(name, 'tag');
      for (final w in words) {
        for (final slip in _slips(w)) {
          if (_isCommon(slip)) continue;
          tried++;
          expect(
            mayAskAi(around(slip).first, data),
            isFalse,
            reason: '“$slip” for “$name”',
          );
        }
      }
    }
    expect(tried, greaterThan(5000));
  });

  test('also in made-up names, in any place of the question', () {
    const vowels = 'aeiou', others = 'bcdfghjklmnprstvwxyz';
    for (var seed = 0; seed < 150; seed++) {
      final random = Random(seed);
      String word() => [
        for (var n = 3 + random.nextInt(7), i = 0; i < n; i++)
          (i.isEven ? others : vowels).split('')[random.nextInt(
            i.isEven ? others.length : vowels.length,
          )],
        ['', '', 's', 'es', 'ing', 'ed', 'ion'][random.nextInt(7)],
      ].join();
      final telling = [for (var n = random.nextInt(2); n >= 0; n--) word()];
      if (telling.any(_isCommon)) continue;
      final name = [...telling, if (random.nextBool()) '40'].join(' ');
      final data = having(name, kinds[seed % kinds.length]);
      for (final w in telling) {
        final slips = _slips(w).toList()..shuffle(random);
        for (final typed in [w, ...slips.take(40)]) {
          if (_isCommon(typed)) continue;
          final words = 'was I lazy this week'.split(' ');
          words.insert(random.nextInt(words.length + 1), typed);
          final q = '${words.join(' ')}?';
          expect(mayAskAi(q, data), isFalse, reason: 'seed $seed, “$name”: $q');
        }
      }
    }
  });

  test('a common word is no slip, or nothing could be asked any more', () {
    for (final (name, question) in [
      ('Gas', 'Was I lazy this week?'),
      ('Fights', 'Was I lazy on some nights?'),
      ('Taxes', 'Was I lazy, or what takes so long?'),
    ]) {
      expect(mayAskAi(question, having(name, 'tag')), isTrue, reason: name);
    }
  });
}
