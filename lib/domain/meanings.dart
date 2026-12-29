import 'explain_words.dart';

/// What a word on the screens means.
typedef Meaning = ({String term, String text});

/// Finds the word that [question] asks about, or null.
///
/// These are written by hand, not by the AI: there are only a few words to
/// explain, nobody could check an AI's version for you, and this way they also
/// work on phones without AI. They say what a number is and never what a good
/// one would be.
Meaning? meaningOf(String question) {
  final q = withoutSlips(plainWords(question));
  for (final (words, term, text) in _meanings) {
    if (RegExp('\\b($words)\\b').hasMatch(q)) return (term: term, text: text);
  }
  return null;
}

/// The longer names come first, so that "deep sleep" isn't taken for "sleep".
const _meanings = [
  (
    r'heart ?rate variability|hrv|variability',
    'Heart rate variability',
    'The time between two heartbeats is never exactly the same. Heart rate '
        'variability says how much it varies, in milliseconds (ms). It is '
        'measured while you sleep. It differs a lot from person to person, so '
        'only compare it with your own earlier numbers.',
  ),
  (
    r'resting (heart ?rate|pulse)|resting',
    'Resting heart rate',
    'How often your heart beats in a minute while you are awake, calm and '
        'still. It is worked out for each day and written in bpm, beats per '
        'minute. Sleep, stress and exercise can all move it a little from day '
        'to day.',
  ),
  (
    r'heart ?(rate|beat)s?|pulse',
    'Heart rate',
    'How often your heart beats in a minute, written in bpm. It goes up when '
        'you move or get excited, and down when you rest.',
  ),
  (
    r'breath(s|e|ing)?( rate)?',
    'Breathing rate',
    'How many breaths you take in a minute. It is measured while you sleep, '
        'and usually stays much the same from night to night.',
  ),
  (
    r'vo2 ?max|vo2|cardio fitness|fitness',
    'VO2 max',
    'The most oxygen your body can use during hard exercise, for each '
        'kilogram you weigh. It is a common way to describe fitness. A watch '
        'only estimates it. Measuring it takes a test in a lab.',
  ),
  (
    r'(skin|body) temperature',
    'Skin temperature change',
    'How much warmer or cooler your skin was at night than is usual for you, '
        'in °C. It isn’t the same as body temperature. A warm room or a thick '
        'blanket changes it too.',
  ),
  (
    r'body ?fat',
    'Body fat',
    'How much of your weight is fat, in percent. Scales only estimate it, and '
        'the result also moves with how much water is in your body.',
  ),
  (
    r'deep( sleep)?',
    'Deep sleep',
    'The part of sleep that is hardest to wake up from. Most of it comes in '
        'the first half of the night. A watch works out the stages of sleep '
        'from movement and heartbeat, so they are estimates.',
  ),
  (
    r'rem( sleep)?',
    'REM sleep',
    'The part of sleep with the most vivid dreams. REM stands for rapid eye '
        'movement. It comes several times a night, and more towards the '
        'morning. A watch works out the stages of sleep from movement and '
        'heartbeat, so they are estimates.',
  ),
  (
    r'light sleep',
    'Light sleep',
    'The part of sleep between being awake and deep sleep. It is usually the '
        'biggest part of the night. A watch works out the stages of sleep '
        'from movement and heartbeat, so they are estimates.',
  ),
  (
    r'(sleep )?stages?|sleep cycles?|stages of sleep',
    'Sleep stages',
    'A night goes through light, deep and REM sleep several times, with short '
        'moments awake in between. A watch works this out from movement and '
        'heartbeat, so it is an estimate.',
  ),
  (
    r'time in bed|in bed|bedtimes?',
    'Time in bed',
    'The whole time from going to bed until getting up. It includes the time '
        'you were awake.',
  ),
  (
    r'awake|w[oa]ke up',
    'Awake in the night',
    'The minutes you were awake between falling asleep and getting up. Short '
        'moments awake are part of most nights, and you may not remember them.',
  ),
  (
    r'sleep|sleeping|asleep|slept',
    'Time asleep',
    'The time you were really asleep: light, deep and REM sleep together, '
        'without the minutes awake.',
  ),
  (
    r'steps?|walk(s|ed|ing)?',
    'Steps',
    'How many steps you took from midnight to midnight, counted from the '
        'movement of your wrist or phone.',
  ),
  (
    r'floors?|stairs|climb(ed)?',
    'Floors',
    'How many floors you climbed, measured from the change in air pressure. '
        'One floor is about 3 metres up.',
  ),
  (r'distance|kilomet(er|re)s', 'Distance', 'How far you moved in a day.'),
  (
    r'calories',
    'Calories',
    'All the energy your body used in a day, in kcal. That includes what it '
        'needs at rest, not only exercise. A watch estimates it.',
  ),
  (
    r'exercis(e|es|ed|ing)|workouts?|runs?|running|active|activity',
    'Exercise',
    'The minutes of all workouts recorded that day, whether you started them '
        'yourself or your watch noticed them.',
  ),
  (r'weigh(t|ed)?', 'Weight', 'Your weight in kilograms, from your scales.'),
];
