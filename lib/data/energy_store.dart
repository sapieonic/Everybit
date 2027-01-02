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

  /// The tracker that food goes to, or null when there is none yet. It can be
  /// one that you deleted, as what you logged on it still counts.
  Stream<Tracker?> watchFoodTracker() =>
      _withSaved().watch().map(_pick).distinct();
  Future<Tracker?> foodTracker() async => _pick(await _withSaved().get());

  /// All trackers, each with the ID of the one in use.
  Selectable<(Tracker, String?)> _withSaved() =>
      (_db.select(_db.trackers).join([
        leftOuterJoin(
          _db.preferences,
          _db.preferences.key.equals(foodTrackerKey),
        ),
      ])..orderBy([OrderingTerm(expression: _db.trackers.sortOrder)])).map(
        (r) => (
          r.readTable(_db.trackers),
          r.readTableOrNull(_db.preferences)?.value,
        ),
      );

  /// The one in use, else one of yours that is clearly meant for food.
  static Tracker? _pick(List<(Tracker, String?)> rows) {
    Tracker? deleted;
    for (final (t, saved) in rows) {
      if (t.id != saved || !countsKcal(t)) continue;
      if (!t.hidden) return t;
      deleted = t;
    }
    for (final name in _alreadyFood) {
      for (final (t, _) in rows) {
        // On one where the latest entry counts, meals would not add up.
        if (t.name.toLowerCase() == name && canHoldFood(t) && !showsLatest(t)) {
          return t;
        }
      }
    }
    return deleted;
  }

  /// Has food go to [t] from now on, and counts what is on it already.
  Future<Undoable> useForFood(Tracker t) => _db.transaction(() async {
    final before = await _preference();
    await _setPreference(t.id);
    return Undoable(() => _putBack(before));
  });

  /// Logs a meal as one entry, making the tracker if need be, and keeps it as a
  /// usual when it gets a [usualName]. All or nothing, with one Undo for all.
  /// Throws [InvalidValue] with words for the screen.
  Future<(Entry, Undoable)> addFood({
    required Moment at,
    required List<FoodItem> items,
    String? usualName,
  }) => _db.transaction(() async {
    final total = _checked(items);
    final before = await _preference();
    final (:tracker, :isNew, :hideAgain) = await _forFood();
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
          await hideAgain?.undo();
        }),
      ),
    );
  });

  /// What [items] come to. Throws for what can't be saved.
  static double _checked(List<FoodItem> items) {
    Never bad(String m) => throw InvalidValue(m, field: InputField.value);
    for (final i in items) {
      final kcal = i.kcal;
      if (kcal == null || !kcal.isFinite || kcal < 0) {
        bad('Enter the calories of each food as a number, such as 250.');
      }
    }
    final total = totalOf(items);
    if (total == 0) bad('Add what you ate, with its calories.');
    return total;
  }

  /// Changes a meal that was saved before.
  Future<Undoable> editFood(
    Entry old, {
    required Moment at,
    required List<FoodItem> items,
    String? usualName,
  }) => _db.transaction(() async {
    final total = _checked(items);
    final tracker = await repo.tracker(old.trackerId);
    if (tracker == null) throw InvalidValue('This entry is no longer here.');
    final note = noteOf(items);
    return repo.withUsual(
      () => repo.editEntry(
        old,
        tracker,
        at: at,
        number: total,
        // Your own words keep their lines when you only change a number.
        note: note == noteOf(itemsOf(old.note, old.number)) ? old.note : note,
        tags: old.tags,
      ),
      () async => usualName == null
          ? null
          : await repo.addUsual(tracker, label: usualName, number: total),
    );
  });

  /// The tracker for food, brought back if you had deleted it, or a new one.
  Future<({Tracker tracker, bool isNew, Undoable? hideAgain})>
  _forFood() async {
    final found = await foodTracker();
    if (found != null) {
      final undo = found.hidden ? await repo.bringBackTracker(found) : null;
      await _setPreference(found.id);
      return (
        tracker: found.copyWith(hidden: false),
        isNew: false,
        hideAgain: undo,
      );
    }
    final inUse = {
      for (final t in await repo.trackers())
        if (!t.hidden) t.name.toLowerCase(),
    };
    for (final name in _newNames) {
      if (inUse.contains(name.toLowerCase())) continue;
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
      return (tracker: t, isNew: true, hideAgain: null);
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
    await _putBack(before);
  }

  Future<void> _putBack(String? before) async {
    if (before != null) return _setPreference(before);
    await (_db.delete(
      _db.preferences,
    )..where((p) => p.key.equals(foodTrackerKey))).go();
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
