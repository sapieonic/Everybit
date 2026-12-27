import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/tracker_type.dart';
import 'theme.dart';

/// The parts of the icon picker.
enum GlyphGroup {
  drinks('Drinks'),
  food('Food'),
  moving('Moving'),
  body('Body'),
  mind('Mind and rest'),
  life('Everyday life'),
  other('Anything else');

  const GlyphGroup(this.label);
  final String label;
}

/// The icons a tracker can have. A picked one is saved in the database and in
/// backups by its [code], so never change an existing code.
///
/// [names] are the words that make it the automatic choice, in the order of
/// this list: "Coffee after lunch" is about coffee.
enum Glyph {
  // Drinks
  tea('tea', 'Teacup', GlyphGroup.drinks, Icons.emoji_food_beverage_rounded, [
    'tea',
    'chai',
    'chay',
    'kadha',
    'matcha',
    'infusion',
  ]),
  coffee('coffee', 'Coffee', GlyphGroup.drinks, Icons.coffee_rounded, [
    'coffee',
    'kaapi',
    'espresso',
    'latte',
    'cappuccino',
    'caffeine',
    'cocoa',
    'hot chocolate',
  ]),
  glass('glass', 'Glass', GlyphGroup.drinks, Icons.local_drink_rounded, [
    'water',
    'pani',
    'milk',
    'lassi',
    'chaas',
    'buttermilk',
    'juice',
    'soda',
    'coke',
    'cola',
    'soft drink',
    'cold drink',
    'drink',
  ]),
  drop('drop', 'Drop', GlyphGroup.drinks, Icons.water_drop_rounded, [
    'oil',
    'fluid',
    'eye drop',
    'period',
    'periods',
  ]),
  shake('shake', 'Blender', GlyphGroup.drinks, Icons.blender_rounded, [
    'smoothie',
    'shake',
    'protein',
    'whey',
  ]),
  wine('wine', 'Wine glass', GlyphGroup.drinks, Icons.wine_bar_rounded, [
    'wine',
    'alcohol',
    'whisky',
    'whiskey',
    'rum',
    'vodka',
    'cocktail',
  ]),
  beer('beer', 'Beer', GlyphGroup.drinks, Icons.sports_bar_rounded, ['beer']),

  // Food
  outside(
    'outside',
    'Delivery',
    GlyphGroup.food,
    Icons.delivery_dining_rounded,
    [
      'ate out',
      'eat out',
      'eating out',
      'outside food',
      'takeaway',
      'delivery',
      'ordered in',
      'zomato',
      'swiggy',
      'restaurant',
    ],
  ),
  breakfast(
    'breakfast',
    'Breakfast',
    GlyphGroup.food,
    Icons.breakfast_dining_rounded,
    ['breakfast', 'toast', 'bread'],
  ),
  rice('rice', 'Bowl of rice', GlyphGroup.food, Icons.rice_bowl_rounded, [
    'rice',
    'poha',
    'upma',
    'idli',
    'biryani',
    'khichdi',
    'oats',
    'cereal',
    'dal',
    'curd',
    'dahi',
    'yogurt',
  ]),
  soup('soup', 'Hot bowl', GlyphGroup.food, Icons.ramen_dining_rounded, [
    'soup',
    'noodle',
    'ramen',
    'maggi',
    'pasta',
  ]),
  meal('meal', 'Fork and knife', GlyphGroup.food, Icons.restaurant_rounded, [
    'meal',
    'food',
    'lunch',
    'dinner',
    'brunch',
    'supper',
    'thali',
    'roti',
    'chapati',
    'calorie',
    'kcal',
    'ate',
    'eating',
  ]),
  greens('greens', 'Leaf', GlyphGroup.food, Icons.eco_rounded, [
    'vegetable',
    'veg',
    'veggie',
    'salad',
    'sabzi',
    'greens',
    'fruit',
    'fibre',
    'fiber',
    'vegan',
    'vegetarian',
  ]),
  egg('egg', 'Egg', GlyphGroup.food, Icons.egg_alt_rounded, ['egg']),
  fish('fish', 'Fish', GlyphGroup.food, Icons.set_meal_rounded, [
    'fish',
    'seafood',
    'meat',
    'chicken',
    'mutton',
  ]),
  snack('snack', 'Cookie', GlyphGroup.food, Icons.cookie_rounded, [
    'snack',
    'biscuit',
    'cookie',
    'chocolate',
    'namkeen',
    'samosa',
    'chips',
    'nuts',
  ]),
  sweets('sweets', 'Cake', GlyphGroup.food, Icons.cake_rounded, [
    'sweet',
    'sugar',
    'dessert',
    'cake',
    'mithai',
    'candy',
  ]),
  iceCream('ice_cream', 'Ice cream', GlyphGroup.food, Icons.icecream_rounded, [
    'ice cream',
    'kulfi',
  ]),
  fastFood(
    'fast_food',
    'Burger and drink',
    GlyphGroup.food,
    Icons.fastfood_rounded,
    ['junk', 'junk food', 'fast food', 'burger', 'fries', 'pizza'],
  ),
  noFood('no_food', 'No food', GlyphGroup.food, Icons.no_food_rounded, [
    'fast',
    'fasting',
    'vrat',
    'upvas',
  ]),
  cooking('cooking', 'Kitchen', GlyphGroup.food, Icons.soup_kitchen_rounded, [
    'cook',
    'cooked',
    'cooking',
    'kitchen',
  ]),

