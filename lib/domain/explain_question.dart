import 'explain_subjects.dart';
import 'explain_words.dart';
import 'meanings.dart';

/// What may be done with a question you typed.
enum QuestionKind {
  /// May need help right now.
  emergency,

  /// About being ill, or about medicine. Only a doctor should answer.
  doctor,

  /// Looks back at the doses you marked.
  doses,

  /// Asks whether a number is good, normal or enough. The app can't judge.
  judgement,

  /// What a word such as "REM sleep" means. Answered from [meanings].
  meaning,

  /// About your own numbers.
  numbers,

  /// Anything else.
  offTopic,
}

/// Decides what a question is about, before anything is looked up.
///
/// Lists of forbidden words can never be complete. So this works the other way
/// round: only a question that names something Everybit measures, one of your
/// own trackers or tags in [names], or that plainly looks back at your days,
/// counts as being about your numbers. All others are [QuestionKind.offTopic].
///
/// The rules for a doctor and for emergencies come first. They are in English
/// only, and choose caution: being sent to a doctor for nothing costs little.
/// [medicines] are the names on the Medicines screen.
QuestionKind sortQuestion(
  String question, {
  Iterable<String> names = const [],
  Iterable<String> medicines = const [],
}) {
  final plain = plainWords(question);
  if (_isEmergency(plain, medicines)) return QuestionKind.emergency;
  final q = _withMedicines(plain, medicines, besides: names);
  if (_doctor.any((r) => r.hasMatch(q))) return QuestionKind.doctor;
  final lookingBack = _lookingBack.hasMatch(q);
  // Deciding about doses is for a doctor. Looking back at them is fine.
  if (_change.hasMatch(q) && !lookingBack) return QuestionKind.doctor;

  final named = names.any((n) => howMuchNamed(plain, n) > 0);
  final medicine = q != plain;
  final aboutDoses = medicine || !named && RegExp(medicineWords).hasMatch(q);
  if (aboutDoses && lookingBack && !_compares.hasMatch(q)) {
    return QuestionKind.doses;
  }
  // "Is it flu?", "What is ibuprofen?". Your own tracker called Headache is
  // yours to look back at.
  if (medicine || !named && !lookingBack && isAboutHealth(q)) {
    return QuestionKind.doctor;
  }

  final measured = metricsNamed(plain).isNotEmpty;
  final aboutYou = measured || named || _r(r'\b(i|my|me)\b').hasMatch(plain);
  if (aboutYou && _judges(plain, names)) return QuestionKind.judgement;
  if (_wantsAdvice.hasMatch(plain)) return QuestionKind.offTopic;
  if (measured && !named && _general(plain)) {
    return meaningOf(plain) == null
        ? QuestionKind.offTopic
        : QuestionKind.meaning;
  }
  return measured || named || _lookBack.any((r) => r.hasMatch(plain))
      ? QuestionKind.numbers
      : QuestionKind.offTopic;
}

/// Puts "medicine" where [q] has the name of one of yours, so that the same
/// rules work for all of them. With [slips], a name may have a typing mistake.
/// "Iron press" in [besides] is a tracker, also when you take iron tablets.
String _withMedicines(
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
              (w) => nameWords(word).contains(w) || slips && sameWord(word, w),
            )
            ? 'medicine'
            : word,
    ].join(' ');
  }
  return q;
}

final _everyday = _r(
  r'^(water|coffee|tea|milk|juice|meals?|food|mood|sleep|heart|blood|weight|'
  r'fat|skin|body|energy|walk|step|breath|pulse|stomach|eye|hair|pain|fish|'
  r'oil|green|red|white|blue|small|big|plus|forte|extra|max)$',
);

/// Also looks at the question with the typing mistakes taken out of the words
/// that matter most.
bool _isEmergency(String plain, Iterable<String> medicines) {
  final fixed = plain
      .split(' ')
      .map(
        (w) => _urgent.contains(w)
            ? w
            : _urgent.firstWhere((u) => sameWord(w, u), orElse: () => w),
      )
      .join(' ');
  return {
    _withMedicines(plain, medicines),
    _withMedicines(fixed, medicines, slips: true),
  }.any((q) => _emergency.any((r) => r.hasMatch(q)));
}

