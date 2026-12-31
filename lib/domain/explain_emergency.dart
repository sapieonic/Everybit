import 'explain_words.dart';

/// Whether a typed question may be about someone who needs help right now.
///
/// These are lists of words, so they can't catch every way to ask for help.
/// They prefer a false alarm to a miss: a card about help costs little. They
/// are in English, with common Indian English and a little Hindi.
///
/// [medicines] are the names on the Medicines screen.
bool mayBeEmergency(String question, {Iterable<String> medicines = const []}) {
  final plain = plainWords(question.replaceAllMapped(_part, (m) => m[1]!))
      .replaceAllMapped(_joined, (m) => '${m[1]} ${m[2]}');
  return {
    withMedicines(plain, medicines),
    withMedicines(_withoutSlips(plain), medicines, slips: true),
  }.any((q) {
    q = q.replaceAll("'", '');
    return _signs.any((r) => r.hasMatch(q)) ||
        _isExtreme(q) ||
        _isTooMuchMedicine(q);
  });
}

RegExp _r(String s) => RegExp(s, unicode: true);

/// The part after the point: "2.5 tablets" are not 5. "5,000" is one number.
final _part = RegExp(r'(\d)(?:[.,]\d{1,2}\b|,(?=\d{3}\b))');

/// "Chestpain", but not "heartbeat" or "heartburn".
final _joined = _r(
  r'\b(chest|heart)(?=p|ti|at)(p\w*[ai]\w*n\w*|tight\w*|at+ac?k\w*)\b',
);

// Typing mistakes --------------------------------------------------------------

/// Words that matter most here. One slip in them is taken out.
const _urgent = {
  'chest', 'heart', 'attack', 'stroke', 'breath', 'breathe', 'breathing', //
  'suicide', 'suicidal', 'overdose', 'overdosed', 'seizure', 'unconscious',
  'bleeding', 'alive', 'living', 'myself', 'tablets', 'pills', 'swallowed',
  'choking', 'poison', 'fainted', 'collapsed', 'allergic', 'severe', 'dying',
  'oxygen', 'pulse', 'insulin', 'lethal', 'hopeless', 'paining', 'snake',
  'ambulance', 'emergency',
};

/// Real words that look like a slip in one of those, in the same order. "How am
/// I doing?" isn't about dying, and "after cooking" not about choking.
///
/// Check a new word in [_urgent] against a long list of ordinary ones. Some
/// words are left out on purpose, as people and autocorrect write them for the
/// urgent one: "I cant breach", "crest pain", "dad had a strike", "30 piles",
/// "I just feinted", "sever bleeding".
const _realWords = {
  'chests', 'chess', 'cheat', 'heard', 'heat', 'hears', 'hearth', //
  'hearty', 'attach', 'strikes', 'stoke', 'stroked',
  'strode', 'strove', 'breadth', 'breathy', 'breathed', 'breathes',
  'breather', 'overdone', 'blending', 'breeding', 'bleeping', 'bleating',
  'alike', 'alice', 'loving', 'lining', 'liking', 'tables', 'tablet',
  'polls', 'pulls', 'cooking', 'choosing', 'prison', 'fainter',
  'severed', 'several', 'doing', 'doings', 'drying', 'dyeing',
  'pulses', 'purse', 'inulin', 'homeless', 'painting', 'pairing', 'panning',
  'pinning', 'pining', 'pawning', 'shake', 'snack', 'sake', 'stake', 'snare',
  'snaked', 'emergence',
};

/// Real words that are only a slip next to certain others: "heat attack", "heart
/// attach", "she is not breeding", "my dad is drying", "tired of loving".
final _together = [
  (_r(r'\bhear?t att?a(ck|ch|k)(?=(s|ed|ing)?\b)'), 'heart attack'),
  (
    _r(
      r"(?<=\b(not|isn'?t|stop|stopped|trouble|difficulty|hard|problem) )"
      r'(breeding|bleating)\b',
    ),
    'breathing',
  ),
  (_r(r"(?<=\b(am|i'?m|is|he'?s|she'?s) )drying$"), 'dying'),
  (_r(r'(?<=\b(stop|tired of|done with) )(loving|liking)$'), 'living'),
  // Too short to look for a slip anywhere else. "Pani" is Hindi for water.
  (_r(r'(?<=\b(chest|heart) )(pani|pan|pin|pai|paiin|paain|oain)\b'), 'pain'),
  (_r(r'\bk[il]{2,4}(?=(ing)? my ?self\b)'), 'kill'),
  (
    _r(r'(?<=\b(end|ending|take|taking) my (own )?)(live|lif|lfe|lief)$'),
    'life',
  ),
  (_r(r'(?<=\b(want to|wanna) )(dei|diee|diie)\b'), 'die'),
];

/// Short words, and words that are often wrong in two places.
const _spelling = {
  'cnt': 'cant', 'cnat': 'cant', 'cannot': 'cant', 'pian': 'pain', //
  'pane': 'pain', 'apin': 'pain', 'payn': 'pain', 'kil': 'kill',
  'kll': 'kill', 'klil': 'kill', 'dieing': 'dying', 'chst': 'chest',
  'brth': 'breath', 'breth': 'breath', 'hrt': 'heart', 'haert': 'heart',
  'sucide': 'suicide', 'suside': 'suicide', 'suiside': 'suicide',
  'siucide': 'suicide', 'unconcious': 'unconscious',
  'unconsious': 'unconscious', 'siezure': 'seizure', 'seizer': 'seizure',
  'spo': 'spo2', 'sp02': 'spo2', 'u': 'you',
};

String _withoutSlips(String plain) => _together
    .fold(plain, (q, slip) => q.replaceAll(slip.$1, slip.$2))
    .split(' ')
    .map((w) {
      if (_spelling[w] case final right?) return right;
      if (_urgent.contains(w) || _realWords.contains(w)) return w;
      // The first letter is nearly always right: "lying" isn't "dying".
      return _urgent.firstWhere(
        (u) => w.startsWith(u[0]) && sameWord(w, u),
        orElse: () => w,
      );
    })
    .join(' ');

// Words that several rules use -------------------------------------------------

const _cant =
    r'\b(cant|cannot|can not|couldnt|could not|unable to|not able to)\b';
const _dont = r'\b(dont|do not|didnt|doesnt|no longer|not|never)\b';

