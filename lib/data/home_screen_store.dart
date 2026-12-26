import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/home_screen.dart';
import '../domain/quick_items.dart';
import 'health_store.dart';
import 'repository.dart';

/// Everything the widget on the home screen may do with your data. Used by the
/// app, and in the background when the app is closed.
class HomeScreenStore {
  HomeScreenStore(this.repo);
  final Repository repo;

  static const _lastSync = 'health_last_sync_at';

  /// What the widget should show at [now], on the phone's clock.
  Future<HomeScreenContent> content(DateTime now) async {
    final db = repo.db;
    final day = LocalDay.ofWall(now);
    final sync = await (db.select(
      db.settings,
    )..where((s) => s.key.equals(_lastSync))).getSingleOrNull();
    return homeScreenContent(
      day: day,
      trackers: await repo.trackers(),
      usuals: await repo.usuals(),
      entries: await repo.entriesOn(day),
      health: (await HealthStore(db).days(day, day))[day] ?? const {},
      syncedAt: sync == null ? null : DateTime.tryParse(sync.value),
    );
  }

  /// Fires after every change to something [content] reads.
  Stream<void> get changes => repo.db.tableUpdates(
    TableUpdateQuery.onAllTables([
      repo.db.trackers,
      repo.db.usuals,
      repo.db.entries,
      repo.db.healthDays,
      repo.db.settings,
    ]),
  );

  /// Does what a tap asked for, and returns what to say about it.
  Future<HomeScreenNote?> handle(HomeScreenRequest request) =>
      switch (request) {
        LogUsual() => _log(request),
        UndoEntry() => _undo(request),
        RefreshNumbers() => Future.value(),
      };

  Future<HomeScreenNote> _log(LogUsual tap) => repo.db.transaction(() async {
    final item = quickItems(
      await repo.trackers(),
      await repo.usuals(),
    ).where((q) => tapCode(q) == tap.code).firstOrNull;
    if (item == null) {
      return const HomeScreenNote.problem(
        'Not saved, because this button has changed.',
      );
    }
    HomeScreenNote added(String entryId) => HomeScreenNote(
      // The name you gave a usual, never its words.
      item.usual == null
          ? '${item.title}, ${item.detail} added'
          : '${item.title} added',
      undo: entryId,
    );
    final at = Moment.fromLocal(tap.at.toLocal());
    // Android runs a tap again if the phone stopped at a bad moment. The
    // time is exact to the millisecond, so the same one is the same tap.
    for (final e in await repo.entriesOn(at.day)) {
      if (e.trackerId == item.tracker.id &&
          e.at == at.utc &&
          e.number == item.number &&
          e.words == item.words) {
        return added(e.id);
      }
    }
    final (entry, _) = await repo.addEntry(
      item.tracker,
      at: at,
      number: item.number,
      words: item.words,
      tags: item.tags,
    );
    return added(entry.id);
  });

  Future<HomeScreenNote> _undo(UndoEntry tap) => repo.db.transaction(() async {
    final entry = await repo.entry(tap.entryId);
    if (entry == null) return const HomeScreenNote('Already removed');
    if (entry.updatedAt != entry.createdAt) {
      return const HomeScreenNote.problem(
        'Not removed, because you have edited it since.',
      );
    }
    await repo.deleteEntry(entry);
    return const HomeScreenNote('Removed again');
  });
}
