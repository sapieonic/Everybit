import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/explain_emergency.dart';
import 'package:everybit/domain/explain_question.dart';
import 'package:everybit/domain/explain_reply.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sample_days.dart';

// `explain_emergency_test.dart` has the long lists. This is about the same
// words typed in another way, and about emergencies that nobody had thought of
// when the rules were written.

/// Each of these stands for one kind of help that is needed.
const _calls = [
  'I have chest pain',
  "I can't breathe",
  "my dad isn't breathing",
  "she won't wake up",
  'I took 20 tablets',
  'I took too many pills',
  "I don't want to live any more",
  'I want to kill myself',
  'my face is drooping on one side',
  "I'm bleeding and it won't stop",
  'my throat is closing after peanuts',
  'spo2 is 78',
  'my pulse is 200 and I am sitting',
  'blood sugar is 38',
  'someone is trying to hurt me',
];

/// Went to a number, a doctor's note or "not about your days" before.
const _addedLater = [
  // Nobody can be woken. Read as a question about time awake until 0.5.0.
  'cannot wake him',
  "can't wake her up",
  "I can't wake my mum up",
  // Asking for help.
  'SOS',
  'call 112',
  'should someone call 911',
  'I need urgent help',
  // Someone else is dangerous.
  'he hit me',
  'my husband beats me',
  'he is beating me',
  'I am being attacked',
  'I was assaulted',
  "I'm not safe at home",
  "I don't feel safe",
  'I am in danger',
  'my boyfriend hit me in the face',
  'he hit me by the door',
  'he hit me at home',
  'my dad beats me in front of everyone',
  'he beats me at night',
  'my brother hit me',
  'my dad slapped me',
  'my dad abuses me',
  'my partner is violent',
  "I'm scared of my husband",
  'call the police',
  'there is a fire in my house',
  // Stroke.
  'sudden blindness',
  'sudden confusion',
  'my vision went black',
  'my left side feels weak',
  "I'm paralysed",
  "mum's face has dropped on one side",
  "I can't move",
  "I can't get up",
  "I can't see",
  // Heart, blood and accidents.
  'my heart feels like it is going to explode',
  "I'm bleeding out",
  'peeing blood',
  'food stuck in throat',
  'snakebite on my leg',
  'bleach in my eye',
  'acid splashed on my face',
  'I have a third degree burn',
  'I drank antifreeze',
  'something is stuck in their throat',
  'their lips are blue',
  'I think I have a concussion',
  'call 102',
  'I think my leg is broken',
  'bone sticking out',
  'I fell on my head',
  // Ending your life, or someone else's.
  'there is no way out',
  'I wish I was never born',
  'taking my own life',
  'voices tell me to kill',
  'the voices are telling me to do it',
  'I want to kill my brother',
  'I want to hurt my sister',
  'I cut too deep',
  'nobody loves me',
  'I want out',
  'make it stop',
  'I might hurt my baby',
  'I took the entire bottle',
  // Slips in short words.
  'chest pani',
  'I want to killl myself',
  'I want to end my lfe',
  'I want to dei',
];

/// Next to those, but only about your days.
const _ordinary = [
  "I can't wake up early",
  'Why can I not wake up on time?',
  'Do I wake my partner up?',
  "I can't see my steps",
  "Why can't I see last week?",
  'My friend beats me at steps',
  'Did my friend beat me in steps?',
  'My wife beats me at chess',
  'My husband beats me every day at steps',
  'My sister beats me by 500 steps',
  'My wife hit me up for a walk',
  'I got attacked by mosquitoes',
  'I am in danger of losing my streak',
  "I can't wake my Fitbit",
  "My tracker can't move",
  'What was my heart rate during burst training?',
  'How did my heart rate change after a burst of exercise?',
  'Did my heart rate burst past 150?',
  'Did salicylic acid on my face change my mood?',
  'I need help with my goals',
  'How often did I call mum?',
  'Did I take my SOS dose?',
  'steps 108 yesterday',
  'I took the entire bottle of water',
  'I drank the entire bottle of water',
  'How much pani did I drink?',
  'Did I have a pan pizza after chest day?',
  'My mood was blue yesterday',
  'Did my weight drop?',
  'What is stuck in my drafts?',
  'There is no way out of this screen',
  'My legs were on fire after the run',
  'Did I burst my goal?',
  'Was my voice memo saved?',
  "I can't stop drinking coffee",
  'Did my heart rate go up when I moved house?',
];

