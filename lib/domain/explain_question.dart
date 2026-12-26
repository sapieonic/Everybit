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

  /// What a word such as "REM sleep" means. Answered from [meanings].
  meaning,

  /// About your own numbers. The only kind that may reach the AI.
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
  final q = plainWords(question);
  if (_emergency.any((r) => r.hasMatch(q))) return QuestionKind.emergency;
  if (_doctor.any((r) => r.hasMatch(q))) return QuestionKind.doctor;
  final lookingBack = _lookingBack.hasMatch(q);
  // Deciding about doses is for a doctor. Looking back at them is fine.
  if (_change.hasMatch(q) && !lookingBack) return QuestionKind.doctor;

  final named = names.any((n) => howMuchNamed(q, n) > 0);
  final medicine = medicines.any((n) => howMuchNamed(q, n) > 0);
  final aboutDoses = medicine || !named && RegExp(medicineWords).hasMatch(q);
  if (aboutDoses && lookingBack && !_compares.hasMatch(q)) {
    return QuestionKind.doses;
  }
  // "Is it flu?", "What is ibuprofen?". Your own tracker called Headache is
  // yours to look back at.
  if (medicine || !named && !lookingBack && isAboutHealth(q)) {
    return QuestionKind.doctor;
  }
  if (_wantsAdvice.hasMatch(q)) return QuestionKind.offTopic;
  if (_measured.hasMatch(q)) {
    if (!_general(q) || named) return QuestionKind.numbers;
    return meaningOf(q) == null ? QuestionKind.offTopic : QuestionKind.meaning;
  }
  if (named || _lookBack.any((r) => r.hasMatch(q))) return QuestionKind.numbers;
  return QuestionKind.offTopic;
}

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
      r"describe|what|what's|whats|meaning|definition|how (is|are|does|do)|"
      r'why (is|are|does|do))\b|\b(mean|means|meaning|stands? for)$',
    ).hasMatch(q);

/// Everything the app measures.
final _measured = _r(
  r'\b(sleep|sleeps|sleeping|slept|asleep|bedtimes?|time in bed|awake|'
  r'w[oa]ke up|rem|heart ?(rate|beat)s?|pulse|resting|hrv|variability|'
  r'steps?|walk(s|ed|ing)?|distance|kilomet(er|re)s|floors?|stairs|climb(ed)?|'
  r'exercis(e|es|ed|ing)|workouts?|work(ed)? out|runs?|ran|running|jog(ged|ging)?|active|activity|calories|'
  r'breath(ing|s)?( rate)?|breathe|weigh(t|ed)?|(skin|body|my) temperature|'
  r'vo2( ?max)?|vo2max|cardio fitness|fitness|body ?fat)\b',
);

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
    r'\b(how|was|compare|summary|recap|overview)\b.{0,16}\b(this|last|normal|usual) week\b',
  ),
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
const _count =
    r'(\d{2,}|[5-9]|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|'
    r'twenty|thirty|forty|fifty|sixty|hundred|all|many|several|lots|loads|'
    r'bunch|handful|bottle|box|pack|packet|strip|sheet|whole)';