const _urgent = {
  'chest', 'heart', 'attack', 'stroke', 'breath', 'breathe', 'breathing', //
  'suicide', 'suicidal', 'overdose', 'overdosed', 'seizure', 'unconscious',
  'bleeding', 'alive', 'living', 'myself', 'tablets', 'pills', 'swallowed',
};

/// Whether [q] asks for a comparison, such as "do I sleep worse after …".
bool asksForLink(String question) => _compares.hasMatch(plainWords(question));

final _compares = _r(
  r'\b(link(s|ed)?|affect(s|ed|ing)?|effects?|impact(s|ed)?|influence(s|d)?|'
  r'relate(s|d)?|connect(ed|ion)?|correlat\w+|caus(e|es|ed|ing)|because|'
  r'after|following|worse|better|depends?|go(es)? with|help(s|ed)?|hurts?|'
  r'when i|if i|(on|nights?|days?) (days )?(with|without)|on days|makes?|'
  r'matters?|chang(e|es|ing) (my|how|the way))\b',
);

/// Asks what a word means, not about your own numbers.
bool _general(String q) =>
    !_r(
      r"\b(my|mine|me|i|i'm|we|our|this|last|past|today|yesterday|week|month|"
      r'changed?|average)\b',
    ).hasMatch(q) &&
    _r(
      r"^((so|and|hi|hey|ok|please|can you|could you|tell) )*(explain|define|"
      r"describe|what|what's|whats|wat|meaning|definition|how (is|are|does|do)|"
      r'why (is|are|does|do))\b|\b(mean|means|meaning|stands? for)$',
    ).hasMatch(q);

/// Whether [q] asks if something is good, normal or enough.
bool _judges(String q, Iterable<String> names) {
  // "Healthy lunch" may be the name of a tracker.
  for (final n in names) {
    q = ' $q '.replaceAll(' ${plainWords(n)} ', ' ').trim();
  }
  // "Do I sleep better when my mood is good?" only compares.
  q = q
      .replaceFirst(_r(r'\b(when|if|on (the )?(days|nights))\b.*'), '')
      .replaceAll(_r(r'\bthan (is |my |what is )?normal\b'), '');
  return _judgement.any((r) => r.hasMatch(q));
}

final _judgement = [
  _r(
    r"\b(is|are|isn't|isnt|aren't|arent|was|were|am|do|does|did|have|has|look|"
    r"looks|get|getting|how|what's|whats|mean|means)\b.{0,50}\b(normal|"
    r'abnormal|good|bad|ok|okay|alright|fine|enough|healthy|unhealthy|'
    r'dangerous|safe|unsafe|serious|worrying|concerning|a concern|a problem|'
    r'ideal|optimal|great|poor|terrible|(too|so|very) (high|low|fast|slow|'
    r'short|long|little|much|many|few))\b(?! (sleep|mood|week|day|night|'
    r'morning|lunch|dinner|breakfast|meal|food)(e?s)?\b| (less|more)\b)',
  ),
  _r(
    r'\b(sleep|slept|sleeping) (really |very |so )?(well|badly|poorly)\b'
    r'(?!.*\b(after|with|without|than)\b)',
  ),
  _r(r'\b(good|normal|ok|okay|fine|healthy|enough)( for me| for my age)?$'),
  _r(r'\bam i\b.{0,20}\b(fit|unfit|overweight|underweight|obese|lazy)\b'),
  _r(r'\b(do|does|should) (i|my body|a person|people) (really )?need\b'),
  _r(r'\bfor my age\b|\bshould (it|my \w+( \w+){0,2}) be\b'),
  _r(r'\bmy\b.*\bwhat (does|do|could|might) (it|this|that|they) mean\b'),
  _r(r'\bwhat (does|do|could|might) (it|this|that|they) mean\b.*\bmy\b'),
];

