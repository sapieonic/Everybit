import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/evening_reminder.dart';
import 'database.dart';

/// What the evening reminder needs to know. Used by the app, and in the
/// background when the app is closed.
class EveningStore {
  EveningStore(this.db);
  final EverybitDatabase db;

  Future<EveningChoice> choice() async {
    final saved = await (db.select(
      db.preferences,
    )..where((p) => p.key.equals(EveningChoice.key))).getSingleOrNull();
    return EveningChoice.decode(saved?.value);
  }

  Future<List<Tracker>> _trackers() => (db.select(
    db.trackers,
  )..orderBy([(t) => OrderingTerm(expression: t.sortOrder)])).get();

  /// The trackers with an entry, for each day from [first] on.
  Future<Map<LocalDay, Set<String>>> _loggedFrom(LocalDay first) async {
    final e = db.entries;
    final rows =
        await (db.selectOnly(e, distinct: true)
              ..addColumns([e.day, e.trackerId])
              ..where(e.day.isBiggerOrEqualValue('$first')))
            .get();
    final logged = <LocalDay, Set<String>>{};
    for (final r in rows) {
      final day = r.readWithConverter<LocalDay, String>(e.day)!;
      (logged[day] ??= {}).add(r.read(e.trackerId)!);
    }
    return logged;
  }

  /// What you chose, and the days from [first] on that need no reminder.
  Future<({EveningChoice choice, Set<LocalDay> done})> read(LocalDay first) =>
      db.transaction(() async {
        final choice = await this.choice();
        if (!choice.on) return (choice: choice, done: const <LocalDay>{});
        final trackers = await _trackers();
        final logged = await _loggedFrom(first);
        return (
          choice: choice,
          done: {
            for (final MapEntry(key: day, value: ids) in logged.entries)
              if (choice.isDone(ids, trackers)) day,
          },
        );
      });

  /// The picked trackers that have no entry on [day] yet.
  Future<List<Tracker>> openOn(LocalDay day) async {
    final logged = (await _loggedFrom(day))[day] ?? const {};
    return [
      for (final t in (await choice()).pickedIn(await _trackers()))
        if (!logged.contains(t.id)) t,
    ];
  }

  /// Fires after every change to something [read] looks at.
  Stream<void> get changes => db.tableUpdates(
    TableUpdateQuery.onAllTables([db.trackers, db.entries, db.preferences]),
  );
}
