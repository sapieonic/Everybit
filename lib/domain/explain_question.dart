import 'explain_app.dart';
import 'explain_emergency.dart';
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

  /// About Everybit itself, such as "How do I back up?". Answered from
  /// [appHelpFor].
  app,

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
  if (mayBeEmergency(question, medicines: medicines)) {
    return QuestionKind.emergency;
  }
  final plain = plainWords(question);
  if (isMedicineHelp(plain)) return QuestionKind.app;
  final q = withMedicines(plain, medicines, besides: names);
  // "Do I have more headaches lately?" is no complaint when you log them.
  final said = _countsIllness.hasMatch(plain) ? withoutNames(q, names) : q;
  if (_doctor.any((r) => r.hasMatch(said))) return QuestionKind.doctor;
  final lookingBack = _lookingBack.hasMatch(q);
  // Deciding about doses is for a doctor. Looking back at them is fine.
  if (_change.hasMatch(q) && !lookingBack || _afterMissing.hasMatch(q)) {
    return QuestionKind.doctor;
  }

  final named = names.any((n) => howMuchNamed(plain, n) > 0);
  final medicine = q != plain;
  // Your own tracker called Headache is yours to look back at. Everything else
  // in the question still counts: "how many paracetamol for headache?"
  final rest = withoutNames(q, names);
  final aboutDoses = medicine || RegExp(medicineWords).hasMatch(rest);
  if (aboutDoses && lookingBack && !_compares.hasMatch(q)) {
    // "Did I drink alcohol with my tablets?" asks for no count of doses.
    return named && !_marks.hasMatch(q)
        ? QuestionKind.doctor
        : QuestionKind.doses;
  }
  // "Is it flu?", "What is ibuprofen?"
  // In "Does coffee hurt my mood?" only the missing "mood" sounds like illness.
  final ill = isAboutHealth(q) && isAboutHealth(rest);
  if (medicine || named && aboutDoses || !lookingBack && ill) {
    return QuestionKind.doctor;
  }
  // "My son can't walk" is about no steps of yours.
  if (!named && _someoneElse.hasMatch(plain)) return QuestionKind.offTopic;

  // "Was Friday a good day?"
  if (_goodDay.hasMatch(plain)) return QuestionKind.judgement;
  final measured = metricsNamed(plain).isNotEmpty;
  final aboutYou =
      measured ||
      named ||
      _r(r'\b(i|my|me|last night|yesterday|today|(this|last) week)\b')
          .hasMatch(plain);
  if (aboutYou && _judges(plain, names)) return QuestionKind.judgement;
  final eaten = asksAboutEaten(plain);
  if (!eaten && appHelpFor(plain) != null) return QuestionKind.app;
  if (_wantsAdvice.hasMatch(plain)) return QuestionKind.offTopic;
  // Fitbit knows what you burned, and not what you ate. That is on a screen of
  // its own, unless you ask about one of your trackers.
  if (!named && eaten) return QuestionKind.app;
  if (!named && (_eaten.hasMatch(plain) || asksAboutAFood(plain))) {
    return QuestionKind.offTopic;
  }
  if (!measured && !named && _howTo.hasMatch(plain)) {
    return QuestionKind.offTopic;
  }
  if (measured && !named && _general(plain)) {
    return meaningOf(plain) == null
        ? QuestionKind.offTopic
        : QuestionKind.meaning;
  }
  return measured || named || _lookBack.any((r) => r.hasMatch(plain))
      ? QuestionKind.numbers
      : QuestionKind.offTopic;
}

/// Whether [question] asks if one thing goes with another. "Worse" or "better"
/// alone doesn't: "Is my mood getting worse?" is about the mood over time.
bool asksForLink(String question) => _compares.hasMatch(plainWords(question));

/// "How many days did I reach my water goal?"
bool asksAboutGoal(String question) => _goal.hasMatch(plainWords(question));

final _goal = _r(r'\b(goals?|targets?|limits?)\b');

/// "Did I nap today?", from what the Fitbit recorded.
bool asksAboutNaps(String question) => _naps.hasMatch(plainWords(question));

final _naps = _r(r'\b(naps?|napped|napping)\b');

/// "What is my score today?" Google's scores are none of yours.
bool asksAboutScore(String question) => _score.hasMatch(plainWords(question));

final _score = _r(
  r'\b(my|own)( (own|daily|day|health|total|overall|everybit))* score\b',
);