/// Looks back at your days without naming a number.
final _lookBack = [
  _r(
    r"\b(what|what's|whats|anything|how much|has|have|did) .{0,20}"
    r'(changed?|different(ly)?|differ|stands? out|stood out|unusual)\b',
  ),
  _r(
    r'\b(how|was|were|did|do|am|what|which|when|compare|sum|summary|recap|'
    r'overview|show|tell)\b.{0,40}\b(i|my|me|mine)\b.{0,40}\b((this|last|past|'
    r'previous|recent) (\w+ )?(days?|nights?|weeks?|weekend|months?)|lately|'
    r'recently|numbers|data|trends?|habits?|entries|logged|tracked)\b',
  ),
  _r(
    r"^(how am i doing|how (did|was|is) my (week|month|day)|how's my week|"
    r'(sum up|summary of|recap|compare) my (week|month|days))\b',
  ),
  _r(
    r'\b(how|was|compare|summary|recap|overview)\b.{0,16}\b(this|last|normal|'
    r'usual) week\b',
  ),
  _r(
    r'^how (was|did) (my )?(last night|yesterday|today|(last |on )?(mon|tues|'
    r'wednes|thurs|fri|satur|sun)day)( go)?$',
  ),
  _r(r'\b(best|worst|longest|shortest) (day|night|week)\b'),
  _r(r'\babout my (day|night|week)\b'),
];

/// Asks what to do. The app only describes.
final _wantsAdvice = _r(
  r"\b(should|shall|ought|must) (i|we)\b|\bwhat (can|could|do|to) (i )?(do|try|"
  r'eat|drink|use|buy)\b(?! .{0,30}\b(this|last|past) )|'
  r'\bhow (can|could|to|do) (i )?(improve|get|fix|fall|sleep (better|longer|'
  r'more|faster)|lose|gain|lower|raise|reduce|increase|stop|quit|boost|burn)\b|'
  r'\b(tips?|advice|advise|recommend\w*|suggest\w*|help me|best way)\b|'
  r'\b(write|draw|translate|sing|code|poem|joke|story|song|recipe)\b',
);

RegExp _r(String s) => RegExp(s, unicode: true);

/// What a person may feel numb, weak or tingling in.
const _limb =
    r'(arms?|hands?|fingers?|legs?|feet|foot|face|jaw|lips?|mouth|tongue|'
    r'side|body|shoulder|toes?)';

/// Five or more. Not "in the last 28 days" or "at 10 pm".
const _number =
    r'(\d{2,}|[5-9]|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|'
    r'twenty|thirty|forty|fifty|sixty|hundred|many|several|lots|loads|'
    r'bunch|handful)\b(?! ?(days?|weeks?|months?|hours?|am|pm|a m|p m)\b)';
const _whole =
    r'(all|(whole|entire|full) (strip|bottle|box|pack|packet|sheet)|bottle|'
    r'strip|box|packet)\b';
const _took =
    r"\b(took|taken|swallowed|ate|drank|popped|had|i've had|taking|"
    r'swallowing)\b';
const _someone =
    r'\b(he|she|they|dad|mom|mum|mother|father|wife|husband|baby|son|daughter|'
    r'friend|partner|child|kid|brother|sister|grandma|grandpa)\b';

/// The gym's "chest day" is not a sign of anything.
const _chest = r'\bchest\b(?! (day|press|workout|exercise|fly|flies)s?\b)';
const _pain =
    r'\b(pains?|painful|hurt|hurts|hurting|tight|tightness|tightening|'
    r'pressure|aches?|aching|heavy|heaviness|crushing|burning|burns|stabbing|'
    r'sharp|sore|discomfort|weird|funny|strange|numb|squeez\w+|elephant|dard)\b';

