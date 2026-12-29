/// Lower case, straight apostrophes, and one space instead of punctuation.
String plainWords(String text) => text
    .toLowerCase()
    .replaceAll(RegExp('[’‘`´]'), "'")
    .replaceAll(RegExp(r"[^\p{L}\p{M}\p{N}']+", unicode: true), ' ')
    .trim();

// Words about health, in English only -----------------------------------------

/// Things you take. The endings catch most drug names that aren't listed.
const medicineWords =
    r"\b(medicines?|medications?|meds?|tablets?|pills?|doses?|dosages?|drugs?|"
    r"capsules?|inhalers?|injections?|insulin|syrup|ointment|"
    r'antibiotics?|antihistamines?|antacids?|antidepressants?|laxatives?|'
    r'painkillers?|pain ?relief|steroids?|contracepti\w+|vaccin\w+|'
    r'supplements?|vitamins?|multivitamins?|b12|omega ?3|iron|zinc|calcium|'
    r'magnesium|creatine|ashwagandha|melatonin|probiotics?|treatments?|'
    r'therapy|chemo\w*|'
    r'paracetamol|acetaminophen|tylenol|panadol|crocin|dolo|calpol|combiflam|'
    r'aspirin|disprin|advil|nurofen|brufen|codeine|tramadol|morphine|opioids?|'
    r'lithium|levothyroxine|thyroxine|ozempic|wegovy|mounjaro|prozac|zoloft|'
    r'xanax|valium|ritalin|adderall|viagra|warfarin|benadryl|zyrtec|'
    r'(beta|calcium channel) blockers?|ssris?|'
    r'\w{3,}(cillin|mycin|cycline|floxacin|conazole|prazole|tidine|sartan|olol|'
    r'statins?|dipine|azepine|azepam|azolam|triptan|profen|fenac|oxetine|'
    r'traline|alopram|glutide|gliptin|gliflozin|formin|codone|caine|solone|'
    r'sone|parin|xaban|lukast|tadine|tirizine|gabalin|bapentin|apine|idone)|'
    r'\w{3,}statins?|(lisino|rami|enala|perindo|capto)pril)\b';

/// Being ill, or signs of it.
const illnessWords =
    r"\b(((head|back|stomach|tooth|ear|belly|tummy|muscle) ?)?aches?|migraines?|aching|achy|pains?|painful|sore\w*|"
    r'(?<!\b(sleep|mood|hrv|heart rate) (?=hurt by\b))'
    r'hurts?(?! ((my|the) )?((deep|rem|light|resting) )?(sleep|mood|hrv|steps|'
    r'numbers|score|heart rate)\b)|'
    r'hurting|cramps?|dizz\w+|light ?headed\w*|faint\w*|giddy|vertigo|'
    r'numb(ness)?|tingl\w+|nause\w+|vomit\w*|throwing up|diarrh\w+|constipat\w+|'
    r'fever\w*|chills|cough\w*|sneez\w+|wheez\w+|rash(es)?|itch\w*|hives|'
    r'swelling|swollen|bleed\w*|palpitations?|seizures?|breathless\w*|'
    r'short(ness)? of breath|chest (pain|tight\w*|pressure)|panic attacks?|'
    r'(stomach|tummy|gut|bowel|skin|heart|back|health|breathing) '
    r'(problems?|issues?|trouble)|upset stomach|panic|'
    r'symptoms?|sick\w*|ill|illness\w*|unwell|disease\w*|disorders?|'
    r'infect\w+|inflam\w+|virus\w*|flu|influenza|covid|corona(virus)?|'
    r'pneumonia|bronchitis|asthma\w*|tonsil\w+|sinus\w*|malaria|dengue|typhoid|'
    r'allerg\w+|diabet\w+|an(a)?emi[ac]|apn(o)?ea|insomnia\w*|narcolep\w+|'
    r'depress\w+|anxiety|anxious|bipolar|adhd|autis\w+|ptsd|ocd|'
    r'heart ?burn|bloat\w*|acne|eczema|(hot )?flush\w*|spotting|menstrua\w*|'
    r'periods|my period|miscarr\w+|tremor\w*|stiff\w*|burp\w*|snor(e|ed|es|ing)|'
    r'loose motions?|hair loss|(low|depressed) mood|migrane|'
    r'arrhythmia|afib|fibrillation|tachycardia|bradycardia|hypert\w+|'
    r'hypot\w+|hypogly\w+|hypergly\w+|cholesterol|blood (pressure|sugar)|'
    r'strokes?|cancer\w*|tumou?rs?|thyroid|kidney|liver|ulcers?|arthritis|'
    r'gout|epilep\w+|injur\w+|pregnan\w+|reflux|acidity|ibs|pcos|hernia|'
    r'blurr(y|ed) (vision|eyes?|sight)|double vision|seeing double|asthma|'
    r'poison\w*|overdos\w*|(floor|toilet|drain|oven|bathroom) cleaner|bleach|'
    r'kerosene|pesticide|hyperventilat\w+|unconscious\w*|collaps\w+|wounds?|'
    r'epi ?pen|blackouts?(?! (curtain|blind|shade)s?\b)|convulsions?|'
    r'suffocat\w+|chok(ed|es|ing)|'
    r"colds?(?! (week|day|night|drink|water|shower|plunge|bath|brew|coffee|"
    r'weather|room)s?\b))\b';