  // Moving
  walk('walk', 'Walking', GlyphGroup.moving, Icons.directions_walk_rounded, [
    'walk',
    'walked',
    'walking',
    'steps',
  ]),
  run('run', 'Running', GlyphGroup.moving, Icons.directions_run_rounded, [
    'run',
    'ran',
    'running',
    'jog',
    'jogging',
    'cardio',
  ]),
  cycle('cycle', 'Cycling', GlyphGroup.moving, Icons.directions_bike_rounded, [
    'cycle',
    'cycled',
    'cycling',
    'bike',
    'biking',
  ]),
  swim('swim', 'Swimming', GlyphGroup.moving, Icons.pool_rounded, [
    'swim',
    'swam',
    'swimming',
    'pool',
  ]),
  gym('gym', 'Dumbbell', GlyphGroup.moving, Icons.fitness_center_rounded, [
    'gym',
    'workout',
    'exercise',
    'exercised',
    'weights',
    'lifting',
    'strength',
    'pushup',
    'push up',
    'pullup',
    'pull up',
    'squat',
    'plank',
  ]),
  stretch(
    'stretch',
    'Stretching',
    GlyphGroup.moving,
    Icons.accessibility_new_rounded,
    ['stretch', 'stretched', 'stretching', 'posture', 'mobility'],
  ),
  hike('hike', 'Hiking', GlyphGroup.moving, Icons.hiking_rounded, [
    'hike',
    'hiking',
    'trek',
    'trekking',
  ]),
  stairs('stairs', 'Stairs', GlyphGroup.moving, Icons.stairs_rounded, [
    'stairs',
    'floors',
  ]),
  ball('ball', 'Ball', GlyphGroup.moving, Icons.sports_soccer_rounded, [
    'football',
    'soccer',
    'basketball',
    'volleyball',
    'sport',
  ]),
  cricket(
    'cricket',
    'Cricket',
    GlyphGroup.moving,
    Icons.sports_cricket_rounded,
    ['cricket'],
  ),
  racket('racket', 'Racket', GlyphGroup.moving, Icons.sports_tennis_rounded, [
    'tennis',
    'badminton',
    'squash',
    'table tennis',
  ]),

  // Body
  weight('weight', 'Scale', GlyphGroup.body, Icons.monitor_weight_rounded, [
    'weight',
    'weigh in',
    'bmi',
  ]),
  heart('heart', 'Heart', GlyphGroup.body, Icons.favorite_rounded, [
    'heart',
    'pulse',
    'blood pressure',
    'bp',
    'sex',
    'love',
  ]),
  blood('blood', 'Blood', GlyphGroup.body, Icons.bloodtype_rounded, [
    'blood sugar',
    'glucose',
    'blood',
    'insulin',
  ]),
  temperature(
    'temperature',
    'Thermometer',
    GlyphGroup.body,
    Icons.thermostat_rounded,
    ['temperature', 'fever'],
  ),
  pain('pain', 'Plaster', GlyphGroup.body, Icons.healing_rounded, [
    'pain',
    'ache',
    'backache',
    'back pain',
    'knee',
    'cramps',
    'injury',
  ]),
  unwell('unwell', 'Feeling unwell', GlyphGroup.body, Icons.sick_rounded, [
    'headache',
    'migraine',
    'nausea',
    'sick',
    'cold',
    'cough',
    'acidity',
    'bloating',
    'allergy',
    'symptom',
  ]),
  pill('pill', 'Tablet', GlyphGroup.body, Icons.medication_rounded, [
    'vitamin',
    'supplement',
    'tablet',
    'pill',
    'medicine',
    'creatine',
  ]),
  skin('skin', 'Face', GlyphGroup.body, Icons.face_rounded, [
    'skin',
    'skincare',
    'acne',
    'sunscreen',
    'hair',
    'face',
  ]),
  shower('shower', 'Shower', GlyphGroup.body, Icons.shower_rounded, [
    'shower',
    'bath',
    'cold shower',
  ]),
  hygiene(
    'hygiene',
    'Clean hands',
    GlyphGroup.body,
    Icons.clean_hands_rounded,
    ['brush teeth', 'brushed teeth', 'floss', 'teeth', 'hands'],
  ),
  toilet('toilet', 'Toilet', GlyphGroup.body, Icons.wc_rounded, [
    'toilet',
    'bathroom',
    'stool',
    'bowel',
    'poop',
  ]),
  smoking(
    'smoking',
    'Cigarette',
    GlyphGroup.body,
    Icons.smoking_rooms_rounded,
    ['smoke', 'smoked', 'smoking', 'cigarette', 'vape'],
  ),
  noSmoking(
    'no_smoking',
    'No smoking',
    GlyphGroup.body,
    Icons.smoke_free_rounded,
    ['smoke free', 'no smoking', 'not smoked'],
  ),
  eyes('eyes', 'Eye', GlyphGroup.body, Icons.visibility_rounded, ['eyes']),

