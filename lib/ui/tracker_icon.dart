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
  tea(
    'tea',
    'Teacup',
    GlyphGroup.drinks,
    Icons.emoji_food_beverage_rounded,
    Hue.honey,
    ['tea', 'chai', 'chay', 'kadha', 'matcha', 'infusion'],
  ),
  coffee(
    'coffee',
    'Coffee',
    GlyphGroup.drinks,
    Icons.coffee_rounded,
    Hue.cocoa,
    [
      'coffee',
      'kaapi',
      'espresso',
      'latte',
      'cappuccino',
      'caffeine',
      'cocoa',
      'hot chocolate',
    ],
  ),
  glass(
    'glass',
    'Glass',
    GlyphGroup.drinks,
    Icons.local_drink_rounded,
    Hue.sky,
    [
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
    ],
  ),
  drop('drop', 'Drop', GlyphGroup.drinks, Icons.water_drop_rounded, Hue.sky, [
    'oil',
    'fluid',
    'eye drop',
    'period',
    'periods',
  ]),
  shake(
    'shake',
    'Blender',
    GlyphGroup.drinks,
    Icons.blender_rounded,
    Hue.rose,
    ['smoothie', 'shake', 'protein', 'whey'],
  ),
  wine(
    'wine',
    'Wine glass',
    GlyphGroup.drinks,
    Icons.wine_bar_rounded,
    Hue.plum,
    ['wine', 'alcohol', 'whisky', 'whiskey', 'rum', 'vodka', 'cocktail'],
  ),
  beer('beer', 'Beer', GlyphGroup.drinks, Icons.sports_bar_rounded, Hue.honey, [
    'beer',
  ]),

  // Food
  outside(
    'outside',
    'Delivery',
    GlyphGroup.food,
    Icons.delivery_dining_rounded,
    Hue.plum,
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
    Hue.honey,
    ['breakfast', 'toast', 'bread'],
  ),
  rice(
    'rice',
    'Bowl of rice',
    GlyphGroup.food,
    Icons.rice_bowl_rounded,
    Hue.leaf,
    [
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
    ],
  ),
  soup(
    'soup',
    'Hot bowl',
    GlyphGroup.food,
    Icons.ramen_dining_rounded,
    Hue.coral,
    ['soup', 'noodle', 'ramen', 'maggi', 'pasta'],
  ),
  meal(
    'meal',
    'Fork and knife',
    GlyphGroup.food,
    Icons.restaurant_rounded,
    Hue.leaf,
    [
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
      'meat',
      'chicken',
      'mutton',
      'paneer',
      'salt',
    ],
  ),
  greens('greens', 'Leaf', GlyphGroup.food, Icons.eco_rounded, Hue.leaf, [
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
    'banana',
    'apple',
  ]),
  egg('egg', 'Egg', GlyphGroup.food, Icons.egg_alt_rounded, Hue.honey, ['egg']),
  fish('fish', 'Fish', GlyphGroup.food, Icons.set_meal_rounded, Hue.sky, [
    'fish',
    'seafood',
  ]),
  snack('snack', 'Cookie', GlyphGroup.food, Icons.cookie_rounded, Hue.cocoa, [
    'snack',
    'biscuit',
    'cookie',
    'chocolate',
    'namkeen',
    'samosa',
    'chips',
    'nuts',
    'almond',
  ]),
  sweets('sweets', 'Cake', GlyphGroup.food, Icons.cake_rounded, Hue.rose, [
    'sweet',
    'sugar',
    'dessert',
    'cake',
    'mithai',
    'candy',
  ]),
  iceCream(
    'ice_cream',
    'Ice cream',
    GlyphGroup.food,
    Icons.icecream_rounded,
    Hue.rose,
    ['ice cream', 'kulfi'],
  ),
  fastFood(
    'fast_food',
    'Burger and drink',
    GlyphGroup.food,
    Icons.fastfood_rounded,
    Hue.coral,
    ['junk', 'junk food', 'fast food', 'burger', 'fries', 'pizza'],
  ),
  noFood(
    'no_food',
    'No food',
    GlyphGroup.food,
    Icons.no_food_rounded,
    Hue.iris,
    ['fast', 'fasting', 'vrat', 'upvas'],
  ),
  cooking(
    'cooking',
    'Kitchen',
    GlyphGroup.food,
    Icons.soup_kitchen_rounded,
    Hue.cocoa,
    ['cook', 'cooked', 'cooking', 'kitchen'],
  ),

  // Moving
  walk(
    'walk',
    'Walking',
    GlyphGroup.moving,
    Icons.directions_walk_rounded,
    Hue.coral,
    ['walk', 'walked', 'walking', 'steps'],
  ),
  run(
    'run',
    'Running',
    GlyphGroup.moving,
    Icons.directions_run_rounded,
    Hue.coral,
    ['run', 'ran', 'running', 'jog', 'jogging', 'cardio'],
  ),
  cycle(
    'cycle',
    'Cycling',
    GlyphGroup.moving,
    Icons.directions_bike_rounded,
    Hue.lagoon,
    ['cycle', 'cycled', 'cycling', 'bike', 'biking'],
  ),
  swim('swim', 'Swimming', GlyphGroup.moving, Icons.pool_rounded, Hue.sky, [
    'swim',
    'swam',
    'swimming',
    'pool',
  ]),
  gym(
    'gym',
    'Dumbbell',
    GlyphGroup.moving,
    Icons.fitness_center_rounded,
    Hue.iris,
    [
      'gym',
      'workout',
      'exercise',
      'exercised',
      'weights',
      'lifting',
      'strength training',
      'weight training',
      'pushup',
      'push up',
      'pullup',
      'pull up',
      'squat',
      'plank',
    ],
  ),
  stretch(
    'stretch',
    'Stretching',
    GlyphGroup.moving,
    Icons.accessibility_new_rounded,
    Hue.lagoon,
    [
      'stretch',
      'stretched',
      'stretching',
      'posture',
      'mobility',
      'physio',
      'physiotherapy',
    ],
  ),
  hike('hike', 'Hiking', GlyphGroup.moving, Icons.hiking_rounded, Hue.leaf, [
    'hike',
    'hiking',
    'trek',
    'trekking',
  ]),
  stairs(
    'stairs',
    'Stairs',
    GlyphGroup.moving,
    Icons.stairs_rounded,
    Hue.cocoa,
    ['stairs', 'floors'],
  ),
  ball(
    'ball',
    'Ball',
    GlyphGroup.moving,
    Icons.sports_soccer_rounded,
    Hue.leaf,
    ['football', 'soccer', 'basketball', 'volleyball', 'sport'],
  ),
  cricket(
    'cricket',
    'Cricket',
    GlyphGroup.moving,
    Icons.sports_cricket_rounded,
    Hue.honey,
    ['cricket'],
  ),
  racket(
    'racket',
    'Racket',
    GlyphGroup.moving,
    Icons.sports_tennis_rounded,
    Hue.honey,
    ['tennis', 'badminton', 'squash', 'table tennis'],
  ),

  // Body
  weight(
    'weight',
    'Scale',
    GlyphGroup.body,
    Icons.monitor_weight_rounded,
    Hue.lagoon,
    ['weight', 'weigh in', 'bmi', 'weighing', 'weighed'],
  ),
  heart('heart', 'Heart', GlyphGroup.body, Icons.favorite_rounded, Hue.rose, [
    'heart',
    'pulse',
    'blood pressure',
    'bp',
    'sex',
    'love',
  ]),
  blood('blood', 'Blood', GlyphGroup.body, Icons.bloodtype_rounded, Hue.coral, [
    'blood sugar',
    'sugar level',
    'fasting sugar',
    'glucose',
    'blood',
    'insulin',
  ]),
  temperature(
    'temperature',
    'Thermometer',
    GlyphGroup.body,
    Icons.thermostat_rounded,
    Hue.coral,
    ['temperature', 'fever'],
  ),
  pain('pain', 'Plaster', GlyphGroup.body, Icons.healing_rounded, Hue.rose, [
    'pain',
    'ache',
    'backache',
    'back pain',
    'knee',
    'cramps',
    'injury',
  ]),
  unwell(
    'unwell',
    'Feeling unwell',
    GlyphGroup.body,
    Icons.sick_rounded,
    Hue.rose,
    [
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
      'stomach',
      'stomach ache',
      'tummy',
      'indigestion',
      'gas',
      'heartburn',
      'runny nose',
      'sneezing',
      'asthma',
    ],
  ),
  pill(
    'pill',
    'Tablet',
    GlyphGroup.body,
    Icons.medication_rounded,
    Hue.lagoon,
    ['vitamin', 'supplement', 'tablet', 'pill', 'medicine', 'creatine'],
  ),
  skin('skin', 'Face', GlyphGroup.body, Icons.face_rounded, Hue.cocoa, [
    'skin',
    'skincare',
    'acne',
    'sunscreen',
    'hair',
    'face',
    'haircut',
  ]),
  shower('shower', 'Shower', GlyphGroup.body, Icons.shower_rounded, Hue.sky, [
    'shower',
    'bath',
    'cold shower',
  ]),
  hygiene(
    'hygiene',
    'Clean hands',
    GlyphGroup.body,
    Icons.clean_hands_rounded,
    Hue.lagoon,
    ['brush teeth', 'brushed teeth', 'floss', 'teeth', 'hands'],
  ),
  toilet('toilet', 'Toilet', GlyphGroup.body, Icons.wc_rounded, Hue.sky, [
    'toilet',
    'bathroom',
    'stool',
    'bowel',
    'poop',
    'constipation',
    'loose motion',
    'motion',
    'diarrhoea',
    'urine',
    'pee',
    'diaper',
  ]),
  smoking(
    'smoking',
    'Cigarette',
    GlyphGroup.body,
    Icons.smoking_rooms_rounded,
    Hue.cocoa,
    ['smoke', 'smoked', 'smoking', 'cigarette', 'vape'],
  ),
  noSmoking(
    'no_smoking',
    'No smoking',
    GlyphGroup.body,
    Icons.smoke_free_rounded,
    Hue.leaf,
    ['smoke free', 'no smoking', 'not smoked'],
  ),
  eyes('eyes', 'Eye', GlyphGroup.body, Icons.visibility_rounded, Hue.iris, [
    'eyes',
  ]),

  // Mind and rest
  mood('mood', 'Smile', GlyphGroup.mind, Icons.mood_rounded, Hue.rose, [
    'mood',
    'happiness',
    'happy',
    'feeling',
  ]),
  low('low', 'Sad face', GlyphGroup.mind, Icons.mood_bad_rounded, Hue.iris, [
    'sad',
    'anger',
    'angry',
    'irritation',
  ]),
  stress(
    'stress',
    'Busy head',
    GlyphGroup.mind,
    Icons.psychology_rounded,
    Hue.iris,
    ['stress', 'anxiety', 'focus', 'concentration', 'worry'],
  ),
  energy(
    'energy',
    'Lightning',
    GlyphGroup.mind,
    Icons.bolt_rounded,
    Hue.honey,
    ['energy', 'tired', 'tiredness', 'fatigue'],
  ),
  calm(
    'calm',
    'Sitting calmly',
    GlyphGroup.mind,
    Icons.self_improvement_rounded,
    Hue.lagoon,
    [
      'yoga',
      'meditation',
      'meditate',
      'meditated',
      'pranayama',
      'dhyan',
      'mindfulness',
      'surya namaskar',
    ],
  ),
  breath('breath', 'Air', GlyphGroup.mind, Icons.air_rounded, Hue.sky, [
    'breathing',
    'breath',
    'breathe',
    'inhaler',
  ]),
  sleep(
    'sleep',
    'Bed and moon',
    GlyphGroup.mind,
    Icons.bedtime_rounded,
    Hue.iris,
    ['sleep', 'nap', 'bedtime', 'slept', 'dream'],
  ),
  alarm(
    'alarm',
    'Alarm clock',
    GlyphGroup.mind,
    Icons.alarm_rounded,
    Hue.honey,
    ['wake up', 'woke up', 'woke early', 'alarm'],
  ),
  journal(
    'journal',
    'Journal',
    GlyphGroup.mind,
    Icons.edit_note_rounded,
    Hue.plum,
    ['journal', 'diary', 'gratitude', 'writing', 'wrote', 'note'],
  ),
  prayer(
    'prayer',
    'Temple',
    GlyphGroup.mind,
    Icons.temple_hindu_rounded,
    Hue.honey,
    ['prayer', 'prayed', 'puja', 'pooja', 'temple', 'mandir', 'namaz'],
  ),
  spa('spa', 'Lotus', GlyphGroup.mind, Icons.spa_rounded, Hue.lagoon, [
    'massage',
    'self care',
    'relax',
    'spa',
  ]),

  // Everyday life
  book('book', 'Book', GlyphGroup.life, Icons.menu_book_rounded, Hue.iris, [
    'read',
    'reading',
    'book',
    'pages',
  ]),
  phone(
    'phone',
    'Phone',
    GlyphGroup.life,
    Icons.phone_android_rounded,
    Hue.plum,
    ['phone', 'screen time', 'social media', 'instagram', 'scrolling'],
  ),
  tv('tv', 'Television', GlyphGroup.life, Icons.tv_rounded, Hue.iris, [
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
    Hue.plum,
    ['game', 'gaming'],
  ),
  work('work', 'Briefcase', GlyphGroup.life, Icons.work_rounded, Hue.cocoa, [
    'work',
    'worked',
    'office',
    'overtime',
    'meeting',
    'productivity',
  ]),
  computer(
    'computer',
    'Computer',
    GlyphGroup.life,
    Icons.computer_rounded,
    Hue.sky,
    ['computer', 'laptop', 'coding', 'sitting'],
  ),
  study(
    'study',
    'Graduation cap',
    GlyphGroup.life,
    Icons.school_rounded,
    Hue.iris,
    ['study', 'studied', 'studying', 'class', 'learning', 'language'],
  ),
  music('music', 'Music', GlyphGroup.life, Icons.music_note_rounded, Hue.plum, [
    'music',
    'guitar',
    'piano',
    'singing',
    'practice',
  ]),
  art('art', 'Brush', GlyphGroup.life, Icons.brush_rounded, Hue.coral, [
    'art',
    'drawing',
    'painting',
    'sketch',
    'hobby',
  ]),
  people('people', 'People', GlyphGroup.life, Icons.groups_rounded, Hue.rose, [
    'friends',
    'family',
    'people',
    'social',
    'kids',
    'party',
  ]),
  call('call', 'Phone call', GlyphGroup.life, Icons.call_rounded, Hue.leaf, [
    'call',
    'called',
  ]),
  pet('pet', 'Paw', GlyphGroup.life, Icons.pets_rounded, Hue.cocoa, [
    'dog',
    'cat',
    'pet',
  ]),
  outdoors('outdoors', 'Trees', GlyphGroup.life, Icons.park_rounded, Hue.leaf, [
    'outdoors',
    'outside',
    'nature',
    'park',
    'fresh air',
  ]),
  plant(
    'plant',
    'Flower',
    GlyphGroup.life,
    Icons.local_florist_rounded,
    Hue.leaf,
    ['plants', 'garden', 'gardening'],
  ),
  sun('sun', 'Sun', GlyphGroup.life, Icons.wb_sunny_rounded, Hue.honey, [
    'sun',
    'sunlight',
    'sunshine',
  ]),
  cleaning(
    'cleaning',
    'Cleaning',
    GlyphGroup.life,
    Icons.cleaning_services_rounded,
    Hue.lagoon,
    ['clean', 'cleaned', 'cleaning', 'chores', 'laundry', 'housework'],
  ),
  money('money', 'Savings', GlyphGroup.life, Icons.savings_rounded, Hue.leaf, [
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
    Hue.plum,
    ['shopping', 'groceries'],
  ),
  drive(
    'drive',
    'Car',
    GlyphGroup.life,
    Icons.directions_car_rounded,
    Hue.sky,
    ['drive', 'drove', 'driving', 'commute', 'car'],
  ),
  travel('travel', 'Plane', GlyphGroup.life, Icons.flight_rounded, Hue.sky, [
    'travel',
    'travelled',
    'flight',
    'trip',
  ]),

  // Anything else. The first four stand for the types. The tick used to, until
  // it looked as if "Yes or no" was always chosen, and is there for who picked
  // it.
  amount(
    'amount',
    'Numbers',
    GlyphGroup.other,
    Icons.numbers_rounded,
    Hue.lagoon,
    [],
  ),
  yesNo(
    'yes_no',
    'Thumbs up and down',
    GlyphGroup.other,
    Icons.thumbs_up_down_rounded,
    Hue.leaf,
    [],
  ),
  rating('rating', 'Star', GlyphGroup.other, Icons.star_rounded, Hue.honey, []),
  words(
    'words',
    'Lines of text',
    GlyphGroup.other,
    Icons.notes_rounded,
    Hue.iris,
    [],
  ),
  check(
    'check',
    'Tick',
    GlyphGroup.other,
    Icons.check_circle_rounded,
    Hue.leaf,
    [],
  ),
  timer('timer', 'Timer', GlyphGroup.other, Icons.timer_rounded, Hue.coral, [
    'time',
    'timer',
  ]),
  home('home', 'House', GlyphGroup.other, Icons.home_rounded, Hue.cocoa, [
    'home',
  ]),
  event(
    'event',
    'Calendar',
    GlyphGroup.other,
    Icons.event_rounded,
    Hue.plum,
    [],
  ),
  flag('flag', 'Flag', GlyphGroup.other, Icons.flag_rounded, Hue.coral, []),
  tag('tag', 'Label', GlyphGroup.other, Icons.label_rounded, Hue.lagoon, []);

  const Glyph(
    this.code,
    this.shows,
    this.group,
    this.icon,
    this.hue,
    this.names,
  );
  final String code;

  /// What it shows, for the screen reader.
  final String shows;
  final GlyphGroup group;
  final IconData icon;
  final Hue hue;
  final List<String> names;

  /// The stand-in when a name says nothing.
  static Glyph ofType(TrackerType type) => switch (type) {
    TrackerType.amount => amount,
    TrackerType.yesNo => yesNo,
    TrackerType.rating => rating,
    TrackerType.words => words,
  };

  /// The icon that suits a name, or null.
  static Glyph? forName(String name) {
    // Words only, with single spaces, so that "tea" is not found in "team".
    final words = name
        .toLowerCase()
        // "Tea without sugar" is a tea.
        .replaceFirst(RegExp(r'(?<=\S)\s(without|w/o)\s.*'), '')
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
  }) => fromCode(code) ?? forName(name) ?? ofType(type);

  static Glyph? fromCode(String? code) =>
      values.where((g) => g.code == code).firstOrNull;

  static Glyph ofTracker(Tracker t) =>
      _found[t] ??= of(code: t.icon, name: t.name, type: t.type);

  /// A calendar asks for the same one dozens of times, and going through all
  /// the names takes a while.
  static final _found = Expando<Glyph>();
}

/// A tracker's icon on a square of its colour. Says nothing to the screen
/// reader, because the name is always beside it.
class TrackerIcon extends StatelessWidget {
  TrackerIcon(Tracker tracker, {super.key, this.size = 44})
    : glyph = Glyph.ofTracker(tracker),
      hue = tracker.hidden ? Hue.stone : null;
  const TrackerIcon.glyph(this.glyph, {super.key, this.size = 44, this.hue});

  final Glyph glyph;
  final double size;

  /// Another colour than the glyph's own.
  final Hue? hue;

  @override
  Widget build(BuildContext context) {
    final colours = Palette.of(context)[hue ?? glyph.hue];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colours.block,
        borderRadius: BorderRadius.circular(size * .35),
      ),
      child: Icon(glyph.icon, size: size * .6, color: colours.on),
    );
  }
}
