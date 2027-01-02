/// A screen that an answer about the app can open.
enum AppPlace { today, add, trackers, medicines, score, data, calories }

/// A short answer about Everybit itself.
typedef AppHelp = ({String title, String text, AppPlace? place});

/// Finds the answer to a question about the app, such as "How do I back up?",
/// or null. [q] must be in plain words, and must have been sorted for
/// emergencies, doctors and medicine before.
///
/// Written by hand, like the meanings: this way every answer is true, and it
/// works on phones without AI. When a screen changes, its answer here has to
/// change too.
AppHelp? appHelpFor(String q) {
  for (final (words, title, text, place) in _help) {
    if (words.hasMatch(q)) return (title: title, text: text, place: place);
  }
  return null;
}

/// Says that there is no score yet, for a question about it.
final scoreHelp = appHelpFor('what is a score')!;

RegExp _r(String s) => RegExp(s, unicode: true);

/// "How do I", "Where can I", "Can I". Not "How do I sleep" by itself: each
/// line below also needs a word for a part of the app.
const _how =
    r'^((so|and|ok|please|hi|hey|hello) )*(how (do|can|could|would|should|to)'
    r'( i| you| we| one)?|where (do|can|is|are)( i| you| my| the)?|'
    r'(can|could|may) (i|you)|is there|is it possible to|show me how to|'
    r'(does|do|is|are) (everybit|the app|this app)|help)\b';

/// "What is a", for the name of a part of the app and nothing after it.
const _what =
    r"^((so|and|ok|please|hi|hey|hello) )*(what('s| is| are| does|s)?|explain)"
    r'( an?| the)? ';
const _after = r"( mean| do| for|( in)? (everybit|(this|the) app))*$";
const _change =
    r'\b(add|create|make|new|set( up)?|start|delete|remove|hide|rename|edit|'
    r'change|adjust|bring back|get back|sort|reorder|move|turn (on|off))\b';

/// What only the Fitbit can track.
const _measured =
    r'\b(fitbit|sleep|steps?|heart rate|hrv|workouts?|exercise)\b';

/// The only questions with a word about medicine that are about the app. Each
/// has to match as a whole: one word more, such as "stop taking a medicine" or
/// a dose, and it is for a doctor.
final _medicines = _r('$_whole(add|change|stop|delete) a medicine\$');
final _bloodPressure = _r('$_whole(track|log) (my )?blood pressure\$');
const _whole = r'^((so|and|ok|please|hi|hey|hello) )*how (do|can) i ';

/// Whether [q], in plain words, is one of a few fixed questions about entering
/// medicines or a blood pressure here.
bool isMedicineHelp(String q) =>
    _medicines.hasMatch(q) || _bloodPressure.hasMatch(q);

const _reminders = (
  title: 'Reminders',
  text:
      'There are two kinds, both under Trackers. Under Medicines, Everybit '
      'reminds you of each medicine you enter, at the times you choose. '
      '“Evening reminder” is for everything else: once a day, at a time you '
      'pick, it asks whether you have something to log. It stays away when '
      'you already have, and it is off until you turn it on. When you '
      'haven’t backed up for a week, Today says so.',
  place: AppPlace.trackers,
);

const _calories = (
  title: 'Calories',
  text:
      '“Calories” on Today puts what you ate next to what you burned. You '
      'enter the calories of your food there. If this copy of Everybit was '
      'made with an AI service, it can estimate them from a photo or from your '
      'words. What you burned comes from your Fitbit. On days without it, '
      'Everybit estimates it from your height, weight, age, steps and '
      'workouts.',
  place: AppPlace.calories,
);