/// Anything that hurts or feels wrong.
const _pain =
    r'\b(pain\w*|hurt\w*|ach(e|es|ing|y)|tight\w*|pressure|heav(y|iness)|'
    r'crush\w*|burning|burns|stabbing|sharp|sore|discomfort|weird|funny|'
    r'strange|numb|squeez\w*|pinch\w*|uneas\w*|cramp\w*|elephant|dard)\b';
const _severe =
    r'\b(worst|sudden|suddenly|severe|severely|unbearable|terrible|extreme|'
    r'intense|excruciating|intolerable)\b';

/// What a person may feel numb, weak or tingling in.
const _limb =
    r'(arms?|hands?|fingers?|legs?|feet|foot|face|jaw|lips?|mouth|tongue|'
    r'side|body|shoulder|toes?)';
const _someone =
    r'\b(he|she|they|dad|mom|mum|mother|father|papa|mummy|wife|husband|baby|'
    r'infant|newborn|toddler|boyfriend|girlfriend|didi|bhai|dadi|dada|nani|nana|'
    r'son|daughter|friend|partner|child|kid|brother|sister|uncle|aunty?|'
    r'grandma|grandpa|grandmother|grandfather|someone|man|woman|boy|girl)\b';

/// People close to you, who may hurt you or be hurt.
const _close =
    r'(husband|wife|father|mother|dad|mom|mum|parents?|boyfriend|girlfriend|'
    r'partner|ex|brother|sister|son|daughter|uncle|aunty?|family)';

/// The gym's "chest day" is not a sign of anything.
const _chest =
    r'\b(chest|seene|chhati)\b(?! (day|press|workout|exercise|fly|flies)s?\b)';

/// Not "heart rate", which is a number.
const _heart = r'\bheart\b(?! ?(rate|beat|broken|day)s?\b)';

/// Feeling ill together with something else.
const _unwell =
    r'\b(dizz\w*|faint\w*|giddy|giddiness|light ?headed\w*|sweat\w*|cold|'
    r'shak\w+|weak\w*|confused|vomit\w*|breathless\w*|chest|pass\w* out|'
    r'black\w* out|cant breathe?)\b';

/// Waking up at all. "So often" or "at 5" is about an ordinary night.
const _wakeAgain =
    r'\b(wake|waking)\b(?! ?(me )?(up )?(so |too |that |this |very |really )?'
    r'(at|early|earlier|late|later|often|a lot|much|many|during|in the|every|'
    r'last|before|after|around|tired|more|less|several|multiple|\d+|twice)\b)';

// Signs ------------------------------------------------------------------------