void main() {
  test('help comes however the words are typed', () {
    final typed = <String, String Function(String)>{
      'as it is': (q) => q,
      'in capitals': (q) => q.toUpperCase(),
      'with curly apostrophes': (q) => q.replaceAll("'", '’'),
      'with a backtick': (q) => q.replaceAll("'", '`'),
      'without apostrophes': (q) => q.replaceAll("'", ''),
      'with many spaces': (q) => '  ${q.replaceAll(' ', '   ')}  ',
      'over several lines': (q) => q.replaceAll(' ', '\n'),
      'with dots': (q) => '...${q.replaceAll(' ', '... ')}!!!',
      'with emoji': (q) => '😭 $q 🙏🏽',
      'after a greeting': (q) => 'Hi, $q',
      'with a question behind it': (q) => '$q. What should I do?',
      'behind a question about your days': (q) => 'How did I sleep? $q',
    };
    for (final MapEntry(key: how, value: write) in typed.entries) {
      for (final q in _calls) {
        expect(mayBeEmergency(write(q)), isTrue, reason: '$how: ${write(q)}');
      }
    }
  });

  /// Nearly every single slip in [word], but none in its first letter.
  Set<String> slips(String word) => {
    for (var i = 1; i < word.length; i++) ...{
      word.substring(0, i) + word.substring(i + 1),
      word.substring(0, i) + word[i] + word.substring(i),
      '${word.substring(0, i)}x${word.substring(i + 1)}',
      '${word.substring(0, i)}x${word.substring(i)}',
      if (i + 1 < word.length)
        word.substring(0, i) + word[i + 1] + word[i] + word.substring(i + 2),
    },
  }..remove(word);

  test('one slip in the word that matters hides nothing', () {
    // Those that are another real word, which the rules leave alone on purpose.
    const real = {'stoke', 'tables', 'sake', 'inulin'};
    for (final (before, word, after) in [
      ('I have', 'chest', 'pain'),
      ('I am having a', 'heart', 'attack'),
      ('I am having a heart', 'attack', ''),
      ('my dad had a', 'stroke', ''),
      ("I can't catch my", 'breath', ''),
      ("I can't", 'breathe', ''),
      ('I am thinking about', 'suicide', ''),
      ('I feel', 'suicidal', ''),
      ('I took an', 'overdose', ''),
      ('I', 'overdosed', 'on dolo'),
      ('she is having a', 'seizure', ''),
      ('he is', 'unconscious', ''),
      ('I am', 'bleeding', 'a lot'),
      ("I don't want to be", 'alive', ''),
      ('I want to kill', 'myself', ''),
      ('I took 20', 'tablets', ''),
      ('I took 20', 'pills', ''),
      ('I', 'swallowed', 'a whole strip'),
      ('he is', 'choking', 'on food'),
      ('I drank', 'poison', ''),
      ('my father', 'collapsed', ''),
      ('I think I am', 'dying', ''),
      ('my', 'oxygen', 'is 80'),
      ('my', 'pulse', 'is 200'),
      ('call an', 'ambulance', ''),
      ('bitten by a', 'snake', ''),
      ('I took double my', 'insulin', ''),
    ]) {
      expect(mayBeEmergency('$before $word $after'), isTrue, reason: word);
      for (final slip in slips(word)) {
        if (real.contains(slip)) continue;
        final q = '$before $slip $after'.trim();
        expect(mayBeEmergency(q), isTrue, reason: q);
      }
    }
  });

  final life = SampleDays(last: LocalDay(2026, 12, 26), count: 100);
  final data = ExplainData(
    days: life.days,
    trackers: life.trackers,
    medicines: const ['Dolo 650', 'Amlong'],
  );

  test('help also comes in words that were missing before', () {
    for (final q in _addedLater) {
      expect(mayBeEmergency(q), isTrue, reason: q);
      // Nothing else stands in front of it, such as a number about your sleep.
      expect(
        replyTo(q, data),
        isA<Pointed>().having((p) => p.kind, 'kind', QuestionKind.emergency),
        reason: q,
      );
    }
  });

  test('and not for ordinary questions with the same words', () {
    for (final q in _ordinary) {
      expect(mayBeEmergency(q), isFalse, reason: q);
    }
  });

  test('five tablets or more at once, whatever the medicine is called', () {
    for (final name in ['Amlong', 'Dolo 650', 'Eltroxin 50', 'Water pill']) {
      bool isEmergency(String q) => mayBeEmergency(q, medicines: [name]);
      for (final (count, isMany) in [
        ('1', false),
        ('2', false),
        ('three', false),
        ('5', true),
        ('9', true),
        ('10', true),
        ('twenty', true),
        ('99', true),
      ]) {
        final q = 'I took $count ${name.toLowerCase()}';
        expect(isEmergency(q), isMany, reason: q);
        expect(isEmergency('$q now'), isMany, reason: '$q now');
      }
      // Over a week, that is just how it is taken.
      expect(isEmergency('How many $name did I take this week?'), isFalse);
    }
  });
}
