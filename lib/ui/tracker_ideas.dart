import '../domain/tracker_type.dart';

/// A tracker that is ready to use, to save typing.
typedef Idea = ({String name, TrackerType type, String? unit, double? usual});

const trackerIdeas = <Idea>[
  (name: 'Chai', type: TrackerType.amount, unit: 'cup', usual: 1),
  (name: 'Water', type: TrackerType.amount, unit: 'ml', usual: 250),
  (name: 'Coffee', type: TrackerType.amount, unit: 'cup', usual: 1),
  (name: 'Meals', type: TrackerType.words, unit: null, usual: null),
  (name: 'Fruit', type: TrackerType.amount, unit: 'portion', usual: 1),
  (name: 'Snacks', type: TrackerType.words, unit: null, usual: null),
  (name: 'Ate out', type: TrackerType.yesNo, unit: null, usual: null),
  (name: 'Walk', type: TrackerType.amount, unit: 'min', usual: 30),
  (name: 'Workout', type: TrackerType.amount, unit: 'min', usual: 30),
  (name: 'Yoga', type: TrackerType.amount, unit: 'min', usual: 20),
  (name: 'Mood', type: TrackerType.rating, unit: null, usual: null),
  (name: 'Energy', type: TrackerType.rating, unit: null, usual: null),
  (name: 'Stress', type: TrackerType.rating, unit: null, usual: null),
  (name: 'Headache', type: TrackerType.yesNo, unit: null, usual: null),
  (name: 'Reading', type: TrackerType.amount, unit: 'min', usual: 20),
  (name: 'Screen time', type: TrackerType.amount, unit: 'h', usual: null),
  (name: 'Alcohol', type: TrackerType.amount, unit: 'drink', usual: 1),
  (name: 'Journal', type: TrackerType.words, unit: null, usual: null),
];

/// Offered under the unit field. Any other can be typed.
const commonUnits = ['cup', 'glass', 'ml', 'g', 'piece', 'min', 'h'];
