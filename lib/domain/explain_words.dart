/// Lower case, straight apostrophes, and one space instead of punctuation.
String plainWords(String text) => text
    .toLowerCase()
    .replaceAll(RegExp('[’‘`´]'), "'")
    .replaceAll(RegExp(r"[^\p{L}\p{N}']+", unicode: true), ' ')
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
    r'hurts?|hurting|cramps?|dizz\w+|light ?headed\w*|faint\w*|giddy|vertigo|'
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
    r'arrhythmia|afib|fibrillation|tachycardia|bradycardia|hypert\w+|'
    r'hypot\w+|hypogly\w+|hypergly\w+|cholesterol|blood (pressure|sugar)|'
    r'strokes?|cancer\w*|tumou?rs?|thyroid|kidney|liver|ulcers?|arthritis|'
    r'gout|epilep\w+|injur\w+|pregnan\w+|reflux|acidity|ibs|pcos|hernia|'
    r"colds?(?! (week|day|night|drink|water|shower|plunge|bath|brew|coffee|"
    r'weather|room)s?\b))\b';

final _health = RegExp('$medicineWords|$illnessWords', unicode: true);

/// Whether [text] is about a symptom, an illness or a medicine. The AI gets
/// nothing to do with these, whether it is a question, a note or the name of
/// one of your trackers.
///
/// "Healthy lunch" and "Bad night" are fine. When in doubt this says yes, as
/// the plain numbers show either way.
bool isAboutHealth(String text) => _health.hasMatch(plainWords(text));

// Your own names ---------------------------------------------------------------

/// All the ways to say that you ate out.
final eatingOut = RegExp(
  r'\b(outside (food|meals?)|(food|meals?) from outside|'
  r'((?<=\b(you|not|did|i|to|we) )eat|ate|eats|eating|eaten)( \w+)? '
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
  'this', 'that', 'what', 'does', 'change', 'changed',
};

Set<String> nameWords(String name) {
  var text = plainWords(name);
  for (final (words, one) in _sameThing) {
    text = text.replaceAll(words, one);
  }
  return {
    for (final w in text.split(' '))
      if (w.length > 1)
        w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
            ? w.substring(0, w.length - 1)
            : w,
  };
}

/// How well [question] names a tracker or tag called [name]: 0 for not at all,
/// 1 when every word is there.
double howMuchNamed(String question, String name) {
  final all = nameWords(name);
  final strong = {
    for (final w in all)
      if (!_weak.contains(w) && !RegExp(r'^\d+$').hasMatch(w)) w,
  };
  final asked = nameWords(question);
  // A tracker called "Late drink" can only be found by its whole name.
  if (strong.isEmpty) {
    return all.isNotEmpty && asked.containsAll(all) ? 1 : 0;
  }
  return strong.where(asked.contains).length / strong.length;
}