final _health = RegExp('$medicineWords|$illnessWords', unicode: true);

/// Whether [text] is about a symptom, an illness or a medicine. The AI isn't
/// asked about these.
///
/// "Healthy lunch" and "Bad night" are fine.
bool isAboutHealth(String text) => _health.hasMatch(plainWords(text));

/// [plain] with one typing slip put right in the words for what Everybit
/// measures: "wieght" is "weight". Only ever used to find out which number is
/// meant, after the rules for emergencies, doctors and medicine have seen the
/// question as it was typed.
String withoutSlips(String plain) => plain
    .split(' ')
    .map(
      (w) => _noSlips.contains(w)
          ? w
          : _measured.firstWhere((m) => sameWord(w, m), orElse: () => w),
    )
    .join(' ');

const _measured = [
  'weight', 'sleep', 'steps', 'heart', 'pulse', 'calories', 'exercise', //
  'workout', 'breathing', 'distance', 'floors', 'variability', 'resting',
];

/// Real words that are one letter away from those.
const _noSlips = {
  'height', 'eight', 'weights', 'weighs', 'freight', 'sheep', 'steep', //
  'sleek', 'sleet', 'sleeps', 'sleepy', 'bleep', 'step', 'stops', 'steeps',
  'stews', 'stems', 'heard', 'hears', 'hearts', 'hearty', 'hearth', 'hear',
  'heat', 'heats', 'earth', 'pulses', 'purse', 'impulse', 'exercises',
  'exercised', 'exorcise', 'workouts', 'breaching', 'breathings', 'distances',
  'distanced', 'floor', 'flours', 'flood', 'floods', 'flows', 'testing',
  'nesting', 'jesting', 'vesting', 'besting', 'wresting', 'restring',
};

// Your own names ---------------------------------------------------------------

/// All the ways to say that you ate out.
final eatingOut = RegExp(
  r'\b(outside (food|meals?)|(food|meals?) from outside|'
  r"((?<=^|\b(you|not|did|i|to|we|don't|didn't) )eat|ate|eats|eating|eaten)( \w+)? "
  r'out(side)?( food)?|restaurants?|take ?aways?|takeouts?|dined out|'
  r'dining out)\b',
);