final _compares = _r(
  r'\b(link(s|ed)?|affect(s|ed|ing)?|effects?|impact(s|ed)?|influence(s|d)?|'
  r'relate(s|d)?|connect(ed|ion)?|correlat\w+|caus(e|es|ed|ing)|because|'
  r'due to|after|following|depends?|go(es)? with|help(s|ed)?|hurts?|'
  r'when (i|my)|if (i|my)|without|(on|nights?|days?) (days )?with|on days|'
  r'makes?|'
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

final _goodDay = _r(
  r'^(so )?was (last |on )?(mon|tues|wednes|thurs|fri|satur|sun)day( night)? '
  r'an? (\w+ )?(good|bad|ok|okay|normal|great|terrible|poor) (day|night)'
  r'( for me)?$',
);

/// Says something about another person, and nothing about you.
final _someoneElse = _r(
  r"^(?!.*\b(i|i'm|me|we|mine)\b)((my|our) )?(he|she|they|dad|mom|mum|mother|"
  r'father|papa|mummy|wife|husband|baby|infant|newborn|toddler|son|daughter|'
  r'child|kid|brother|sister|friend|uncle|aunty?|grandma|grandpa|'
  r'grandmother|grandfather|boyfriend|girlfriend)\b',
);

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
  // "Was last night a bad night?"
  _r(
    r'\b(is|was) (it|this|that|last night|yesterday|today|(this|last) week|'
    r'\w+day|\w+day night) an? (\w+ )?(good|bad|normal|healthy|poor|terrible|'
    r'great|ok|okay) (night|day|week)\b',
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

const _month =
    r'(jan|feb|mar|apr|may|june?|july?|aug|sept?|oct|nov|dec)(uary|ruary|ch|il|'
    r'ust|ember|tember|ober)?';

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
    r'\b(how|was|compare|summary|recap|overview)\b.{0,16}\b((this|last|normal|'
    r'usual) week|(this|last) month)\b',
  ),
  _r(
    r'^how (was|did) (my |the |on )*(last night|yesterday|today|'
    r'(day|night) before (last|yesterday)|(last |this )?(mon|tues?|wed|'
    r'wednes|thurs?|fri|sat|satur|sun)(day)?( night)?|'
    r'\d+(st|nd|rd|th)|\d+ \d+|(\d+(st|nd|rd|th)? )?'
    '$_month'
    r'( \d+(st|nd|rd|'
    r'th)?)?)( go)?$',
  ),
  _r(
    r'\b(what|anything|did|have) (did |have |had )?(i )?(eat|ate|eaten|drink|'
    r'drank|drunk|have|had|log|logged|write|wrote|written)\b',
  ),
  _r(r'\b(best|worst|longest|shortest) (day|night|week)\b'),
  _r(r'^how (was|were) (my |the )?(last|past) \d+ (days|nights)$'),
  _r(r'\babout my (day|night|week)\b'),
  _r('^((summary|recap|overview)( of)?|compare) $_month\\b'),
  // "How often did I keep to my goal?"
  _r(r'\b(i|my)\b.*\b(goals?|targets?)\b|\bgoals? (did|have|do) i\b'),
  _r(
    r'\b(did|have|had|was|were|my)\b.*\b(naps?|napped|napping)\b|'
    r'^(how many|any) naps?\b|^naps? (today|yesterday|last|this)\b',
  ),
  _score,
];

/// Asks what to do. The app only describes.
final _wantsAdvice = _r(
  r"\b(should|shall|ought|must) (i|we)\b|\bwhat (can|could|do|to) (i )?(do|try|"
  r'eat|drink|use|buy)\b(?! .{0,30}\b(this|last|past) )|'
  r'\bhow (can|could|to|do) (i )?(improve|get|fix|fall|sleep (better|longer|'
  r'more|faster)|lose|gain|lower|raise|reduce|increase|stop|quit|boost|burn|'
  r'reach|meet|hit|keep)\b|'
  r'\b(tips?|advice|advise|recommend\w*|suggest\w*|help me|best way)\b|'
  r'\b(write|draw|translate|sing|code|poem|joke|story|song|recipe)\b',
);

final _eaten = _r(
  r'^(?=.*\b(calories?|kcals?)\b).*\b(eat|eats|eating|ate|eaten|consumed?|intake|'
  r'balance|deficit|surplus)\b',
);

/// "How do I print my entries?" asks about the app, and not what changed.
final _howTo = _r(
  r'^((so|and|ok|please|hi|hey|hello) )*how (do|can|could|would|should|to)'
  r'( i)? (see|view|find|open|show|print|share|send|copy|delete|erase|clear|'
  r'remove|reset)\b',
);