  // Mind and rest
  mood('mood', 'Smile', GlyphGroup.mind, Icons.mood_rounded, [
    'mood',
    'happiness',
    'happy',
    'feeling',
  ]),
  low('low', 'Sad face', GlyphGroup.mind, Icons.mood_bad_rounded, [
    'sad',
    'anger',
    'angry',
    'irritation',
  ]),
  stress('stress', 'Busy head', GlyphGroup.mind, Icons.psychology_rounded, [
    'stress',
    'anxiety',
    'focus',
    'concentration',
    'worry',
  ]),
  energy('energy', 'Lightning', GlyphGroup.mind, Icons.bolt_rounded, [
    'energy',
    'tired',
    'tiredness',
    'fatigue',
  ]),
  calm(
    'calm',
    'Sitting calmly',
    GlyphGroup.mind,
    Icons.self_improvement_rounded,
    [
      'yoga',
      'meditation',
      'meditate',
      'meditated',
      'pranayama',
      'dhyan',
      'mindfulness',
    ],
  ),
  breath('breath', 'Air', GlyphGroup.mind, Icons.air_rounded, [
    'breathing',
    'breath',
    'breathe',
  ]),
  sleep('sleep', 'Bed and moon', GlyphGroup.mind, Icons.bedtime_rounded, [
    'sleep',
    'nap',
    'bedtime',
    'slept',
    'dream',
  ]),
  alarm('alarm', 'Alarm clock', GlyphGroup.mind, Icons.alarm_rounded, [
    'wake up',
    'woke up',
    'woke early',
    'alarm',
  ]),
  journal('journal', 'Journal', GlyphGroup.mind, Icons.edit_note_rounded, [
    'journal',
    'diary',
    'gratitude',
    'writing',
    'wrote',
  ]),
  prayer('prayer', 'Temple', GlyphGroup.mind, Icons.temple_hindu_rounded, [
    'prayer',
    'prayed',
    'puja',
    'pooja',
    'temple',
    'mandir',
    'namaz',
  ]),
  spa('spa', 'Lotus', GlyphGroup.mind, Icons.spa_rounded, [
    'massage',
    'self care',
    'relax',
    'spa',
  ]),

  // Everyday life
  book('book', 'Book', GlyphGroup.life, Icons.menu_book_rounded, [
    'read',
    'reading',
    'book',
    'pages',
  ]),
  phone('phone', 'Phone', GlyphGroup.life, Icons.phone_android_rounded, [
    'phone',
    'screen time',
    'social media',
    'instagram',
    'scrolling',
  ]),
  tv('tv', 'Television', GlyphGroup.life, Icons.tv_rounded, [
    'tv',
    'television',
    'netflix',
    'movie',
    'series',
    'youtube',
  ]),
  games(
    'games',
    'Game controller',
    GlyphGroup.life,
    Icons.sports_esports_rounded,
    ['game', 'gaming'],
  ),
  work('work', 'Briefcase', GlyphGroup.life, Icons.work_rounded, [
    'work',
    'worked',
    'office',
    'overtime',
    'meeting',
  ]),
  computer('computer', 'Computer', GlyphGroup.life, Icons.computer_rounded, [
    'computer',
    'laptop',
    'coding',
    'sitting',
  ]),
  study('study', 'Graduation cap', GlyphGroup.life, Icons.school_rounded, [
    'study',
    'studied',
    'studying',
    'class',
    'learning',
    'language',
  ]),
  music('music', 'Music', GlyphGroup.life, Icons.music_note_rounded, [
    'music',
    'guitar',
    'piano',
    'singing',
    'practice',
  ]),
  art('art', 'Brush', GlyphGroup.life, Icons.brush_rounded, [
    'art',
    'drawing',
    'painting',
    'sketch',
    'hobby',
  ]),
  people('people', 'People', GlyphGroup.life, Icons.groups_rounded, [
    'friends',
    'family',
    'people',
    'social',
    'kids',
    'party',
  ]),
  call('call', 'Phone call', GlyphGroup.life, Icons.call_rounded, [
    'call',
    'called',
  ]),
  pet('pet', 'Paw', GlyphGroup.life, Icons.pets_rounded, ['dog', 'cat', 'pet']),
  outdoors('outdoors', 'Trees', GlyphGroup.life, Icons.park_rounded, [
    'outdoors',
    'outside',
    'nature',
    'park',
    'fresh air',
  ]),
  plant('plant', 'Flower', GlyphGroup.life, Icons.local_florist_rounded, [
    'plants',
    'garden',
    'gardening',
  ]),
  sun('sun', 'Sun', GlyphGroup.life, Icons.wb_sunny_rounded, [
    'sun',
    'sunlight',
    'sunshine',
  ]),
  cleaning(
    'cleaning',
    'Cleaning',
    GlyphGroup.life,
    Icons.cleaning_services_rounded,
    ['clean', 'cleaned', 'cleaning', 'chores', 'laundry', 'housework'],
  ),
  money('money', 'Savings', GlyphGroup.life, Icons.savings_rounded, [
    'money',
    'spent',
    'spending',
    'expense',
    'saved',
    'savings',
  ]),
  shopping(
    'shopping',
    'Shopping',
    GlyphGroup.life,
    Icons.shopping_cart_rounded,
    ['shopping', 'groceries'],
  ),
  drive('drive', 'Car', GlyphGroup.life, Icons.directions_car_rounded, [
    'drive',
    'drove',
    'driving',
    'commute',
    'car',
  ]),
  travel('travel', 'Plane', GlyphGroup.life, Icons.flight_rounded, [
    'travel',
    'travelled',
    'flight',
    'trip',
  ]),