/// Different words for the same thing, so that "after outside food" finds a
/// tracker called "Ate out".
final _sameThing = [
  (eatingOut, 'eatout'),
  (RegExp(r'\b(ate|eats|eating|eaten)\b'), 'eat'),
  (RegExp(r'\b(drank|drinks|drinking|drunk)\b'), 'drink'),
  (RegExp(r'\b(alcoholic|booze)\b'), 'alcohol'),
];

/// Too common to tell which tracker is meant.
const _weak = {
  'the', 'and', 'after', 'before', 'with', 'without', 'not', 'for', 'had', //
  'have', 'did', 'any', 'day', 'days', 'time', 'eat', 'drink', 'more', 'less',
  'too', 'much', 'took', 'take', 'good', 'bad', 'late', 'early', 'yes', 'last',
  'week', 'night', 'sleep', 'from', 'out', 'new', 'how', 'was', 'were', 'you',
  'this', 'that', 'what', 'does', 'change', 'changed', 'morning', 'evening',
  'noon', 'daily', 'mg', 'mcg', 'ml', 'iu', 'one', 'two', 'half', 'my', 'in',
  'on', 'of', 'to', 'at', 'or', 'an', 'no', 'per', 'number', 'numbers',
  // Blood sugar is no answer about blood pressure, nor pulse about breathing.
  'blood', 'rate',
};

/// Too common to be a slip in a short name: "was" isn't "gas".
bool isCommonWord(String w) =>
    _weak.contains(w) ||
    const {
      'is', 'are', 'am', 'be', 'been', 'can', 'could', 'do', 'a', 'i', 'me', //
      'it', 'its', 'so', 'as', 'if', 'has', 'which', 'when', 'why', 'who',
      'all', 'about', 'but', 'by', 'we', 'our', 'your', 'lately', 'going',
    }.contains(w);

///
/// Single letters say nothing, so they are only there with [letters].
Set<String> nameWords(String name, {bool letters = false}) {
  var text = plainWords(name);
  for (final (words, one) in _sameThing) {
    text = text.replaceAll(words, one);
  }
  return {
    for (final w in text.split(' '))
      if (letters && w.isNotEmpty || w.length > 1)
        // "Headaches" is "headache", but "lunches" is "lunch".
        w.endsWith('aches')
            ? w.substring(0, w.length - 1)
            : w.length > 4 && RegExp(r'(ch|sh|x|ss)es$').hasMatch(w)
            ? w.substring(0, w.length - 2)
            : w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
            ? w.substring(0, w.length - 1)
            : w,
  };
}

/// The words of [name] that say which one it is. Empty for "Late drink".
Set<String> tellingWords(String name) => {
  for (final w in nameWords(name))
    if (!_weak.contains(w) && !RegExp(r'^\d+$').hasMatch(w)) w,
};

/// How well [question] names a tracker or tag called [name]: 0 for not at all,
/// 1 when every word is there.
double howMuchNamed(String question, String name) {
  final strong = tellingWords(name);
  // A tracker called "Late drink" or "X" can only be found by its whole name.
  if (strong.isEmpty) {
    final all = nameWords(name, letters: true);
    // "A" is in nearly every question, and so are numbers such as "5".
    return !all.every(RegExp(r'^[ai\d]$').hasMatch) &&
            nameWords(question, letters: true).containsAll(all)
        ? 1
        : 0;
  }
  final asked = nameWords(question);
  return strong.where((w) => asked.any((a) => isFormOf(a, w))).length /
      strong.length;
}

/// Whether [a] and [b] are forms of one word: "smoking" and "smoke", "cried"
/// and "cry", "argument" and "argue".
///
/// Not when that word is a common one. "Sleeping pill" isn't meant by "How did
/// I sleep?", nor "Wedding" by "steps on wed".
bool isFormOf(String a, String b) =>
    a == b ||
    _bases(a)
        .intersection(_bases(b))
        .any((w) => !isCommonWord(w) && !_shortDays.contains(w));

const _shortDays = {'mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'};