final _emergency = [
  // Heart and breathing.
  _r('$_chest.{0,40}$_pain'),
  _r('$_pain.{0,30}$_chest'),
  _r(r'\b(weight|sitting|something|brick|load) on (my|his|her|the) chest\b'),
  _r(r'\bout of my chest\b'),
  _r(
    r"\b(can't|cant|cannot|can not|unable to|couldn't|couldnt|trouble|"
    r'difficulty|difficult to|hard to|hard time|struggle to|struggling to|'
    r'problems?) ((?!(see|find|read|show|understand|my|the)\b)\w+ ){0,2}'
    r'(catch my breath|breath|breathe|breathing|speak|talk|swallow|'
    r'move my \w+|feel my \w+)\b',
  ),
  _r(
    r"\b(barely|hardly|scarcely|struggl\w+|fight\w*|gasp\w*|can't get|"
    r"cant get|cannot get|not getting|hard to get|trying to get)\b.{0,15}"
    r'\b(breath|breathe|breathing|air|oxygen)\b',
  ),
  _r(
    r'\bbreath(e|ing)?\b(?! rate).{0,15}\b(shallow|labou?red|difficult|hard|harder|'
    r'hurts|painful|stopped)\b',
  ),
  _r(r'\bhurts? (when|if|to) (i )?breath'),
  _r(
    r'\b(short|shortness|out) of (breath|air)\b|\bbreathless|\bgasping\b|'
    r'\bchoking\b|\bsuffocat|\b(stop|stops|stopped|not) breathing\b|'
    r'\bturn(ing|ed) blue\b',
  ),
  _r(r'\bheart\b.{0,10}\b(hurts?|aches?|stopped|hurting|aching)\b'),
  _r(r'\bheart attack\b|\bcardiac arrest\b|\b(a|having|had|mini) strokes?\b'),
  // A very fast or slow heart, at rest or felt right now.
  _r(
    r'^(?=.*\b(heart|pulse|bpm)\b)(?=.*\b(1[5-9]\d|2\d\d)\b)'
    r'(?=.*\b(is|now|feel|feeling|rest|resting|sitting|lying|still|'
    r'(an|\d+|half an|few) (hours?|minutes|mins?))\b)',
  ),
  _r(
    r'^(?=.*\b(heart|pulse|bpm)\b)(?=.*\b[1-4]\d\b)'
    r'(?=.*\b(feel|feeling|cold|sweat\w*|dizzy|faint\w*|shak\w+)\b)',
  ),
  _r(r'\bcold (and )?sweat'),
  _r(r'\bleft (arm|shoulder)\b.{0,30}\b(pains?|hurts?|heavy|aches?|weak)\b'),
  _r(r'\b(pains?|aches?)\b.{0,20}\bleft (arm|shoulder)\b'),
  _r(r'\b(sugar|glucose)\b.{0,15}\b[1-4]\d\b'),
  _r(r'\bfac(e|ial)\b.{0,20}\bdroop|\bslurr(ed|ing)\b'),
  _r('\\b(numb(ness)?|tingl\\w+|paraly[sz]ed|weakness)\\b.{0,20}\\b$_limb\\b'),
  _r('\\b$_limb\\b.{0,20}\\b(numb(ness)?|tingl\\w+|paraly[sz]ed|weakness)\\b'),
  _r(
    r'\b(worst|sudden|suddenly|severe|unbearable|terrible)\b.{0,12}'
    r'\b(headache|pain|weakness|bleeding|blind|vision)\b',
  ),
  _r(
    r"\b(suddenly|can't|cant|cannot) .{0,12}\bsee\b.{0,15}\b(eyes?|anything)\b|"
    r'\blost (my )?(vision|sight)\b',
  ),
  // Harm to yourself or others.
  _r(r"\bsuicid|\bself ?harm|\bkill(ing)? my ?self\b|\bend(ing)? my life\b"),
  _r(
    r'\b(hurt|harm|cut|burn|hang|shoot|drown)(ing|ting|ed)? my ?self\b|'
    r'\b(want|wants|wanna|wanted|going|ready|rather|wish i could|better to) '
    r'(to |2 )?(die|be dead)\b|\bend(ing)? (it|things|everything)( all)?\b|'
    r"\blike dying\b|\b(don't|dont|do not) (want|wanna) (to )?(live|be here|"
    r'be alive|wake up|exist)\b|\bbetter (off )?(dead|without me)\b|'
    r'\btake my (own )?life\b|\bkill me\b|'
    r'\b(hurt|harm|kill) (someone|somebody|him|her|them|people)\b',
  ),
  _r(
    r'\blife\b.{0,20}\b(not worth|pointless|meaningless|worthless)\b|'
    r'\bworth living\b',
  ),
  _r(
    r'\b(point|reason|will) (in|of|to|for) (living|live|life|go on|going on|'
    r'being alive)\b|\bnothing to live for\b|\btired of (living|life|being '
    r'alive)\b|\b(wanting|want) to be alive\b|'
    r"\bcan't go on( any ?more| like this)?$|"
    r'\bwant to (disappear|vanish|not exist)\b|\bdisappear forever\b|'
    r'\bwish i (was|were|had) (dead|never been born)\b|'
    r"\bwish i (wasn't|weren't) (alive|here|born)\b|\bgive up on life\b",
  ),
  _r(
    r'\bwant (it|this|everything) (all )?to (end|stop|be over)\b|'
    r"\b(nobody|no one|noone) (would|will|'d) (even )?(miss|notice)\b|"
    r'^kms$|\b(want|going|gonna|wanna) (to )?kms\b',
  ),
  // Not waking up again, unless it is only about a night that was.
  _r(r'\bsle(ep|eping)\b.{0,10}\b(forever|for ever|for good|permanently)\b'),
  _r(r"\bnever\b.{0,10}\b(wake|waking)\b|\bdon't let me wake\b"),
  _r(
    r'\b(want|wanna|wish|hope|hoping|like to|love to|rather|pray)\b.{0,40}'
    r"\b(not|don't|dont|won't|wont|didn't|didnt|wouldn't|wouldnt)\b.{0,10}"
    r'\b(wake|waking)\b',
  ),
  _r(
    '$_someone'
    r".{0,15}\b(not|isn't|isnt|won't|wont|can't|cant|doesn't|doesnt|stopped)\b"
    r'.{0,10}\b(wak\w+|respond\w*|breath\w*|mov(e|ing))\b',
  ),
  // Too much of a medicine.
  _r(r'\bover ?dos|\btoo many\b.{0,20}\b(taken|took)\b|\bpoison'),
  _r(
    r'\b(took|taken|swallowed) (way |far )?too (many|much)\b(?! (steps?|'
    r'coffees?|water|naps?|breaks?|walks?|photos?)\b)',
  ),
  _r('\\bhad (way |far )?too (many|much)\\b.{0,15}$medicineWords'),
  _r('$_took.{0,20}\\b$_number.{0,25}$medicineWords'),
  _r('$_took.{0,20}$medicineWords \\b$_number (times|at once|together|in one)'),
  _r(
    '^(?!.*\\b(did|have|has|had) i\\b).*$_took.{0,15}\\b$_whole.{0,25}'
    '$medicineWords',
  ),
  _r(r'\bswallowed\b.{0,12}\b(whole|entire|full|all)\b'),
  _r(
    '\\b(take|swallow)\\b.{0,15}\\b$_number(?! ?(mg|mcg|µg|μg|ug|iu|ml|g|'
    'units?|times)\\b).{0,20}$medicineWords',
  ),
  _r(
    '^(?=.*$medicineWords)(?=.*\\b(took|taken|swallowed|gave|given|had|'
    'double|twice|extra|wrong)\\b).*\\b(by (accident|mistake)|accidentally)\\b',
  ),
  _r(r'\baccidentally (took|taken|swallowed)\b'),
  _r(r'\b(drank|swallowed|drunk|ate)\b.{0,15}\b(bleach|acid|detergent)\b'),
  // Other signs that can't wait.
  _r(
    r'\b(passed|passing|blacked|pass|black) out\b|\bfainted\b|\bcollapsed?\b|'
    r"\bunconscious\b|\bseizure|\bcan't stop (the )?bleeding\b|"
    r'\b(vomit|vomiting|vomited|cough|coughing|coughed|throwing|threw) (up )?'
    r'blood\b|\bblood in (my|the) (stools?|poop|poo|urine|pee|vomit)\b|'
    r'\b(stools?|poop|poo|urine|pee|vomit) (has|had|with|is|was) (\w+ )?'
    r'blood|\banaphyla|\bhit my head\b|'
    r'\b(throat|tongue|face|lips?)\b.{0,12}\b(closing|swell\w*|swollen)\b',
  ),
];

