import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../domain/day.dart';
import '../domain/quick_items.dart';
import '../domain/tracker_type.dart';
import 'database.dart';

/// A change that has been saved, and how to take it back.
class Undoable {
  Undoable(this.undo);
  final Future<void> Function() undo;
}

/// What the tracker form hands over.
class TrackerDraft {
  const TrackerDraft({
    required this.name,
    required this.type,
    this.unit,
    this.usualAmount,
    this.goalKind,
    this.goalValue,
    this.showOnToday = true,
  });

  final String name;
  final TrackerType type;
  final String? unit;
  final double? usualAmount;
  final GoalKind? goalKind;
  final double? goalValue;
  final bool showOnToday;
}

/// Everything the screens may do with your data.
class Repository {
  Repository(this.db, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final EverybitDatabase db;
  final DateTime Function() _now;

  /// Whole milliseconds, which is what the database keeps.
  DateTime _stamp() => DateTime.fromMillisecondsSinceEpoch(
    _now().millisecondsSinceEpoch,
    isUtc: true,
  );

  static final _random = Random.secure();
  static String newId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  // Trackers ---------------------------------------------------------------

  Stream<List<Tracker>> watchTrackers() => _trackersInOrder().watch();
  Future<List<Tracker>> trackers() => _trackersInOrder().get();

  SimpleSelectStatement<$TrackersTable, Tracker> _trackersInOrder() =>
      db.select(db.trackers)..orderBy([
        (t) => OrderingTerm(expression: t.sortOrder),
        (t) => OrderingTerm(expression: t.createdAt),
        (t) => OrderingTerm(expression: t.id),
      ]);

  Future<bool> hasEntries(String trackerId) async {
    final row =
        await (db.select(db.entries)
              ..where((e) => e.trackerId.equals(trackerId))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  Future<Tracker> createTracker(TrackerDraft draft) => db.transaction(() async {
    final d = await _checked(draft, null);
    final maxOrder = db.trackers.sortOrder.max();
    final last = await (db.selectOnly(
      db.trackers,
    )..addColumns([maxOrder])).map((r) => r.read(maxOrder)).getSingle();
    final tracker = Tracker(
      id: newId(),
      name: d.name,
      type: d.type,
      unit: d.unit,
      usualAmount: d.usualAmount,
      goalKind: d.goalKind,
      goalValue: d.goalValue,
      showOnToday: d.showOnToday,
      hidden: false,
      sortOrder: (last ?? -1) + 1,
      createdAt: _stamp(),
    );
    await db.into(db.trackers).insert(tracker);
    return tracker;
  });

  /// Saves changes to a tracker. Its type and unit are locked once it has
  /// entries, because changing them would change what old numbers mean. Usuals
  /// go when they no longer fit, so ask first ([usualsStillFit]).
  Future<void> updateTracker(Tracker old, TrackerDraft draft) =>
      db.transaction(() async {
        final d = await _checked(draft, old.id);
        if ((d.type != old.type || d.unit != old.unit) &&
            await hasEntries(old.id)) {
          throw InvalidValue(
            'This tracker already has entries, so its type and unit stay as '
            'they are. Hide it and start a new one instead.',
          );
        }
        if (!usualsStillFit(old, d.type, d.unit)) {
          await (db.delete(
            db.usuals,
          )..where((u) => u.trackerId.equals(old.id))).go();
        }
        await (db.update(db.trackers)..where((t) => t.id.equals(old.id))).write(
          TrackersCompanion(
            name: Value(d.name),
            type: Value(d.type),
            unit: Value(d.unit),
            usualAmount: Value(d.usualAmount),
            goalKind: Value(d.goalKind),
            goalValue: Value(d.goalValue),
            showOnToday: Value(d.showOnToday),
          ),
        );
      });

  Future<Undoable> setHidden(Tracker t, bool hidden) async {
    if (!hidden) await _checkNameFree(t.name, t.id);
    Future<void> write(bool v) =>
        (db.update(db.trackers)..where((x) => x.id.equals(t.id))).write(
          TrackersCompanion(hidden: Value(v)),
        );
    await write(hidden);
    return Undoable(() => write(!hidden));
  }

  Future<TrackerDraft> _checked(TrackerDraft d, String? id) async {
    final name = d.name.trim();
    if (name.isEmpty) throw InvalidValue('Give the tracker a name.');
    if (name.length > 40) throw InvalidValue('Use a shorter name.');
    if ((d.unit?.trim().length ?? 0) > 15) {
      throw InvalidValue('Use a shorter unit.');
    }
    await _checkNameFree(name, id);
    final isAmount = d.type == TrackerType.amount;
    final unit = d.unit?.trim() ?? '';
    if (isAmount && d.usualAmount != null) {
      checkValue(TrackerType.amount, d.usualAmount, null);
    }
    if (isAmount && d.goalKind != null) {
      final g = d.goalValue;
      final zeroOk = d.goalKind == GoalKind.atMost;
      if (g == null || !g.isFinite || g < 0 || (g == 0 && !zeroOk)) {
        throw InvalidValue('Enter a number for the daily goal.');
      }
    }
    return TrackerDraft(
      name: name,
      type: d.type,
      unit: isAmount && unit.isNotEmpty ? unit : null,
      usualAmount: isAmount ? d.usualAmount : null,
      goalKind: isAmount ? d.goalKind : null,
      goalValue: isAmount && d.goalKind != null ? d.goalValue : null,
      showOnToday: d.showOnToday,
    );
  }

  /// A hidden tracker does not block its name, so "Coffee" can start afresh
  /// with another unit.
  Future<void> _checkNameFree(String name, String? id) async {
    for (final t in await trackers()) {
      if (!t.hidden &&
          t.id != id &&
          t.name.toLowerCase() == name.toLowerCase()) {
        throw InvalidValue(
          'You already have a tracker called ${t.name}. Rename one of them '
          'first.',
        );
      }
    }
  }

  // Entries ----------------------------------------------------------------

  Stream<List<Entry>> watchDay(LocalDay day) => _ofDay(day).watch();
  Future<List<Entry>> entriesOn(LocalDay day) => _ofDay(day).get();

  SimpleSelectStatement<$EntriesTable, Entry> _ofDay(LocalDay day) =>
      db.select(db.entries)
        ..where((e) => e.day.equalsValue(day))
        ..orderBy([
          (e) => OrderingTerm(expression: e.at),
          (e) => OrderingTerm(expression: e.createdAt),
          (e) => OrderingTerm(expression: e.id),
        ]);

  Future<Entry?> entry(String id) =>
      (db.select(db.entries)..where((e) => e.id.equals(id))).getSingleOrNull();

  Future<({int trackers, int entries})> counts() async {
    Future<int> count(TableInfo table) => (db.selectOnly(
      table,
    )..addColumns([countAll()])).map((r) => r.read(countAll())!).getSingle();
    return (
      trackers: await count(db.trackers),
      entries: await count(db.entries),
    );
  }

  /// Tags used before, most recent first, to offer again.
  Future<List<String>> knownTags() async {
    final rows =
        await (db.select(db.entries)
              ..where((e) => e.tags.equals('[]').not())
              ..orderBy([(e) => OrderingTerm.desc(e.at)])
              ..limit(200))
            .get();
    return {for (final e in rows) ...e.tags}.take(8).toList();
  }

  Future<(Entry, Undoable)> addEntry(
    Tracker tracker, {
    required Moment at,
    double? number,
    String? words,
    String? note,
    List<String> tags = const [],
  }) async {
    checkValue(tracker.type, number, words);
    final now = _stamp();
    final entry = Entry(
      id: newId(),
      trackerId: tracker.id,
      at: at.utc,
      offsetMinutes: at.offset.inMinutes,
      day: at.day,
      number: number,
      words: words?.trim(),
      note: _blankToNull(note),
      tags: _cleanTags(tags),
      createdAt: now,
      updatedAt: now,
    );
    await db.into(db.entries).insert(entry);
    return (entry, Undoable(() => _remove(entry.id)));
  }

  Future<Undoable> editEntry(
    Entry old,
    Tracker tracker, {
    required Moment at,
    double? number,
    String? words,
    String? note,
    List<String> tags = const [],
  }) async {
    checkValue(tracker.type, number, words);
    final changed = Entry(
      id: old.id,
      trackerId: old.trackerId,
      at: at.utc,
      offsetMinutes: at.offset.inMinutes,
      day: at.day,
      number: number,
      words: words?.trim(),
      note: _blankToNull(note),
      tags: _cleanTags(tags),
      createdAt: old.createdAt,
      updatedAt: _stamp(),
    );
    if (!await db.update(db.entries).replace(changed)) {
      throw InvalidValue('This entry is no longer here, so nothing was saved.');
    }
    return Undoable(() => _putBack(old));
  }

  Future<Undoable> deleteEntry(Entry entry) async {
    await _remove(entry.id);
    return Undoable(() => _putBack(entry));
  }

  Future<void> _remove(String id) =>
      (db.delete(db.entries)..where((e) => e.id.equals(id))).go();

  /// Writes every column, empty ones too. Passing the entry itself would skip
  /// those, and leave a note that an undone edit had added.
  Future<void> _putBack(Entry e) =>
      db.into(db.entries).insertOnConflictUpdate(e.toCompanion(false));

  static String? _blankToNull(String? s) =>
      s == null || s.trim().isEmpty ? null : s.trim();
  static List<String> _cleanTags(List<String> tags) => {
    for (final t in tags)
      if (t.trim().isNotEmpty) t.trim().toLowerCase(),
  }.toList();

  // Usuals -----------------------------------------------------------------

  Stream<List<Usual>> watchUsuals() => _usualsInOrder().watch();
  Future<List<Usual>> usuals() => _usualsInOrder().get();

  SimpleSelectStatement<$UsualsTable, Usual> _usualsInOrder() =>
      db.select(db.usuals)
        ..orderBy([(u) => OrderingTerm(expression: u.createdAt)]);

  /// Returns null when this tracker already has exactly this usual.
  Future<Usual?> addUsual(
    Tracker tracker, {
    required String label,
    double? number,
    String? words,
    List<String> tags = const [],
  }) async {
    checkValue(tracker.type, number, words);
    if (label.trim().isEmpty) throw InvalidValue('Give the usual a name.');
    if (label.trim().characters.length > 60) {
      throw InvalidValue('Use a shorter name for the usual.');
    }
    final usual = Usual(
      id: newId(),
      trackerId: tracker.id,
      label: label.trim(),
      number: number,
      words: words?.trim(),
      tags: _cleanTags(tags),
      createdAt: _stamp(),
    );
    final all = await (db.select(
      db.usuals,
    )..where((u) => u.trackerId.equals(tracker.id))).get();
    for (final u in all) {
      if (u.label == usual.label &&
          u.number == usual.number &&
          u.words == usual.words &&
          '${u.tags}' == '${usual.tags}') {
        return null;
      }
    }
    await db.into(db.usuals).insert(usual);
    return usual;
  }

  Future<Undoable> deleteUsual(Usual u) async {
    await (db.delete(db.usuals)..where((x) => x.id.equals(u.id))).go();
    return Undoable(() => db.into(db.usuals).insertOnConflictUpdate(u));
  }

  /// Saves an entry change and a new usual together: both or neither, and one
  /// Undo for both.
  Future<Undoable> withUsual(
    Future<Undoable> Function() change,
    Future<Usual?> Function() addUsual,
  ) => db.transaction(() async {
    final usual = await addUsual();
    final entry = await change();
    return Undoable(
      () => db.transaction(() async {
        await entry.undo();
        if (usual != null) await deleteUsual(usual);
      }),
    );
  });

  // Backup date and first run ------------------------------------------------

  static const _lastBackup = 'last_backup_at';
  static const _seeded = 'starters_added';

  Stream<DateTime?> watchLastBackup() =>
      (db.select(db.settings)..where((s) => s.key.equals(_lastBackup)))
          .watchSingleOrNull()
          .map((s) => s == null ? null : DateTime.parse(s.value));

  /// When the oldest thing still here that only a backup can bring back was
  /// saved, or null when there is none.
  Stream<DateTime?> watchFirstSaved() => db
      .customSelect(
        'SELECT min(at) AS first FROM ('
        'SELECT min(created_at) AS at FROM entries UNION ALL '
        'SELECT min(created_at) FROM medicines UNION ALL '
        'SELECT min(created_at) FROM doses)',
        readsFrom: {db.entries, db.medicines, db.doses},
      )
      .watchSingle()
      .map((r) {
        final ms = r.read<int?>('first');
        return ms == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
      });

  Future<void> setLastBackup(DateTime at) =>
      _set(_lastBackup, at.toUtc().toIso8601String());

  Future<void> _set(String key, String value) => db
      .into(db.settings)
      .insertOnConflictUpdate(Setting(key: key, value: value));

  /// Adds a few trackers the first time the app runs, and never again.
  Future<void> addStarters() => db.transaction(() async {
    final done = await (db.select(
      db.settings,
    )..where((s) => s.key.equals(_seeded))).getSingleOrNull();
    if (done != null) return;
    for (final d in const [
      TrackerDraft(
        name: 'Water',
        type: TrackerType.amount,
        unit: 'ml',
        usualAmount: 250,
      ),
      TrackerDraft(
        name: 'Coffee',
        type: TrackerType.amount,
        unit: 'cup',
        usualAmount: 1,
      ),
      TrackerDraft(name: 'Meals', type: TrackerType.words),
      TrackerDraft(name: 'Mood', type: TrackerType.rating),
    ]) {
      await createTracker(d);
    }
    await _set(_seeded, 'yes');
  });
}
