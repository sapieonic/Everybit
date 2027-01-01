import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/energy.dart';
import '../domain/food_estimate.dart';
import '../domain/health.dart';
import '../domain/summary.dart';
import '../domain/tracker_type.dart';
import 'database.dart';
import 'insights_store.dart';
import 'repository.dart';

/// Food and what it is compared with.
///
/// Food is logged on an ordinary tracker in kcal, so usuals, undo, backups,
/// Week, Month, Trends and the widget all work with it.
class EnergyStore {
  EnergyStore(this.repo);
  final Repository repo;
  EverybitDatabase get _db => repo.db;

  /// Which tracker food goes to, by its ID. In the Preferences table, so that a
  /// backup brings it along, and you can give the tracker any name you like.
  static const foodTrackerKey = 'food_tracker';

  // Names that can only mean what you ate. "Calories" can just as well be what
  // you burned.
  static const _alreadyFood = [
    'food', 'food (kcal)', 'food eaten', 'calories eaten', 'calories in', //
    'calorie intake', 'meals',
  ];
  static const _newNames = ['Food', 'Calories eaten', 'Food (kcal)'];

  /// The tracker that food goes to. Null until the first food is logged, while
  /// it is deleted, or when it no longer counts kcal.
  Stream<Tracker?> watchFoodTracker() =>
      _saved().watchSingleOrNull().map(_ifUsable).distinct();

  Selectable<Tracker> _saved() =>
      (_db.select(_db.preferences).join([
        innerJoin(
          _db.trackers,
          _db.trackers.id.equalsExp(_db.preferences.value),
        ),
      ])..where(_db.preferences.key.equals(foodTrackerKey))).map(
        (r) => r.readTable(_db.trackers),
      );

  static Tracker? _ifUsable(Tracker? t) =>
      t != null && canHoldFood(t) ? t : null;

  /// Logs a meal as one entry, making the tracker if need be, and keeps it as a
  /// usual when it gets a [usualName]. All or nothing, with one Undo for all.
  /// Throws [InvalidValue] with words for the screen.
  Future<(Entry, Undoable)> addFood({
    required Moment at,
    required List<FoodItem> items,
    String? usualName,
  }) => _db.transaction(() async {
    Never bad(String m) => throw InvalidValue(m, field: InputField.value);
    if (items.any((i) => !i.kcal.isFinite || i.kcal < 0)) {
      bad('Enter the calories of each food as a number, such as 250.');
    }
    final total = totalOf(items);
    if (total == 0) bad('Add what you ate, with its calories.');

    final before = await _preference();
    final (:tracker, :isNew) = await _forFood();
    late final Entry entry;
    final saved = await repo.withUsual(
      () async {
        final (e, undo) = await repo.addEntry(
          tracker,
          at: at,
          number: total,
          note: noteOf(items),
        );
        entry = e;
        return undo;
      },
      () async => usualName == null
          ? null
          : await repo.addUsual(tracker, label: usualName, number: total),
    );
    return (
      entry,
      Undoable(
        () => _db.transaction(() async {
          await saved.undo();
          if (isNew) await _removeUnused(tracker, before);
        }),
      ),
    );
  });

  /// The tracker for food: the one in use, else one of yours that is clearly
  /// meant for it, else a new one.
  Future<({Tracker tracker, bool isNew})> _forFood() async {
    final saved = _ifUsable(await _saved().getSingleOrNull());
    if (saved != null) return (tracker: saved, isNew: false);
    final inUse = {
      for (final t in await repo.trackers())
        if (!t.hidden) t.name.toLowerCase(): t,
    };
    for (final name in _alreadyFood) {
      final t = inUse[name];
      // On one where the latest entry counts, meals would not add up.
      if (t == null || !canHoldFood(t) || showsLatest(t)) continue;
      await _setPreference(t.id);
      return (tracker: t, isNew: false);
    }
    for (final name in _newNames) {
      if (inUse.containsKey(name.toLowerCase())) continue;
      final t = await repo.createTracker(
        TrackerDraft(
          name: name,
          type: TrackerType.amount,
          unit: 'kcal',
          // The calories on Today show it already.
          showOnToday: false,
        ),
      );
      await _setPreference(t.id);
      return (tracker: t, isNew: true);
    }
    throw InvalidValue(
      'You already have trackers called ${_newNames.join(', ')}, and none of '
      'them can count your food in kcal. Rename one of them first.',
    );
  }

  /// Takes away a tracker that was made for a meal that has been undone. Not
  /// once you have used it for anything else, or changed it.
  Future<void> _removeUnused(Tracker made, String? before) async {
    final now = await repo.tracker(made.id);
    if (now == null || now != made.copyWith(sortOrder: now.sortOrder)) return;
    final deleted = await (_db.select(
      _db.deletedEntries,
    )..where((d) => d.trackerId.equals(made.id))).get();
    if (deleted.isNotEmpty ||
        (await repo.entriesOf(made.id)).isNotEmpty ||
        (await repo.usuals()).any((u) => u.trackerId == made.id)) {
      return;
    }
    await repo.deleteTracker(now);
    if (before == null) {
      await (_db.delete(
        _db.preferences,
      )..where((p) => p.key.equals(foodTrackerKey))).go();
    } else {
      await _setPreference(before);
    }
  }

  Future<String?> _preference() async => (await (_db.select(
    _db.preferences,
  )..where((p) => p.key.equals(foodTrackerKey))).getSingleOrNull())?.value;

  Future<void> _setPreference(String id) =>
      InsightsStore(_db).setPreference(foodTrackerKey, id);

  /// The workouts from [from] to [to], oldest first, and those of the day
  /// before, as one that started late can run past midnight.
  Stream<List<HealthRecord>> watchWorkouts(LocalDay from, LocalDay to) =>
      (_db.select(_db.healthRecords)
            ..where(
              (r) =>
                  r.kind.equalsValue(HealthKind.exercise) &
                  r.day.isBetweenValues('${from.addDays(-1)}', '$to'),
            )
            ..orderBy([
              (r) => OrderingTerm(expression: r.startAt),
              (r) => OrderingTerm(expression: r.id),
            ]))
          .watch();

  /// The weights from your scales, by day.
  Stream<Map<LocalDay, double>> watchWeights() =>
      (_db.select(_db.healthDays)
            ..where((d) => d.metric.equalsValue(DayMetric.weight))
            ..orderBy([(d) => OrderingTerm(expression: d.day)]))
          .watch()
          .map((rows) => {for (final r in rows) r.day: r.value});

  static const _agreedHost = 'food_ai_host';

  /// The AI service you agreed to send food to, or null. Kept in Settings: a
  /// backup restored on another phone asks again.
  Future<String?> agreedHost() async => (await (_db.select(
    _db.settings,
  )..where((s) => s.key.equals(_agreedHost))).getSingleOrNull())?.value;

  Future<void> setAgreedHost(String host) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(Setting(key: _agreedHost, value: host));
}
