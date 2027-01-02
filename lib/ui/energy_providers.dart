import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/energy_store.dart';
import '../domain/day.dart';
import '../domain/energy.dart';
import '../platform/food_ai.dart';
import '../platform/food_photo.dart';
import 'insight_providers.dart';
import 'medicine_providers.dart' show minuteProvider;
import 'providers.dart';

final energyStoreProvider = Provider(
  (ref) => EnergyStore(ref.watch(repositoryProvider)),
);

/// The AI that estimates food, or null when the app was built without one.
final foodAiProvider = Provider<FoodAi?>(
  (ref) =>
      FoodAiSettings.built.isReady ? OpenAiFoodAi(FoodAiSettings.built) : null,
);

/// Why there is none, for who gave settings that can't be used.
final foodAiTroubleProvider = Provider<String?>(
  (ref) => FoodAiSettings.built.trouble,
);
final foodCameraProvider = Provider<FoodCamera>((ref) => PhoneFoodCamera());

/// The day on the Calories screen. Starts with the one on Today, and goes back
/// to the current day when that does.
final caloriesDayProvider =
    NotifierProvider.autoDispose<CaloriesDayNotifier, LocalDay>(
      CaloriesDayNotifier.new,
    );

class CaloriesDayNotifier extends ShownDayNotifier {
  @override
  LocalDay build() {
    super.build();
    return ref.watch(shownDayProvider);
  }
}

/// The tracker that food goes to, or null before the first food. It can be one
/// that you deleted.
final foodTrackerProvider = StreamProvider<Tracker?>(
  (ref) => ref.watch(energyStoreProvider).watchFoodTracker(),
);

final _workoutsProvider = StreamProvider.autoDispose
    .family<List<HealthRecord>, DaySpan>(
      (ref, d) => ref.watch(energyStoreProvider).watchWorkouts(d.from, d.to),
    );

/// The weights from your scales, by day.
final weightsProvider = StreamProvider.autoDispose<Map<LocalDay, double>>(
  (ref) => ref.watch(energyStoreProvider).watchWeights(),
);

/// Null while loading.
final bodyFactsProvider = Provider.autoDispose<BodyFacts?>((ref) {
  final saved = ref.watch(preferenceProvider(BodyFacts.key));
  return saved.hasValue ? BodyFacts.decode(saved.value) : null;
});

/// What you ate and burned on each of some days, oldest first. Null while
/// loading.
final energyProvider = Provider.autoDispose.family<List<EnergyDay>?, DaySpan>((
  ref,
  span,
) {
  final today = ref.watch(todayProvider);
  final food = ref.watch(foodTrackerProvider);
  final entries = ref.watch(spanEntriesProvider(span)).value;
  final health = ref.watch(spanNumbersProvider(span)).value;
  final workouts = ref.watch(_workoutsProvider(span)).value;
  final weights = ref.watch(weightsProvider).value;
  final facts = ref.watch(bodyFactsProvider);
  if (!food.hasValue ||
      entries == null ||
      health == null ||
      workouts == null ||
      weights == null ||
      facts == null) {
    return null;
  }
  return energyDays(
    from: span.from,
    to: span.to,
    today: today,
    // Only the estimate for the current day grows by the minute.
    now: span.to.compareTo(today) < 0
        ? span.to.addDays(1).wallAt(dayStartHour, 0)
        : ref.watch(minuteProvider),
    foodTrackerId: food.value?.id,
    entries: entries,
    health: health,
    workouts: workouts,
    weights: weights,
    facts: facts,
  );
});