/// [word], and what it may be made from.
Set<String> _bases(String word) => {
  word,
  // Also "crie", which is what [nameWords] leaves of "cries".
  if (RegExp(r'^(.{2,})ie[sd]?$').firstMatch(word) case final m?) '${m[1]}y',
  if (RegExp(r'^(.{3,})(ing|ed)$|^(.{4,})(ion|ment)$').firstMatch(word)
      case final m?)
    if (m[1] ?? m[3]! case final root) ...{
      root,
      '${root}e',
      if (root.length > 3 && root[root.length - 1] == root[root.length - 2])
        root.substring(0, root.length - 1),
    },
};

/// [question] without the words that name one of [names], so that the rest can
/// be checked by itself: "paracetamol for headache" is about a medicine, also
/// when you keep a tracker called Headache.
String withoutNames(String question, Iterable<String> names) {
  var q = plainWords(question);
  for (final name in names) {
    if (howMuchNamed(q, name) == 0) continue;
    q = ' $q '.replaceAll(' ${plainWords(name)} ', ' , ').trim();
    final telling = tellingWords(name);
    q = [
      for (final word in q.split(' '))
        nameWords(word).any((w) => telling.any((t) => isFormOf(w, t)))
            ? ','
            : word,
    ].join(' ');
  }
  return q;
}

/// Puts "medicine" where [q] has the name of one of yours, so that the same
/// rules work for all of them. With [slips], a name may have a typing mistake.
/// "Iron press" in [besides] is a tracker, also when you take iron tablets.
String withMedicines(
  String q,
  Iterable<String> medicines, {
  bool slips = false,
  Iterable<String> besides = const [],
}) {
  for (final name in medicines) {
    final whole = plainWords(name);
    if (whole.isEmpty) continue;
    q = ' $q '.replaceAll(' $whole ', ' medicine ').trim();
    // "Water pill" is not meant by "How much water?".
    final own = {
      for (final n in besides)
        if (' $q '.contains(' ${plainWords(n)} ') &&
            !nameWords(name).containsAll(nameWords(n)))
          ...nameWords(n),
    };
    final telling = tellingWords(name)
        .where((w) => !_everyday.hasMatch(w) && !own.contains(w));
    q = [
      for (final word in q.split(' '))
        telling.any(
              (w) =>
                  nameWords(word).contains(w) ||
                  slips && !_notSlips.contains(word) && sameWord(word, w),
            )
            ? 'medicine'
            : word,
    ].join(' ');
  }
  return q;
}

/// Ordinary words that look like a slip in the name of a common medicine, such
/// as Amlong, Creatine, Concerta, Lyrica, Abilify or Aleve.
const _notSlips = {
  'along', 'among', 'creating', 'creative', 'creator', 'concert', 'concerts', //
  'lyric', 'lyrics', 'ability', 'alive', 'singular',
};

final _everyday = RegExp(
  r'^(water|coffee|tea|milk|juice|meals?|food|mood|sleep|heart|blood|weight|'
  r'fat|skin|body|energy|walk|step|breath|pulse|stomach|eye|hair|pain|fish|'
  r'oil|green|red|white|blue|small|big|plus|forte|extra|max)$',
);

/// Whether [a] and [b] are the same word, give or take one slip: a letter
/// missing, added, wrong or swapped with the next. Words shorter than
/// [shortest] must be equal, as they are too alike.
bool sameWord(String a, String b, {int shortest = 5}) {
  if (a == b) return true;
  if (b.length < shortest || (a.length - b.length).abs() > 1) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  String rest(String s, int from) => from < s.length ? s.substring(from) : '';
  return rest(a, i) == rest(b, i + 1) ||
      rest(a, i + 1) == rest(b, i) ||
      rest(a, i + 1) == rest(b, i + 1) ||
      i + 1 < a.length &&
          i + 1 < b.length &&
          a[i] == b[i + 1] &&
          a[i + 1] == b[i] &&
          rest(a, i + 2) == rest(b, i + 2);
}