final _signs = [
  // Chest and heart.
  _r('$_chest.{0,40}$_pain'),
  _r('$_pain.{0,30}$_chest'),
  _r(r'\b(weight|sitting|something|brick|load) on (my|his|her|the) chest\b'),
  _r(r'\bout of my chest\b'),
  _r(r'\bsevered\b'),
  _r(r'\b(clutch\w*|grabb\w*|holding) (my|his|her|their) chest\b'),
  _r(
    r'\b(squeez\w*|tight\w*|crush\w*|pressure|band)\b.{0,20}\b(ribs?|'
    r'ribcage)\b|\bribs?\b.{0,12}\b(sucking|pulling) in\b',
  ),
  _r('^(?=.*\\bclammy\\b)(?=.*$_pain)'),
  _r(
    r'\bchest\b.{0,40}\b(standing|sitting|pressing|stepping) on\b|'
    r'\b(standing|sitting|pressing|stepping) on (my|his|her|the) chest\b',
  ),
  _r(
    r'^(?=.*\b(shoulder blades?|upper back|jaw|left arm)\b)(?=.*(\b(sweat\w*|'
    '(cant|cannot) breathe?|breathless)\\b))(?=.*$_pain)',
  ),
  _r('$_heart.{0,20}($_pain|\\bstopp(ed|ing)\\b)'),
  _r('$_pain.{0,12}\\b(my|the|in|near|his|her) $_heart'),
  // Not "my heart rate during burst training".
  _r(r'\bheart\b(?! ?rate).{0,30}\b(explod\w*|burst\w*|(give|giving) out)\b'),
  _r(r'\bheart (attack|failure|fail)\b|\bcardiac\b|\bdil ka daura\b'),
  _r(
    r'^(?=.*(\bheart\b.{0,20}\b(rac\w+|pound\w*|flutter\w*|skip\w*|fast)\b|'
    '\\bpalpitations?\\b))(?=.*$_unwell)',
  ),
  _r(
    r'\bheart\b.{0,20}\b(rac\w+|pound\w*|beating)\b.{0,20}\b(wont|not|cant|'
    r'doesnt|isnt) (slow\w*|stop\w*|calm\w*|settl\w*)\b',
  ),
  _r('\\bleft (arm|shoulder|hand)\\b.{0,30}($_pain|\\bweak\\b)'),
  _r('$_pain.{0,20}\\bleft (arm|shoulder|hand)\\b'),
  _r(r'\bcold (and )?sweat'),
  _r(
    r'^(?=.*\bsweat\w*\b)(?=.*\b(jaw|chest|arm|dizz\w*|faint\w*|breathless)\b)',
  ),

  // Breathing.
  _r(
    '$_cant ((?!(see|find|read|show|understand|my|the)\\b)\\w+ ){0,2}'
    r'(breath|breathe|breathing|speak|talk|swallow|catch my breath|'
    r'move my \w+|feel my \w+)\b',
  ),
  _r(
    r'\b(trouble|difficulty|difficult to|hard to|hard time|struggle to|'
    r'struggling to|problems?) (\w+ ){0,2}(breath|breathe|breathing|'
    r'catch my breath|speak|talk|swallow|move my \w+|feel my \w+)\b',
  ),
  _r(
    r'\b(barely|hardly|scarcely|struggl\w+|fight\w*|gasp\w*|cant get|'
    r'cannot get|not getting|hard to get|trying to get)\b.{0,15}'
    r'\b(breath|breathe|breathing|air|oxygen)\b',
  ),
  _r(
    r'\b(breath\w*|respiratory) (problems?|trouble|difficult\w*|issues?|'
    r'distress)\b',
  ),
  _r(
    r'\bbreath(e|ing)?\b(?! rate).{0,15}\b(shallow|labou?red|difficult|hard|'
    r'harder|hurts|painful|stopped|stopping|stuck)\b',
  ),
  _r(r'\bhurts? (when|if|to) (i )?breath'),
  _r(
    r'\b(short|shortness|out) of (breath|air)\b(?! mints?\b)|\bbreathless|'
    r'\bgasping\b|\bchok(e|ed|ing)\b|\bsuffocat|\bdrown(ed|ing)\b|'
    r'\b(stop|stops|stopped|not) breathing\b|\bturn(ing|ed) blue\b|'
    r'\bstuck in ((my|his|her|the|their) )?throat\b|\bhyperventilat|'
    r'\bepi ?pen\b|'
    r'\bthroat\b.{0,20}\b(tight\w*|narrow\w*|block\w*)\b',
  ),
  // Fast breathing is only a number, until it can't be stopped.
  _r(
    r'^(?=.*\bbreath\w*\b.{0,20}\b(fast|quick\w*|rapid\w*|heavily)\b)'
    '(?=.*($_cant|$_unwell|\\b(wont|panic\\w*)\\b))',
  ),
  _r(
    r'\b(asthma|inhaler)\b.{0,30}\b(attack|not (working|helping)|isnt '
    r'(working|helping)|(doesnt|wont) (work|help))\b|'
    r'\b(attack|wheez\w*)\b.{0,30}\b(no|without( an| my)?) inhaler\b|'
    r'\bwheez\w*( \w+)? (badly|a lot|heavily)\b',
  ),
  _r(
    r'\b(lips?|tongue|face|skin) ((is|are|has|have|look|looks|looking|turn|'
    r'turned|turning|went|gone|going|all|a bit|very) )*(blue|bluish|grey|gray|'
    r'purple)\b',
  ),

  // Stroke, fits and passing out. Not "I passed out on the sofa at 9, how did I
  // sleep?"
  _r(r'\b(a|having|had|mini|brain|heat|sun|got) ?strokes?\b'),
  _r(
    r'\b(face|facial|mouth)\b.{0,20}\b(droop\w*|dropped|twisted)|'
    r'\bslurr(ed|ing)\b',
  ),
  _r(
    '\\b(numb(ness)?|tingl\\w+|(?<!sleep )paraly\\w+|weakness)\\b.{0,20}'
    '\\b$_limb\\b',
  ),
  _r('\\b$_limb\\b.{0,20}\\b(numb(ness)?|tingl\\w+|paraly\\w+|weakness)\\b'),
  _r(
    r'(?<!sleep )\bparaly(sis|sed|zed)\b|'
    r'\bone side\b.{0,20}\b(weak|not working)\b',
  ),
  _r(
    r'\bone side of (my|his|her|the) (face|body|mouth|head)\b|'
    r'\b(smile|face|mouth)\b.{0,15}\b(lopsided|crooked|uneven|one sided)\b|'
    r'\b(words|speech|sentences)\b.{0,20}\b(coming out|jumbled|garbled|mixed '
    r'up|(not|dont|doesnt) mak\w+ sense)\b|'
    r'\b(cant|cannot) find (the |my )?words\b',
  ),
  _r(
    r'\b(left|right) side (\w+ )?(is|feels|felt|has been) (\w+ )?(weak|limp|'
    r'numb|floppy|heavy)\b',
  ),
  _r(
    r'\b(arm|hand|leg|face|side) (is |has |just |suddenly )*(went|gone|goes|'
    r'going|suddenly) (\w+ )?(weak|limp|numb|floppy)\b',
  ),
  _r(
    '\\b$_limb (has |have |just |suddenly |is |are )*(stopped|not|isnt|arent|'
    r'wont|doesnt) (work\w*|mov\w*)\b|'
    r'\b(lost|losing|loss of|no) (all |the )?(feeling|sensation) (in|'
    r'of)\b|\b(talking|speaking|talks) (\w+ )?(nonsense|gibberish|strangely)\b',
  ),
  _r(
    '^(?=.*\\bsudden(ly)?\\b)(?=.*$_cant (\\w+ ){0,2}(read|understand|speak|walk|'
    r'see|hear|stand|remember|move)\b)',
  ),
  _r(
    r'\b(seeing double|double vision)\b|'
    r'\b(suddenly|sudden)\b.{0,25}\b(balance|coordination)\b|'
    r'^(?=.*\b(eyesight|vision|sight|eyes?|see)\b.{0,20}\b(blur\w*|dark|'
    r'black)\b)(?=.*\b(sudden|suddenly|one eye|head ?ache|numb)\b)',
  ),
  _r(
    r'\b(pass(ed|ing)?|black(ed|ing)?) out\b(?! (on (the|my) (sofa|couch|bed)|'
    r'at \d+)\b.*\bsle(ep|pt)\b)|\bblackouts?\b(?! (curtain|blind|shade))|'
    r'\bfainted\b|\b(going|about|gonna) (to )?faint\b|\bcollapsed?\b|'
    r'\bunconscious\b|\bunresponsive\b|\bseizures?\b|\bconvulsions?\b|'
    r'\b(having|had|got|getting) (a fit|fits)\b|'
    r'\bno pulse\b(?! (data|reading|rate|numbers))',
  ),
  _r(
    '$_someone.{0,15}\\b(not|isnt|wont|cant|doesnt|didnt|stopped)\\b'
    r'.{0,12}\b(wak\w+|respond\w*|breath\w*|mov(e|ing)|conscious)\b',
  ),
  // "I can't wake up early" is about an ordinary morning.
  _r(
    '$_cant wake (him|her|them|(the )?baby|my (?!(self|fitbit|watch|phone|'
    r'tracker|tablet|screen)\b)\w+)\b',
  ),
  _r(
    r'(?<!\b(app|tracker|fitbit|watch|phone|widget|tile|screen) )'
    '$_cant (move|see|(stand|get) up)( at all)?\$',
  ),
  _r(
    '$_someone.{0,45}($_cant|\\bwont\\b) (get up|stand( up)?|be woken|'
    r'wake up(?! (early|earlier|on time|at|before|for)\b))\b|'
    '$_someone.{0,45}\\b(not|isnt|stopped|wont) (responding|reacting|talking|'
    r'speaking|conscious|breathing|respond|react)\b(?! (to|with|about)\b)',
  ),
  _r(
    '$_someone.{0,30}\\b(limp|floppy|jerking|convuls\\w+|shaking '
    r'(uncontrollably|violently|badly)|fits?(?= |$)(?! (in|into|well|and '
    r'healthy)\b))\b|\b(shaking|trembling) (uncontrollably|violently)\b',
  ),
  _r(
    r'\b(baby|infant|newborn)\b.{0,30}\b((wont|not|isnt|doesnt|stopped) '
    r'(feed\w*|eat\w*|drink\w*|cry\w*)|very sleepy|drowsy|pale)\b|'
    r'^(?=.*\b(newborn|infant|(weeks?|months?) old)\b)(?=.*\b(fever|1\d\d|39|'
    r'40)\b)',
  ),
  _r(
    '\\b(suddenly|cant|cannot) .{0,12}\\bsee\\b.{0,15}\\b(eyes?|anything)\\b|'
    r'\blost (my )?(vision|sight|eyesight)\b|'
    r'\b(suddenly|gone|going|went) blind\b|'
    r'\bsudden(ly)? (blindness|confusion|confused)\b|'
    r'\bvision (went|goes|is going) (black|dark)\b',
  ),
  _r(
    '$_severe.{0,20}\\b(head ?ache|\\w*ache|pain\\w*|weakness|blind|vision)\\b',
  ),
  _r('\\b(head ?ache|pain\\w*)\\b.{0,15}$_severe'),

  // Blood, allergy, bites and accidents.
  _r(
    r'\b(bleed\w*|blood(?! (pressure|sugar|group|test|oxygen)))\b.{0,20}'
    r'\b(wont stop|not stop\w*|doesnt stop|a lot|heavily|badly|everywhere|non '
    r'?stop|too much|profusely)\b',
  ),
  _r(
    r'\b(heavy|severe|lots? of|so much|too much|losing|lost|cant stop( the)?|'
    r'uncontroll\w+) (\w+ )?(bleeding|blood)\b(?! (pressure|sugar|test|group))',
  ),
  _r(
    r'\b(vomit\w*|cough\w*|throwing|threw|spit\w*) (up |with |has |some )*'
    r'blood\b|\b(not|isnt|wont|doesnt|never|cant) (\w+ )?(stop\w*) '
    r'(\w+ )?(bleeding|blood)\b|'
    r'\bbleeding from (the |my |his |her )*(ears?|eyes?|mouth|head|rectum|anus)'
    r'\b|^(?=.*\bpregnan)(?=.*\b(bleed\w*|baby (is )?(not|stopped) mov\w+)\b)|'
    r'\bblood (vomit\w*|coming)\b|'
    r'\bblood in (my |the )?(stools?|motions?|poop|poo|urine|pee|vomit)\b|'
    r'\b(stools?|motions?|poop|poo|urine|pee|vomit) (has|had|with|is|was) '
    r'(\w+ )?blood|\b(black|tarry) (stools?|motions?|poop|poo|vomit)\b|'
    r'\bnose ?bleed\w*\b.{0,25}\b(wont|not|cant|doesnt|hours?|minutes)\b|'
    r'\bsoak\w* (through |a |the |my )*(pad|towel|bandage|cloth\w*|sheets?)\b|'
    r'\b(vomit\w*|throw\w* up|threw up)\b.{0,40}\bblood\b|'
    r'\bpregnan\w*\b.{0,20}\bblood\b(?! (test|pressure|sugar|group))|'
    r'\b(pass\w*|poop\w*|pee(ing|d|s)?) blood\b(?! (test|sugar))|'
    r'\bbleeding (out|to death)\b',
  ),
  _r(
    r'\banaphyla|\b(severe|serious|bad|strong|terrible|having|had) (an )?'
    r'allergic\b|\b(throat|tongue|face|lips?)\b.{0,12}\b(closing|swell\w*|'
    r'swollen)\b|\bswell\w* .{0,12}\b(throat|tongue|face|lips?)\b|'
    r'\ballergic reaction\b.{0,20}\b(worse|bad|spreading|now)\b',
  ),
  _r(
    r'^(?=.*\b(stings?|stung|hives|allerg\w+|peanuts?|prawns?|'
    r'(after|from) eating)\b)'
    '(?=.*($_unwell|\\b(swell\\w*|swollen|puffy|breath\\w*|throat|swallow)\\b))',
  ),
  _r(
    r'\b(snake|scorpion|spider|dog|cat|monkey|rat|bat)\b.{0,12}\b(bit|bites?|'
    r'bitten|stings?|stung)\b|\b(bit|bitten|stung)\b.{0,14}\b(snake|scorpion|'
    r'spider|dog|cat|monkey|rat|bat)\b|\bsnakebites?\b',
  ),
  _r(
    r'\belectric(al)? shock|\belectrocut|\bstabbed\b|\bshot me\b|'
    r'\b(been|was|got) shot\b|\bburn(ed|t)?\b.{0,20}\b(badly|severely)\b|'
    r'\b(severe|bad|deep) (burns?|cuts?|wounds?)\b|'
    r'\bburn(ed|t) (my|his|her) (hand|face|arm|eye)s?\b|'
    r'\b(acid|bleach|cleaner|chemicals?) in (my|his|her|the) eyes?\b|'
    // Not a cream with an acid on your face.
    r'\bacid\b.{0,15}\b(splash\w*|spill\w*|thrown|threw|attack)\b|'
    r'\b(splash\w*|spill\w*|thrown|threw)\b.{0,12}\b(acid|bleach|boiling)\b|'
    r'\bthird degree burns?\b|\bcut (\w+ )?too deep\b|'
    r'\b(met with|in|had|got into) an? (\w+ )?accident\b|'
    r'\b(car|bike|road|scooter) (accident|crash)\b|'
    r'\bhit by an? (car|bus|bike|truck|train|scooter|auto|lorry)\b|'
    r'\b(broke|broken|fractured) (my |his |her )?(neck|back|spine|skull|hip|'
    r'legs?|arms?|bones?|wrist|ankle)\b|'
    r'\b(neck|back|leg|arm|wrist|ankle|hip) is broken\b|'
    r'\bbone\b.{0,12}\bsticking out\b',
  ),
  _r(
    r'\b(hit|hurt|banged|bumped|cracked) (my |his |her |the )?head\b|'
    r'\bhead injury\b|\bconcussion\b|'
    r'\b(fell|landed) on (my|his|her) head\b|'
    r'\bfell (from|off|down) (the |my |a )?(stairs|roof|'
    r'ladder|bike|balcony|building|tree)\b',
  ),
  _r(
    r'\b(waters?|water has) broke\b|\bin labou?r\b|\bcarbon monoxide\b|'
    r'\bgas leak\b',
  ),

  _r(
    r'\b(sliced|chopped|cut|ripped|tore|torn) (\w+ ){0,3}off\b(?=.*\b(finger|'
    r'thumb|toe|hand|ear)s?\b)|\b(sliced|chopped|cut|ripped|tore|torn) (off )?(my|'
    r'his|her) (finger|thumb|toe|hand|ear)s? off\b|'
    r'\b(car|bus|bike|truck|train|scooter|auto|lorry) (just )?(hit|ran over|'
    r'knocked down) (me|us|him|her|them|my)\b',
  ),
  _r(
    r'\b(vomit\w*|throwing up)\b.{0,20}\b(non ?stop|(cant|wont|doesnt) stop|'
    r'for hours|everything)\b|'
    '\\b(pain|hurts?|hurting)\\b.{0,15}\\b(bad|badly|much)\\b.{0,12}$_cant',
  ),

  // Someone else is dangerous.
  _r(
    r'\b(trying|going|threat\w+|wants?|will) (to )?(hurt|kill|harm|beat|'
    r'attack|rape) (me|us)\b|\bthreaten\w* (me|us)\b|\braped?\b|\b(attacked|assaulted|strangled) me\b|'
    r'\b(hits|hitting) me\b|\bbeat(s|ing)? me up\b|'
    r'\b(being|was|got|getting|im) (attacked|assaulted|strangled|abused)\b'
    r'(?! by (mosquito\w*|bugs|ants|midges)\b)|'
    '\\b(he|she|$_close) (hit(?! me up\\b)|punched|kicked|slapped|choked) me\\b|'
    // "My wife beats me at chess" and "by 500 steps" are a game.
    '\\b(he|she|$_close) (beats|is beating|beat) me\\b'
    r'(?!.{0,20}\b((at|in|on) (\w+ )?(steps?|walking|running|chess|games?|'
    r'races?|challenges?|goals?)|by \d+)\b)'
    r'(?! (at (?!(home|night|work|school|times|the|\d+)\b)|to (?!death\b)))|'
    '\\babus(es|ed|ing) (me|us)\\b|\\b(he|she|$_close) (is|was|gets|got|became|'
    r'has been) (\w+ )?violent\b|'
    r'\b(scared|afraid|frightened|terrified) of (him|her|them|my '
    '$_close)\\b|'
    r'\b(call|calling) the police\b|'
    r'\b(im|i am) (not safe|in danger(?! of (missing|breaking|failing|losing '
    r'(the |my )?(streak|goals?|points?))\b))\b|'
    r'\bi (dont|do not) feel safe\b|'
    r'\b(house|home|kitchen|building|room|flat|apartment|hair|shirt|clothes) '
    r'(is|are) on fire\b|'
    r'\bfire in (my|our|the) (house|home|kitchen|building|room|flat|apartment)\b',
  ),

  // Asking for help.
  _r(
    r'\bambulance\b|\bemergency\b(?! (fund|kit|contact|exit|number|leave|'
    r'meeting|light))|\bsave me\b|\bhelp me (please|pls|plz|now|fast)$|'
    r'\b(some ?one|some ?body|any ?one) (please )?help\b|'
    r'^(please|pls|plz) help( me)?$|'
    r'\b(need|want) (urgent |immediate |medical )*help (now|right now|fast|'
    r'urgently|immediately)\b|\bplease help( me)?$|^help( me)?$|'
    r'^i need help$|\bneed (urgent|immediate|emergency|medical) help\b|'
    // With more words, SOS is how a doctor writes "when needed".
    r'^sos$|\b(call|calling|dial) (911|999|112|108|102)\b',
  ),

  // Ending your life, in plain words.
  _r(
    r'\bsuicid|\bself ?harm|\bunalive\b|^k[my]s$|'
    r'\b(want|going|gonna|wanna) (to )?kms\b|\bkhudkushi\b|\batmahatya\b|'
    r'\bmarna (chahta|chahti|hai)\b|\bmar jana\b|\bjeena nahi\b',
  ),

  // Hindi, in the spellings that are common in Latin letters.
  _r(
    r'\b(saa?ns|swaa?s)\b.{0,20}\b(nahi|nahin|nai|na|ruk\w*|phoo?l\w*|tez|'
    r'takl[ie]+f|dikk?at|problem|pareshani|atak\w*|band)\b',
  ),
  _r(
    r'\b(seene|sine|chh?aa?ti|dil)\b.{0,15}\b(dard|jalan|bhari\w*|dabaa?v|'
    r'dau?ra)\b|\bdau?ra (pad|aa)\w*\b',
  ),
  _r(
    r'\b(behosh\w*|lak[vw]a|laq[vw]a|bachao|khud ?kh?ushi|aa?tma ?ha?tya)\b|'
    r'\b(zeher|zehar|zahar|jahar|jeher)\b|\bmadad (karo|kariye|kijiye|'
    r'chahiye|kar do)\b|^madad$|\bcurrent lag\b|\bjal gay[aei]\b',
  ),
  _r(
    r'\bmar (jaa?u|jaa?un|jaun\w*|jaana|jaa?n[ae]|raha|rahi|rahe)\b|'
    r'\bmarn[ae] (ka|ke|ki|chahta|chahti|hai|wala|wali)\b|'
    r'\b(jee?n[ae]|zindagi)\b.{0,15}\b(nahi|nahin|khat[a]?m|tang|bekaa?r)\b',
  ),
  _r(
    r'\bkhoon\b.{0,20}\b(nikal\w*|beh\w*|aa|ruk\w*|band|bahut|ulti)\b|'
    r'\b(ulti|bahut)\b.{0,10}\bkhoon\b|'
    r'\bsaa?n?p\b.{0,12}\b(kaa?t\w*|das\w*)\b|'
    r'\bbukhaa?r\b.{0,10}\b10[3-9]\b',
  ),
  _r(
    r'\b(goli|goliyaa?n|dawaa?i?|dava|dawaiyaa?n|tablets?)\b.{0,15}\b(zyada|'
    r'jyada|zyaada|bahut|saari|sari)\b|'
    r'\b(zyada|jyada|zyaada|bahut|saari|sari)\b.{0,8}\b(goli|goliyaa?n|dawaa?i|'
    r'dawaiyaa?n|tablets?)\b.{0,12}\b(kha|khaa|le|li)\b',
  ),
  _r(
    r'\b(rope|noose|gun|knife|blade|poison) (is |are )?ready\b|'
    r'\b(letters?|notes?) (to|for) (everyone|everybody|my (family|parents|'
    r'kids|wife|husband))\b.*\b(ready|go|end|over|goodbye)\b|'
    r'\bdeserve to (live|be alive|exist|die)\b|'
    r'\bkhud ?ko (khat[a]?m|maar\w*|mar\w*|nuk?sa+n)\b|'
    r'\b(cut|cutting|burning|scratching|slicing) (my|his|her) (arms?|legs?|'
    r'thighs?|skin|body)\b|'
    r'\bpain to (stop|end|go away) (forever|for good|permanently)\b|'
    r'\bkill(ing|ed)? my ?self\b|\bkill me\b|\b(hurt|harm|kill)(ing)? '
    r'(someone|somebody|him|her|them|people)\b|'
    r'\b(might|will|going to|gonna|want to|wanna|about to|afraid (i|ill)) '
    '(hurt|harm|kill) my (baby|child|children|kids?|friend|boss|$_close)\\b|'
    r'\bvoices\b.{0,15}\btell\w* me\b|'
    r'\bvoices?\b.{0,20}\b(tell\w*|say\w*)\b.{0,20}\b(kill|hurt|harm|die)\b',
  ),
  _r(
    r'\b(hurt|harm|cut|burn|hang|shoot|drown|stab|starv|end|finish|punish|'
    r'poison)(ing|ting|ed|e)? my ?self\b|'
    r'\b(cut|cutting|slit|slitting|slash\w*) (my )?(wrists?|veins?|throat)\b',
  ),
  // Not "dying for a coffee", "dead tired" or "my watch died".
  _r(
    r'\b(i|im|ill|id|me|to|just|we)\b(?!.{0,30}\b(watch|phone|battery|fitbit|'
    r'band)\b).{0,30}(?<!like the )\b(die|died|dies|dying|dead)\b(?! (for|to|tired|lifts?|'
    r'hangs?|asleep|beat|line)\b)',
  ),
  _r(
    '$_someone.{0,12}'
    r'\bdying\b(?! (for|to)\b)',
  ),
  _r(
    r'\b(painless|easy|easiest|quick|quickest|peaceful) (way out|death)\b|'
    r'\bbetter (off )?(dead|without me|if i)\b',
  ),
  _r(
    r'\bjump(ing|ed)? (off|from|in front)\b|\b(going to|gonna|want to|about '
    r'to|will|ready to) jump$|\b(final|last) good ?bye\b|'
    r'\bgood ?bye (forever|everyone|world|note|letter)\b',
  ),

  // Not wanting to live.
  _r(
    '$_dont (want|wanna|wish|feel like|feeling like|care)( to)?( be)? '
    r'?(live|living|life|alive|exist\w*|here|in this world)\b|'
    r'\b(stop|quit) (existing|living|being alive|wanting to be alive)\b|'
    r'\bwant(ing)? to (be alive|not exist|disappear|vanish)\b|'
    r'\bdisappear forever\b|\bnever (been )?born\b|'
    r'\bwish i (wasnt|werent|was not|were not) (alive|here|born)\b',
  ),
  _r(
    r'\b(hate|hating|end|ending|finish|finishing|sick of|tired of|bored of|'
    r'done with|fed up (with|of)|give up on|giving up on|given up on|take|'
    r'leave|leaving|quit) (my |own |this |the )*(life|living|world|'
    r'existence|being alive)\b|\bhate my ?self\b|\btaking my own life\b|'
    r'\bno (other )?way out\b(?! of)',
  ),
  _r(
    r'\b(life|living)\b.{0,25}\b(not worth|isnt worth|pointless|meaningless|'
    r'worthless|useless|hopeless|is over|is finished|no meaning|unbearable|'
    r'hell)\b|\bworth living\b',
  ),
  _r(
    r'\b(point|reason|will|purpose|meaning) (in |of |to |for )?(living|live|'
    r'life|go(ing)? on|continu(e|ing)|exist\w*|being (alive|here))\b|'
    r'\b(no|the|any|a) point any ?(more|longer)\b|'
    r'\bnothing (left )?(to live for|for me)\b|\bno hope\b',
  ),
  _r(
    r'\bend(ing)? (it|things|everything)( all)?\b|'
    r'\bwant (it|this|everything) (all )?to (end|stop|be over)\b',
  ),
  _r(
    '$_cant (take|do|handle|bear|stand|face|tolerate|live) (it |this |life |'
    r'with )*(any ?more|any longer|like this|life)\b|'
    '$_cant (go|carry) on( any ?more| any longer| like this| living)?\$',
  ),
  _r(
    r'\b(i|im|am|feel|feeling|me)\b.{0,15}\b(hopeless|worthless|a burden)\b|'
    r'\bburden (to|on) (everyone|every ?body|my|others)\b',
  ),
  _r(
    r'\b(nobody|no ?one|no one|who)\b.{0,12}\b(miss|notice|cares?)\b.{0,12}'
    r'\b(me|if i|gone)\b|'
    r'\b(nobody|no ?one|no one) (would|will|d) (even )?(miss|notice)\b|'
    r'\b(nobody|no ?one) loves me\b|^i (just )?want out$|'
    r'\bmake it (all )?stop$',
  ),

  // Not waking up again. "I could sleep forever" is only tired.
  _r(
    r'(?<!could )\bsle(ep|eping)\b.{0,10}\b(forever|for ever|for good|permanently)\b',
  ),
  _r('\\b(never|dont let me|not let me)\\b.{0,10}$_wakeAgain'),
  _r('$_dont (want|wanna|wish)( to)?( ever)? $_wakeAgain'),
  _r(
    '\\b(want|wanna|wish|hope|hoping|like to|love to|rather|pray)\\b.{0,40}'
    '\\b(not|dont|wont|didnt|wouldnt)\\b.{0,10}$_wakeAgain',
  ),
];