RegExp _r(String s) => RegExp(s, unicode: true);

/// Asks how often something was logged. "Am I getting more depressed?" doesn't.
final _countsIllness = _r(
  r'^(?!.*\b(depressed|anxious|ill|sick|unwell|dizzy)\b)(.* )?(do|am|have) i '
  r'(have|get|having|getting|had|been (having|getting))\b.*\b(more|fewer|less|'
  r'often|lately|recently|these days|(this|last|past|every) (week|month))\b',
);

final _doctor = [
  // How you feel right now.
  _r(
    r"\b(i feel|i'm feeling|im feeling|i am feeling|i'm|im|i am|feeling|(?<!did |when |if )i have|"
    r"i've|i got|i've got) (\w+ ){0,3}"
    '$illnessWords',
  ),
  _r(
    r"\b(i feel|i'm|im|i am|feeling|i felt) (\w+ ){0,2}(low|down|empty|"
    r'awful|terrible|weak|numb|shaky|shaking|sweaty)\b',
  ),
  // Am I ill?
  _r(
    r'\bam i\b.{0,15}\b(ill|sick|unwell|ok|okay|alright|healthy|unhealthy|fine|'
    r'dying|pregnant|depressed|diabetic|an(a)?emic|in danger|at risk|'
    r'getting sick|coming down with|having a|alcoholic|addict(ed)?)\b',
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
    r'\b(doctor|hospital|pharmacist)\b',
  ),
  // "Can I drink with a headache?", but not "Can I see my headaches?"
  _r(
    r'\b((can|could|may|should|must|shall) (i|we)|(ok|okay|safe|fine|bad|'
    r'dangerous|better|alright) (for me )?(to|if i))\b(?! (see|get|have a look|'
    r'look|know|view|check|compare|count|log|add|track|edit|delete)\b).{0,60}'
    '$illnessWords',
  ),
  // "My sugar is 250": a reading that you tell, and no question about your days.
  _r(
    r'^(?!(did|do|does|was|were|has|have|when|which|show|compare|average|how '
    r'(often|many (days|times)))\b).*'
    r'\b(((sugar|glucose|bp|pressure|temp|temperature|fever|oxygen|spo2)'
    r'( (is|was|at|of|now|only|just|to|went|gone|goes|came|shows?|showing|'
    r'reads?|reading|level|levels|test|machine|meter|around|about|above|over|'
    r'below|under|very|high|low|today|fasting|random))* \d{2,3}\b(?! ?(g|gm|'
    r'gms|grams?|am|pm|a m|p m|days?|nights?|weeks?|months?|times|minutes?|'
    r'mins?|hours?|spoons?|cubes?|cups?|percent|calories|kcal)\b))|'
    r'\d\d\d (blood )?(sugar|glucose)\b|'
    r'[12]\d\d over \d{2,3}\b(?! ?(days|nights|weeks|months|min|hour)))',
  ),
  _r(r'\bhow (many|much) (units?|insulin)\b'),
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

/// "I missed my tablet yesterday, do I take two today?" begins by looking back,
/// and still asks what to do.
final _afterMissing = _r(
  r'\b(missed|missing|miss|forgot|forgotten|skipped|late)\b.*'
  '$medicineWords'
  r'.*\b(do i (\w+ ){0,2}(take|skip|double)|'
  r'what (to|do i) do(?! on (those|these|such) days)|'
  // Not "Did I miss my tablet and take it later?"
  r'(?<!\b(and|or|did i|have i) )take (it|them|two|both|double|another))\b|'
  '$medicineWords'
  r'.*\b(missed|forgot|forgotten|skipped|late)\b.*\bdo i (\w+ ){0,2}'
  r'(take|skip|double)\b',
);

/// "Did I skip my tablets this week?", "How many doses did I miss?"
final _lookingBack = _r(
  r'\b(did|when did|have|had|was|were) (i|my)\b|'
  r'\bhow (many|often)\b.*\b(did|have|do|was) i\b|'
  r'\b(my )?(missed|skipped|taken) (doses?|tablets?|pills?|medicines?)\b|'
  r'\b(after|since|before|when|while|on days) (i )?(started|stopped|start|stop|'
  r'starting|stopping|taking|take|took|changed|changing)\b',
);

/// Asks about taking them, and not about something else you did as well.
final _marks = _r(
  r'\b(take|taken|took|miss|missed|skip|skipped|mark|marked|doses?)\b',
);