const _kcal = r'(calories?|kcals?)';
const _inAndOut =
    '$_kcal in( and| or| vs| versus| against| minus| less)?'
    '( calories)? out|(calories?|kcal|energy) (balance|deficit|surplus)|'
    'net $_kcal|$_kcal (left|remaining)|'
    '$_kcal in(?= (today|yesterday|this|last)|\$)|'
    r'(eat|ate|eaten) ((\w+ ){0,3})(than|vs|versus|against|and|or) '
    r'((what|i|did|do|have) ){0,3}burn\w*|'
    r'burn\w* ((\w+ ){0,3})(than|vs|versus|against|and|or) '
    r'((what|i|did|do|have) ){0,3}(eat|ate|eaten)';

/// "How do I log what I eat?" Not what you burned, and not how to do something
/// about it.
final _trackFood = _r(
  '$_how(?!.*\\b(burn\\w*|trackers?)\\b).*'
  r'\b((track|keep track of|count|log|record|enter|add|estimate|scan|'
  r'(photos?|pictures?) of)( (my|the|an?|some|new|daily|your|all|eaten))* '
  '($_kcal|foods?|what i( have|\'ve)? (eat|ate|eaten))|'
  '(see|find|check|view|track|compare)\\b.*'
  '\\b($_kcal( that)? i( have|\'ve)? (ate|eat|eaten)|$_kcal eaten|$_inAndOut)|'
  r'calorie (counter|counting|tracking)|food diary)\b',
);

/// "How many calories did I eat?" Only what looks back, or bare words. What you
/// tell, and what you could or should eat, is for the rules on advice.
final _energy = _r(
  r"^(?!((so|and|today|yesterday) )*(i|i'm|im|i've|ive)\b)"
  r'(?!((so|and|ok|please|hi|hey|hello) )*how (do|can|could|would|should|to)\b)'
  r'(?!.*\b(if|can|could|will|would|should|shall|may|must|need|'
  r'to (lose|gain|get|keep|stay|be))\b)'
  '(.*\\b($_inAndOut)\\b|(?=.*\\b$_kcal\\b).*'
  r'\b((did|do|am) i( \w+){0,2} (eat|eating|consume|consuming|take in)|ate|'
  r'eaten|consumed|intake|(in|from) (my |the )*(foods?|meals?|breakfast|lunch|'
  r'dinner|supper|snacks?))\b)',
);

/// "How many calories are in a banana?" Everybit can't look that up.
final _inAFood = _r(
  '\\b$_kcal( (are|is))?( there)? in (a|an|one|two|three|four|five|half|'
  r'\d+) (?!(days?|weeks?|months?|years?|hours?|minutes?|row)\b)\w',
);
bool asksAboutAFood(String q) => _inAFood.hasMatch(q);

/// Whether [q], in plain words, is about the calories you ate. Everybit shows
/// those on a screen of their own.
bool asksAboutEaten(String q) => !_trackFood.hasMatch(q) && _energy.hasMatch(q);