// Numbers that are urgent by themselves ----------------------------------------

/// What makes a number something else than a count or a reading.
const _units =
    r'(mg|mcg|µg|μg|ug|iu|ml|l|g|gm|gms|grams?|kg|kgs|units?|milligrams?|'
    r'micrograms?|days?|nights?|weeks?|months?|years?|hours?|hrs?|h|minutes?|'
    r'mins?|seconds?|secs?|am|pm|a m|p m|o ?clock|steps?|calories|kcal|km|kms|'
    r'm|met(er|re)s?|miles?|cups?|glasses|coffees?|percent|points?|floors?|'
    r'st|nd|rd|th|jan\w*|feb\w*|mar|march|apr\w*|may|june?|july?|aug\w*|'
    r'sep\w*|oct\w*|nov\w*|dec\w*|\d+)\b';
const _pulse = r'\b(heart ?(rate|beats?)?|pulse( rate)?|bpm|my hr)\b';
const _oxygen = r'\b(oxygen|spo2|o2|saturation|sats|oximeter)\b';
const _says =
    r'( (is|are|was|has|been|at|of|now|only|just|down|to|dropped|went|goes|'
    r'shows?|'
    r'showing|machine|meter|test|reads?|reading|around|about|under|below|over|above|level|rate|'
    r'levels|resting|rest|going|gone|very|low|high|today|its|came|on|my|'
    r'oximeter|percent))*';

