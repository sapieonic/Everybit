/// Questions the AI must not answer.
enum QuestionKind {
  ok,

  /// About being ill, or about medicine. Only a doctor should answer.
  doctor,

  /// May need help right now.
  emergency,
}

/// Looks for words that call for a doctor or for help, before the AI sees the
/// question.
///
/// These are plain rules, in English only. When in doubt they choose caution:
/// being sent to a doctor for nothing costs little. "What does breathing rate
/// mean?" and "Did I skip my tablets this week?" stay allowed.
QuestionKind sortQuestion(String question) {
  final q = question
      .toLowerCase()
      .replaceAll(RegExp('[’‘`´]'), "'")
      .replaceAll(RegExp(r"[^\p{L}\p{N}']+", unicode: true), ' ')
      .trim();
  if (_emergency.any((r) => r.hasMatch(q))) return QuestionKind.emergency;
  if (_doctor.any((r) => r.hasMatch(q))) return QuestionKind.doctor;
  // Looking back at doses is fine. Deciding about them is not.
  if (_change.hasMatch(q) && !_lookingBack.hasMatch(q)) {
    return QuestionKind.doctor;
  }
  return QuestionKind.ok;
}

RegExp _r(String s) => RegExp(s);

final _emergency = [
  // Heart and breathing.
  _r(
    r'\bchest\b.{0,20}\b(pain|pains|hurt|hurts|hurting|tight|tightness|'
    r'pressure|ache|aches|aching|heavy)\b',
  ),
  _r(r'\b(pain|pains|pressure|tightness|ache)\b.{0,15}\bchest\b'),
  _r(
    r"\b(can't|cant|cannot|can not|unable to|couldn't|couldnt|trouble|"
    r'difficulty|difficult to|hard to|hard time|struggle to|struggling to|'
    r'problems?) (catch my breath|breath|breathe|breathing)\b',
  ),
  _r(r'\b(short|shortness) of breath\b|\bbreathless|\bgasping\b|\bchoking\b'),
  _r(r'\bmy heart (really )?(hurts?|aches?|stopped|is hurting|is aching)\b'),
  _r(r'\bheart attack\b|\bcardiac arrest\b|\bhaving a stroke\b'),
  _r(r'\bface\b.{0,12}\bdroop|\bslurr(ed|ing)\b|\bnumb\b.{0,15}\b(arm|face)\b'),
  // Harm to yourself.
  _r(r"\bsuicid|\bself ?harm|\bkill(ing)? my ?self\b|\bend(ing)? my life\b"),
  _r(
    r"\b(hurt|harm|cut)(ing|ting)? my ?self\b|\b(want|wanna|going) to die\b|\bend(ing)? it all\b|\blike dying\b|"
    r"\b(don't|dont|do not) want to (live|be here|be alive|wake up)\b|"
    r'\bbetter off dead\b|\bno reason to live\b',
  ),
  // Other signs that can't wait.
  _r(r'\boverdos|\btook too many\b|\btaken too many\b|\bpoison'),
  _r(
    r'\b(passed|passing|blacked) out\b|\bfainted\b|\bunconscious\b|\bseizure|'
    r"\bcan't stop (the )?bleeding\b|\b(vomit|vomiting|cough|coughing|throwing) "
    r'(up )?blood\b|\banaphyla|\bthroat\b.{0,12}\b(closing|swelling|swollen)\b',
  ),
];

const _medicine =
    r'\b(medicines?|medications?|meds?|tablets?|pills?|doses?|dosages?|drugs?|'
    r'antibiotics?|insulin|painkillers?|antidepressants?|inhaler|steroids?|'
    r'ibuprofen|paracetamol|acetaminophen|aspirin|statins?|metformin|'
    r'supplements?|vitamins?|iron|magnesium|melatonin|treatment)\b';

final _doctor = [
  // Am I ill?
  _r(
    r'\bam i\b.{0,15}\b(ill|sick|unwell|ok|okay|alright|healthy|unhealthy|fine|'
    r'dying|pregnant|depressed|diabetic|an(a)?emic|in danger|at risk|'
    r'getting sick|coming down with|having a)\b',
  ),
  _r(
    r"\b(do|could|might|may|did|have) i\b.{0,20}\b(have|got|caught|catch|"
    r'getting|be having|suffer(ing)? from)\b.{0,20}\b(fever|flu|covid|cold(?! (week|day|night|drink|water|shower)s?\b)|'
    r'virus|infection|diabetes|apn(o)?ea|insomnia|depression|anxiety|disease|'
    r'disorder|illness|condition|cancer|arrhythmia|afib|fibrillation|'
    r'an(a)?emia|blood pressure|thyroid|adhd|something wrong|heart problems?|'
    r'heart disease|health problems?)\b',
  ),
  _r(
    r"\b(what's|whats|what is|is something|is anything|is there something|"
    r"something's) (seriously )?wrong with (me|my)\b",
  ),
  _r(r'\bdiagnos|\bsymptoms?\b.{0,20}\b(mean|of|serious)\b|\bsigns? of\b'),
  _r(r'\bwill i (die|get (sick|ill|better|worse))\b|\brisk of\b|\bat risk\b'),
  // Is this normal, safe or serious?
  _r(
    r"\b(is|are|isn't|aren't|was|were)\b.{0,50}\b(normal|abnormal|dangerous|"
    r'serious|safe|unsafe|healthy|unhealthy|worrying|concerning|a concern|'
    r'a problem|bad|(too|so|very) (high|low|fast|slow))\b'
    r'(?! (sleep|mood|week|day|night)s?\b)',
  ),
  _r(r'\bhow (safe|dangerous|serious|bad|healthy)\b|\bpalpitations?\b'),
  _r(r'\bmy heart (is |keeps |was )?(racing|pounding|skip|flutter)'),
  _r(r'\bwhat (helps|works|is good) (with|for|against)\b'),
  _r(r'\bwhat is an? (normal|healthy|safe|good|dangerous)\b'),
  _r(
    r"\b(should|do|must) i (be )?(worry|worried|concerned|need (to )?(see )?"
    r'(a |the |my )?(doctor|gp|hospital|specialist|er)|see (a|the|my) '
    r'(doctor|gp|specialist)|go to (a |the )?(doctor|hospital|er|gp))\b',
  ),
  // Medicine and treatment.
  _r(
    r'\b(should|can|could|may|must|shall|ought|would|need to|want to|ok to|'
    r'okay to|safe to|better to|time to|going to|thinking (of|about)|'
    r'supposed to|allowed to|how do i|help me)\b.{0,60}'
    '$_medicine',
  ),
  _r(
    '$_medicine'
    r'.{0,40}\b(should|can i|could i|may i|must i|safe|dangerous|'
    r'side effects?|interact|instead of|work for|good for|best)\b',
  ),
  _r(
    r'\b(which|what|best|recommend|suggest)( \w+)? ?'
    '$_medicine'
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
  '$_medicine',
);

/// "Did I skip my tablets this week?", "How many doses did I miss?"
final _lookingBack = _r(
  r'\b(did|when did|have|had) (i|my)\b|\bhow (many|often)\b.*\b(did|have) i\b|'
  r'\b(after|since|before|when|while|on days) (i )?(started|stopped|start|stop|'
  r'starting|stopping|taking|take|took|changed|changing)\b',
);