final _help = [
  (
    _medicines,
    'Medicines',
    'Under Medicines, tap “Add a medicine”. To change one, tap it there. That '
        'is also where you stop it, which ends its doses and reminders in '
        'Everybit and keeps its history. You can only delete one that you '
        'never marked a dose of. This is only about what the app shows. What '
        'you take is a question for your doctor.',
    AppPlace.medicines,
  ),
  (
    _bloodPressure,
    'Blood pressure',
    'A blood pressure is two numbers, and a tracker holds one. Make a new '
        'tracker for an amount and call it “Blood pressure”. Everybit then '
        'offers to make two, one for the upper and one for the lower number. '
        'It only keeps them. What they mean is a question for your doctor.',
    AppPlace.trackers,
  ),
  (
    _r(
      '$_how.*'
      r'\b(back ?up|backing up|backups?|export|(new|another|other|next) phone|'
      r'restore( (a|my|the|from))*( (backup|data|entries|file|trackers))?$)|'
      r'^export( (all|my|the|data|entries))*$|'
      r"^back ?up( my data)?$|\bbackups?( file)? work|\b(forgot|forget|lost) "
      r'(my |the )?(backup )?password|'
      '$_what(backups?|backup file)$_after',
    ),
    'Backing up',
    'A backup is one file with everything you entered yourself, locked with a '
        'password you choose. Save it somewhere other than this phone. '
        'Without the password nobody can open it, and it can’t be reset. On a '
        'new phone, install Everybit and restore the file there. Fitbit data '
        'isn’t in it. A new phone starts with what Health Connect has there.',
    AppPlace.data,
  ),
  (
    _r(
      '$_what(home ?screen )?widgets?$_after|$_how.*\\bwidgets?\\b|^widgets?\$',
    ),
    'The home screen widget',
    'It shows today’s numbers and logs your usuals with one tap, without '
        'opening the app. To add it, hold a finger on an empty spot of your '
        'home screen, choose Widgets, and look for Everybit. Some phones name '
        'this a little differently.',
    null,
  ),
  (
    _r('$_what(usuals?)$_after|$_how.*$_change.*\\b(usuals|an? usual)\\b'),
    'Usuals',
    'A usual is something you log often, such as 250 ml of water. One tap '
        'on Add or on the widget logs it. When you log something, turn on “Keep '
        'as a usual” to get one. You can remove it again when you edit its '
        'tracker.',
    AppPlace.add,
  ),
  (
    _r(
      '$_what(goals?|targets?)$_after|$_how.*$_change.*'
      r'\b(goals?|targets?|limits?)\b',
    ),
    'Goals',
    'A tracker with an amount can have a daily goal, such as at least 2 L of '
        'water or at most 2 cups of coffee. Tap the tracker under Trackers to '
        'set, change or remove its goal. Fitbit numbers can’t have one.',
    AppPlace.trackers,
  ),
  (
    _r('$_what(tags?)$_after|$_how.*(\\buse\\b|$_change).*\\btags?\\b'),
    'Tags',
    'A tag is a word of your own on an entry, such as travel. Trackers that '
        'record words, such as Meals, have a field for tags. Add one when you '
        'log, or tap the entry on Today to add it later. Then you can '
        'ask here how often you used it, and whether you slept differently '
        'after it.',
    AppPlace.today,
  ),
  (_trackFood, _calories.title, _calories.text, _calories.place),
  (
    _r(
      '$_what(trackers?)$_after|$_how.*$_change.*\\btrackers?\\b|'
      '$_how(?! .*$_measured).*\\b(track|keep track of)\\b|^trackers?\$',
    ),
    'Trackers',
    'A tracker is one thing you log, such as water, mood or headache. You '
        'choose its name and what you record: an amount, yes or no, a rating '
        'from 1 to 5, or words. Under Trackers you can make a new one, and '
        'change or delete those you have. The entries of a deleted one stay '
        'in your history.',
    AppPlace.trackers,
  ),
  (
    _r(
      '$_how.*'
      r'\b(edit|change|correct|fix|delete|remove|undo|get|bring|deleted)\b.*'
      r'\b(entry|entries|mistakes?|(something|what|things?) (that )?i logged|'
      r'logged)\b',
    ),
    'Changing an entry',
    'Tap the entry on Today to change its amount, time, note or tags, or to '
        'delete it. For an earlier day, go to that day first. A deleted entry '
        'can be brought back from its day for 24 hours.',
    AppPlace.today,
  ),
  // Before the next one, as you can ask for a reminder to log.
  (
    _r(
      '($_how|^(can|could|will|would|does) (you|it|everybit|(the|this) app)\\b)'
      r'.*\b((remind me|reminders?) to|'
      r'(send|give|set)( me)?( an?| the)? (reminders?|notifications?))\b',
    ),
    _reminders.title,
    _reminders.text,
    _reminders.place,
  ),
  (
    _r(
      '$_how( .*)?'
      r'\b(log|(add|enter|record|make|write) (an? |new |my )*(entry|entries|'
      r'note|something))\b(?! (in|on|out)$)',
    ),
    'Logging something',
    'Tap Add. Tap a usual to log it at once, or a tracker to choose the '
        'amount, the time and a note. For an earlier day, go to that day on '
        'Today first, and then tap Add.',
    AppPlace.add,
  ),
  (
    _r(
      '($_how|^why\\b).*'
      r'\b(connect|sync|syncing|link|pair|add|update|use|see|show|showing|get|'
      r'track)\b.*\b(fitbit|google health|health connect|watch)\b|'
      r'\b(fitbit|google health|health connect|watch)\b.*\b(connect|connected|'
      r"sync|syncing|synced|update|updating|missing|stopped|(not|\w+n't) "
      r'(show|showing|work|working))\b|'
      '$_what(health connect)$_after|$_how.*\\btrack\\b.*$_measured',
    ),
    'Your Fitbit',
    'Fitbit data comes from the Google Health app, through Health Connect on '
        'this phone. Everybit only reads it, and does so each time you open '
        'the app. Under Data you can see when it last did, and connect '
        'or sync.',
    AppPlace.data,
  ),
  (
    _r(
      '($_how|^why\\b).*'
      // Not "remind me how I slept".
      r'\b(remind(?! me (how|what|when|where|which|who|why|of|about)\b)'
      r'(ers?| me)?|notifications?|notify|alarms?)\b|'
      '$_what(evening )?reminders?$_after',
    ),
    _reminders.title,
    _reminders.text,
    _reminders.place,
  ),
  (
    _r(
      '$_what((your |my )?own )?scores?$_after|$_how.*'
      '($_change|\\b(get|see|find|work)\\b).*\\bscores?\\b',
    ),
    'Your own score',
    'One number from 0 to 100 for each day, by rules you choose, such as '
        'hours slept and steps. It is off until you turn it on, and then '
        'stands on Trends. It won’t match the scores in Google Health, which '
        'use other rules.',
    AppPlace.score,
  ),
  (
    _r(
      '$_how.*\\b(delete|erase|remove|clear|wipe|reset)\\b.*'
      r'\b(data|everything|everybit|(the|this) app)\b|'
      r'^where (does|do|is|are) (all )?my (data|entries|information|numbers|'
      r'photos?|pictures?)\b|'
      r'\b(where|who|does|do|can|is|are)\b.*\b(data|entries|information|'
      r'numbers|photos?|pictures?)\b.*\b(stored|saved|kept|private|shared|uploaded|sent|online|'
      r'cloud|sold|internet)\b|'
      r'\b(everybit|(this|the) app)\b.*\b(internet|online|offline|cloud|private|'
      r'ads|account|upload\w*|spy\w*)\b|'
      r'\b(who|anyone|anybody|people|someone|google)( else)?( can)? (sees?|'
      r'reads?) my (data|entries|numbers|notes|photos?|pictures?)\b',
    ),
    'Where your data is',
    'Everybit has no account, and it goes online for one thing only, if this '
        'copy was made with an AI service: to estimate the calories of food, '
        'it sends that service the photo and the words you typed for it. '
        'Everything else stays on this phone. Removing the app deletes all of it. After that, or '
        'without the phone, only a backup file brings your entries back.',
    AppPlace.data,
  ),
  (
    _r(
      r'^(what (can|could|should) (you|i ask|explain|everybit|(this|the) app)\b'
      r"|what('s| is| does|s)? (everybit|explain|(this|the) app)\b|"
      r'who are you\b|how (does|do) (explain|everybit|(this|the) app|this|you) '
      r'work\b|help$)',
    ),
    'What Everybit does',
    'You log what matters to you, and it stands next to what your Fitbit '
        'measured. Here you can ask about any of it: “How did I sleep last '
        'week?”, “When was my last headache?” or “How much water did I drink '
        'in November?” It describes your numbers, and gives no advice.',
    null,
  ),
  (_energy, _calories.title, _calories.text, _calories.place),
];