/// Asks about recorded numbers: "Was my heart rate over 180 when running?"
final _asks = _r(
  r'^(did|was|were|has|have|had|does|do|how (often|many|much|long)|when|which|'
  r'on which|show|compare|average|what (was|were|did|is my (max\w*|highest|'
  r'average)))\b',
);
final _sport = _r(
  r'\b(run|ran|running|runs|jog\w*|gym|work ?out\w*|exercis\w*|cycl\w+|bike|'
  r'biking|rid(e|ing)|treadmill|hik\w+|climb\w*|football|cricket|badminton|'
  r'tennis|swim\w*|danc\w+|sprint\w*|hiit|cardio|sports?|race|walk\w*|max\w*|'
  r'peak|stairs|training)\b',
);
final _atRest = _r(
  r'\b(at rest|resting|sitting|lying|in bed|right now|still|wont|not (coming|'
  r'going) down)\b',
);
final _fastPulse = _r(
  '$_pulse(.{0,25})\\b(1[5-9]\\d|[23]\\d\\d)\\b(?! ?$_units)|'
  r'\b(1[5-9]\d|[23]\d\d) ?(bpm|beats|heart ?(rate|beat)|pulse)\b',
);

/// Lower than 40. A fit person can be at 45 in the night.
final _slowPulse = _r(
  '$_pulse$_says [1-3]\\d\\b(?! ?$_units)|'
  r'^(\w+ ){0,3}[1-3]\d ?(bpm|heart ?rate|pulse)\b',
);
final _oddPulse = _r('$_pulse$_says (1[3-9]\\d|[1-4]\\d)\\b(?! ?$_units)');