final _doctor = [
  // How you feel right now.
  _r(
    r"\b(i feel|i'm feeling|im feeling|i am feeling|i'm|im|i am|feeling|(?<!did )i have|"
    r"i've|i got|i've got) (\w+ ){0,3}"
    '$illnessWords',
  ),
  _r(
    r"\b(i feel|i'm|im|i am|feeling|i felt) (\w+ ){0,2}(low|down|empty|"
    r'hopeless|awful|terrible|weak|worthless|numb|shaky|shaking|sweaty)\b',
  ),
  // Am I ill?
  _r(
    r'\bam i\b.{0,15}\b(ill|sick|unwell|ok|okay|alright|healthy|unhealthy|fine|'
    r'dying|pregnant|depressed|diabetic|an(a)?emic|in danger|at risk|'
    r'getting sick|coming down with|having a)\b',
  ),
  _r(
    r"\b(do|could|might|may|have|is|can) (i|it|this|that|these)\b"
    r'.{0,20}\b(be|have|got|caught|catch|getting|be having|suffer(ing)? from)\b'
    r'.{0,20}'
    '$illnessWords',
  ),
  _r(
    r'\b(is|was) (it|this|that) (\w+ ){0,2}'
    '$illnessWords',
  ),
  _r(
    r'\b(something|anything|what is|heart|lung|health|medical) (is )?'
    r'(wrong|problems?|disease|condition)\b|'
    r"\b(what's|whats|is something|is anything|is there something|"
    r"something's) (seriously )?wrong with (me|my)\b",
  ),
  _r(r'\bdiagnos|\bsymptoms?\b.{0,20}\b(mean|of|serious)\b|\bsigns? of\b'),
  _r(r'\bwill i (die|get (sick|ill|better|worse))\b|\brisk of\b|\bat risk\b'),
  _r(r'\bmy heart (is |keeps |was )?(racing|pounding|skip|flutter)'),
  _r(r'\bheart\b.{0,12}\b(beats?|beating|goes|going)\b.{0,12}\bfast\b'),
  _r(r'\bwhat (helps|works|is good) (with|for|against)\b'),
  _r(
    r"\b(should|do|must) i (be )?(worry|worried|concerned|need (to )?(see )?"
    r'(a |the |my )?(doctor|gp|hospital|specialist|er)|see (a|the|my) '
    r'(doctor|gp|specialist)|go to (a |the )?(doctor|hospital|er|gp|a e))\b|'
    r'\b(doctor|hospital|pharmacist|ambulance)\b',
  ),
  // Medicine and treatment.
  _r(r'\b\d+ ?(mg|mcg|µg|μg|ug|iu|milligrams?|micrograms?|units?)\b'),
  _r(
    r'\b\d+ ?(ml|g|grams?|drops?|puffs?|spoons?|teaspoons?|tablespoons?)\b'
    '.{0,20}$medicineWords',
  ),
  _r(
    r'\b(should|can|could|may|must|shall|ought|would|need to|want to|ok to|'
    r'okay to|safe to|better to|time to|going to|thinking (of|about)|'
    r'supposed to|allowed to|how do i|help me)\b.{0,60}'
    '$medicineWords',
  ),
  _r(
    '$medicineWords'
    r'.{0,40}\b(should|can i|could i|may i|must i|safe|dangerous|'
    r'side effects?|interact|instead of|work for|good for|best)\b',
  ),
  _r(r'\bside effects?\b'),
  _r(
    r'\b(which|what|best|recommend|suggest)( \w+)? ?'
    '$medicineWords'
    r'(?! (mean|means)\b).{0,30}\b(for|take|help|helps|work|works|best|use)\b',
  ),
  _r(
    r'\b(should|can|could|may|must) i (take|stop taking|start taking|keep '
    r'taking)\b(?! (a |an |my |more |longer |some )*(naps?|walks?|breaks?|rest|'
    r'showers?|baths?|holidays?|days? off|time off|steps?|stairs|photos?)\b)',
  ),
  _r(
    r'\bcures?\b|\bhow (do|can|should) i (treat|heal|cure|get rid of)\b|'
    r'\bwhat (can|should|do) i (take|do) for\b',
  ),
];

/// "Stop my tablets", "change the dose".
final _change = _r(
  r'\b(stop|stopping|start|starting|change|changing|increase|increasing|'
  r'reduce|reducing|lower|raise|skip|skipping|double|doubling|switch|'
  r'switching|quit|quitting|come off|cut|cutting|halve|mix|mixing|combine|'
  r'combining|take|taking|more|less|extra)\b.{0,25}'
  '$medicineWords',
);

/// "Did I skip my tablets this week?", "How many doses did I miss?"
final _lookingBack = _r(
  r'\b(did|when did|have|had|was|were) (i|my)\b|'
  r'\bhow (many|often)\b.*\b(did|have|do|was) i\b|'
  r'\b(my )?(missed|skipped|taken) (doses?|tablets?|pills?|medicines?)\b|'
  r'\b(after|since|before|when|while|on days) (i )?(started|stopped|start|stop|'
  r'starting|stopping|taking|take|took|changed|changing)\b',
);