  // Anything else. The first four stand for the types.
  amount('amount', 'Numbers', GlyphGroup.other, Icons.numbers_rounded, []),
  check('check', 'Tick', GlyphGroup.other, Icons.check_circle_rounded, []),
  rating('rating', 'Star', GlyphGroup.other, Icons.star_rounded, []),
  words('words', 'Lines of text', GlyphGroup.other, Icons.notes_rounded, []),
  timer('timer', 'Timer', GlyphGroup.other, Icons.timer_rounded, [
    'time',
    'timer',
  ]),
  home('home', 'House', GlyphGroup.other, Icons.home_rounded, ['home']),
  event('event', 'Calendar', GlyphGroup.other, Icons.event_rounded, []),
  flag('flag', 'Flag', GlyphGroup.other, Icons.flag_rounded, []),
  tag('tag', 'Label', GlyphGroup.other, Icons.label_rounded, []);

  const Glyph(this.code, this.shows, this.group, this.icon, this.names);
  final String code;

  /// What it shows, for the screen reader.
  final String shows;
  final GlyphGroup group;
  final IconData icon;
  final List<String> names;

  /// The stand-in when a name says nothing.
  static Glyph ofType(TrackerType type) => switch (type) {
    TrackerType.amount => amount,
    TrackerType.yesNo => check,
    TrackerType.rating => rating,
    TrackerType.words => words,
  };

  /// The icon that suits a name, or null.
  static Glyph? forName(String name) {
    // Words only, with single spaces, so that "tea" is not found in "team".
    final words = name
        .toLowerCase()
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.isNotEmpty);
    final text = ' ${words.join(' ')} ';
    Glyph? best;
    var length = 0;
    for (final g in values) {
      for (final n in g.names) {
        // The longer name knows better: "cold shower" is not a cold.
        if (n.length > length &&
            (text.contains(' $n ') ||
                text.contains(' ${n}s ') ||
                text.contains(' ${n}es '))) {
          best = g;
          length = n.length;
        }
      }
    }
    return best;
  }

  /// The icon you picked, else one that suits the name, else the type's. An
  /// unknown code can come from a backup of a newer app.
  static Glyph of({
    String? code,
    required String name,
    required TrackerType type,
  }) =>
      values.where((g) => g.code == code).firstOrNull ??
      forName(name) ??
      ofType(type);

  static Glyph ofTracker(Tracker t) =>
      of(code: t.icon, name: t.name, type: t.type);
}

/// A tracker's icon on its tile. Says nothing to the screen reader, because
/// the name is always beside it.
class TrackerIcon extends StatelessWidget {
  TrackerIcon(Tracker tracker, {super.key, this.size = 40})
    : glyph = Glyph.ofTracker(tracker);
  const TrackerIcon.glyph(this.glyph, {super.key, this.size = 40});

  final Glyph glyph;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: Palette.of(context).sun,
      borderRadius: BorderRadius.circular(size * .3),
    ),
    child: Icon(
      glyph.icon,
      size: size * .58,
      color: Theme.of(context).colorScheme.primary,
    ),
  );
}