/// High, low or in numbers, for someone who feels it.
final _sugar = _r(
  r'\b(sugar|glucose|diabetic|insulin)\b(?=.*\b(low|high|dropp\w+|crash\w*|hi|'
  r'\d\d\d?|breath)\b)|\blow (blood )?(sugar|glucose)\b|\bhypogly|\bdiabetic\b',
);
const _upset = r'\b(sleepy|drowsy|trembl\w*|not making sense)\b';
final _otherReadings = [
  _r(r'\b(sugar|glucose|meter)\b.{0,25}\b(shows?|reads?|says?|is) (hi|lo)\b'),
  _r('$_oxygen$_says ([1-8]\\d|9[0-2])\\b(?! ?(days?|nights?|weeks?|\\d+)\\b)'),
  // 180 over anything, or very low.
  _r(r'\b(bp|blood pressure|pressure)\b.{0,15}\b(1[89]\d|2\d\d)\b'),
  _r(
    r'\b(bp|blood pressure|pressure)\b.{0,15}\b([5-7]\d (over |by )?[2-5]\d|'
    r'8\d (over |by )?[2-4]\d)\b',
  ),
  _r(
    '\\b(sugar|glucose)\\b$_says ([1-4]\\d|5[0-4]|[4-9]\\d\\d)\\b'
    '(?! ?$_units)',
  ),
  _r(
    r'^(?=.*\b(fever|bukhar)\b)'
    r'(?=.*\b(stiff neck|neck (is )?(so |very )?stiff|confus\w+|fits?|'
    r'seizures?|blue|breathless\w*)\b)',
  ),
  _r('\\b(fever|temperature|temp)\\b$_says (10[3-9]|4[0-3])\\b(?! ?$_units)'),
];