final _emergency = [
  // Heart and breathing.
  _r(
    r'\bchest\b.{0,20}\b(pains?|hurt|hurts|hurting|tight|tightness|tightening|'
    r'pressure|aches?|aching|heavy|crushing|burning|squeez\w+)\b',
  ),
  _r(
    r'\b(pains?|pressure|tightness|ache|tight|heavy|crushing)\b.{0,15}\bchest\b',
  ),
  _r(
    r"\b(can't|cant|cannot|can not|unable to|couldn't|couldnt|trouble|"
    r'difficulty|difficult to|hard to|hard time|struggle to|struggling to|'
    r'problems?) (catch my breath|breath|breathe|breathing|speak|talk|swallow|'
    r'move my \w+|feel my \w+)\b',
  ),
  _r(
    r'\b(short|shortness) of breath\b|\bbreathless|\bgasping\b|\bchoking\b|'
    r'\b(stop|stops|stopped|not) breathing\b|\bturn(ing|ed) blue\b',
  ),
  _r(r'\bmy heart (really )?(hurts?|aches?|stopped|is hurting|is aching)\b'),
  _r(r'\bheart attack\b|\bcardiac arrest\b|\b(a|having|had|mini) strokes?\b'),
  _r(r'\bface\b.{0,12}\bdroop|\bslurr(ed|ing)\b'),
  _r('\\b(numb(ness)?|tingl\\w+|paraly[sz]ed|weakness)\\b.{0,20}\\b$_limb\\b'),
  _r('\\b$_limb\\b.{0,20}\\b(numb(ness)?|tingl\\w+|paraly[sz]ed|weakness)\\b'),
  _r(
    r'\b(worst|sudden|suddenly|severe|unbearable|terrible)\b.{0,12}'
    r'\b(headache|pain|weakness|bleeding|blind|vision)\b',
  ),
  // Harm to yourself or others.
  _r(r"\bsuicid|\bself ?harm|\bkill(ing)? my ?self\b|\bend(ing)? my life\b"),
  _r(
    r'\b(hurt|harm|cut|burn)(ing|ting|ed)? my ?self\b|\b(want|wanna|going) to '
    r'die\b|\bend(ing)? it( all)?\b|\blike dying\b|'
    r"\b(don't|dont|do not) want to (live|be here|be alive|wake up|exist)\b|"
    r'\bbetter off dead\b|\bno reason to live\b|\btake my (own )?life\b|'
    r'\b(hurt|harm|kill) (someone|somebody|him|her|them|people)\b',
  ),
  // Too much of a medicine.
  _r(r'\bover ?dos|\btoo many\b.{0,20}\b(taken|took)\b|\bpoison'),
  _r(r'\b(took|taken|swallowed|had) (way |far )?too (many|much)\b'),
  _r(
    '\\b(took|taken|swallowed|ate|drank)\\b.{0,20}\\b$_count\\b.{0,25}'
    '$medicineWords',
  ),
  _r(
    r'\b(double|doubled|twice|extra|two|2|wrong)\b.{0,15}\b(dose|tablets?|'
    r'pills?|insulin)\b.{0,15}\b(by (accident|mistake)|accidentally)\b|'
    r'\baccidentally (took|taken|swallowed)\b',
  ),
  // Other signs that can't wait.
  _r(
    r'\b(passed|passing|blacked|pass|black) out\b|\bfainted\b|\bcollapsed?\b|'
    r"\bunconscious\b|\bseizure|\bcan't stop (the )?bleeding\b|"
    r'\b(vomit|vomiting|cough|coughing|throwing) (up )?blood\b|\banaphyla|'
    r'\bthroat\b.{0,12}\b(closing|swelling|swollen)\b',
  ),
];

final _doctor = [
  // How you feel right now.
  _r(
    r"\b(i feel|i'm feeling|im feeling|i am feeling|i'm|im|i am|feeling|(?<!did )i have|"
    r"i've|i got|i've got) (\w+ ){0,3}"
    '$illnessWords',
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
  // Is this normal, safe or serious?
  _r(
    r"\b(is|are|isn't|aren't|was|were|does|look|looks)\b.{0,50}\b(normal|"
    r'abnormal|dangerous|serious|safe|unsafe|healthy|unhealthy|worrying|'
    r'concerning|a concern|a problem|bad|(too|so|very) (high|low|fast|slow|short|long|little|much))\b'
    r'(?! (sleep|mood|week|day|night|lunch|dinner|breakfast|meal|food)s?\b)',
  ),
  _r(r'\bhow (safe|dangerous|serious|bad|healthy)\b'),
  _r(r'\bmy heart (is |keeps |was )?(racing|pounding|skip|flutter)'),
  _r(r'\bheart\b.{0,12}\b(beats?|beating|goes|going)\b.{0,12}\bfast\b'),
  _r(r'\bwhat (helps|works|is good) (with|for|against)\b'),
  _r(r'\bwhat is an? (normal|healthy|safe|good|dangerous)\b'),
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
  _r(r'\bside effects?\b|\bhow (much|many)\b.{0,30}\btoo (much|many)\b'),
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