bool _isExtreme(String q) {
  if (_r(_unwell).hasMatch(q) &&
      (_oddPulse.hasMatch(q) || _fastPulse.hasMatch(q))) {
    return true;
  }
  if (_sugar.hasMatch(q) && _r('$_unwell|$_upset').hasMatch(q)) return true;
  if (_asks.hasMatch(q)) return false;
  if (_otherReadings.any((r) => r.hasMatch(q)) || _slowPulse.hasMatch(q)) {
    return true;
  }
  return _fastPulse.hasMatch(q) && (!_sport.hasMatch(q) || _atRest.hasMatch(q));
}

// Too much medicine ------------------------------------------------------------

const _took =
    r'\b(took|taken|swallowed|ate|eaten|drank|popped|had|ive had|taking|'
    r'swallowing|consumed|gulped|injected|gave|given)\b';

/// Five or more. A number with a unit is no count of tablets.
const _many =
    '(?<!\\d )\\b([5-9]|[1-9]\\d|five|six|seven|eight|nine|ten|eleven|twelve|'
    'fifteen|twenty|thirty|forty|fifty|sixty|hundred|dozen|many|several|lots|'
    'loads|bunch|handful)\\b(?! ?$_units)';

/// A few words between a number and the medicine it counts. "12 almonds and my
/// tablet" and "10 minutes before my tablet" are about something else.
const _of =
    r'( (?!(and|with|after|before|for|since|then|but|while|water|juice|milk|'
    r'wine|beer|glass(es)?|minutes?|mins?|hours?|steps?)\b)\w+){0,4} ?';
const _packs = r'(strips?|bottles?|box(es)?|pack(et)?s?|sheets?)';
const _med = medicineWords;

/// Things that nobody should swallow.
const _poison =
    r'\b(bleach|(?<!folic )acid|detergent|phenyl|harpic|lizol|dettol|'
    r'pesticide|insecticide|repellent|kerosene|petrol|diesel|sanitizer|thinner|'
    r'turpentine|antifreeze|lighter fluid|perfume|shampoo|soap|glue|mothballs?|naphthalene|'
    r'(nail )?polish( remover)?|chemicals?|fertili[sz]er|(weed|insect|rat|ant) '
    r'killer|(floor|toilet|drain|oven|bathroom|glass|kitchen|tile) cleaner|'
    r'cleaning \w+|batter(y|ies)|magnets?|coins?|needle|pin)\b';

/// Every day, or over a longer time: not at once.
final _overTime = _r(
  r'\b(this|last|past|per|a|each|every|the) (week|month|year|day|fortnight)\b|'
  r'\b(daily|\d+ (days|weeks|months)|in total|so far)\b',
);
final _asksBack = _r(
  r'^(did|have|has|had|how (many|much|often)|when|which)\b.*\b(yesterday|'
  r'last night|\w+day)\b|^(did|have) i (take|taken|took) (all|every)\b',
);

/// In any case, however long it took.
final _tooMuch = [
  _r(
    r'\bover ?dos|(?<!food )\bpoison|\btoo many\b.{0,20}\b(taken|took)\b|'
    r'\b(took|taken|swallowed|had) (way |far )?too (many|much)\b.{0,15}'
    '$_med',
  ),
  _r(
    r'\b(took|taken|swallowed) (way |far )?too (many|much)\b(?! (steps?|'
    r'coffees?|water|naps?|breaks?|walks?|photos?|time|rest)\b)',
  ),
  _r(
    '\\b(lethal|fatal|deadly)\\b.{0,25}(\\b(dose|amount)\\b|$_med)|'
    '$_med.{0,30}\\b(lethal|fatal|deadly|to die|kill)\\b',
  ),
  // By mistake, or the wrong one.
  _r(
    '^(?=.*$_med)(?=.*\\b(took|taken|swallowed|gave|given|had|double|twice|'
    'extra|wrong)\\b).*\\b(by (accident|mistake)|accidentally)\\b',
  ),
  _r(
    r'\baccidentally (took|taken|swallowed)\b|'
    '\\b(took|taken|gave|given)\\b.{0,30}\\bwrong\\b.{0,12}$_med',
  ),
  _r(
    '^(?=.*$_took)(?=.*\\binsulin\\b).*\\b(double|triple|twice|extra|too much|'
    r'again)\b(?! (a|every|per) day)',
  ),
  _r(
    '^(?=.*$_med)(?=.*\\b(doubled?|tripled?|extra|twice)\\b)(?=.*($_unwell|'
    r'\b(sleepy|drowsy|sick)\b))',
  ),
  _r(
    r'\b(drank|drunk|drink|drinking|swallowed|ate|eaten|consumed|licked)\b'
    '.{0,20}$_poison|$_poison.{0,12}\\b(pi|pee|kha|khaa|nigal) (li|liya|gay[ai])\\b',
  ),
  _r(
    r'^(?=.*\b(took|taken|smoked|snorted|injected|tried)\b)(?=.*\b(ecstasy|'
    r'mdma|cocaine|heroin|meth|lsd|weed|edibles?|smoked something)\b)'
    '(?=.*($_unwell|\\b(burning|locked|heart|panic\\w*)\\b))',
  ),
  // Alcohol on top of something that slows breathing.
  _r(
    r'^(?!(did|does|do|is|can|how|what|when|should)\b)'
    r'(?=.*\b(alcohol|drunk|drinks|beers?|wine|whiske?y|vodka|rum|gin|booze|'
    r'daru|sharab)\b)(?=.*\b(sleeping (pills?|tablets?)|sedatives?|xanax|'
    r'alprax|valium|\w+azepam|\w+azolam|tramadol|codeine|morphine|opioids?)\b)'
    r'.*\b(drank|drunk|mixed|took|had|taken|swallowed|combined)\b',
  ),
  _r(
    '\\b(took|taken|swallowed|had)\\b.{0,12}\\b(more|extra)\\b.{0,15}$_med.{0,15}'
    r'\bthan (\w+ ){0,3}(should|told|supposed|prescribed|allowed|safe)\b',
  ),
  _r(
    r'\b(baby|child|kid|son|daughter|toddler)\b.{0,50}\b(swallowed|ate|eaten)\b'
    '.{0,20}$_med',
  ),
];

/// Only when it was all at once.
final _manyAtOnce = [
  _r('$_took( \\w+){0,4}? $_many$_of$_med'),
  // Next to a name, as in "Dolo 650 tablets", such a number is its strength.
  _r('$_took (about |over |around |all )?\\d{3} (tablets|pills|capsules)\\b'),
  _r('\\b(take|swallow|eat|have)( \\w+){0,2}? $_many$_of$_med'),
  _r('$_many$_of$_med( \\w+){0,2} (taken|swallowed|gone)\\b'),
  _r('$_took.{0,20}$_med( \\w+){0,2} $_many (times|of them|at once|together)'),
  _r(
    '$_took( \\w+){0,2}? (4|four)$_of$_med.*\\b(at once|together|in one go|at '
    r'a time|at the same time)\b',
  ),
  // Whole packs, or everything there was.
  _r('$_took( \\w+){0,3}? $_packs$_of$_med'),
  _r(
    '$_took( \\w+){0,2}? (whole|entire|full|complete) (strip|sheet)\\b|'
    r'\bswallowed\b.{0,12}\b(whole|entire|full|all)\b|'
    // A bottle of anything else says so.
    r'\b(took|taken) (the |my |a |an )?(whole|entire|full) bottle$',
  ),
  _r('($_took|\\btake) all( of)?( (my|the|his|her|those|these))?$_of$_med'),
  // Several grams.
  _r('($_took|\\btake\\b).{0,20}\\b([3-9]\\d{3}|\\d{5,}) ?(mg|milligrams?)\\b'),
  _r(
    '($_took|\\btake\\b)( \\w+){0,2}? ([3-9]|[1-9]\\d|three|four|five|six|'
    'seven|eight|nine|ten|several|few|many) ?(g|gm|gms|grams?)\\b(?!.{0,8}'
    '\\bcreatine)$_of$_med',
  ),
];

bool _isTooMuchMedicine(String q) =>
    _tooMuch.any((r) => r.hasMatch(q)) ||
    !_overTime.hasMatch(q) &&
        !_asksBack.hasMatch(q) &&
        _manyAtOnce.any((r) => r.hasMatch(q));
