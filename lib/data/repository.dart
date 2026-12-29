import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart' show StringCharacters;

import '../domain/day.dart';
import '../domain/links.dart';
import '../domain/quick_items.dart' show isNamedAfterValue, shortValue;
import '../domain/retype.dart';
import '../domain/tracker_type.dart';
import '../domain/units.dart';
import 'database.dart';
import 'insights_store.dart';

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
    this.icon,
  });

  final String name;
  final TrackerType type;
  final String? unit;
  final double? usualAmount;
  final GoalKind? goalKind;
  final double? goalValue;
  final bool showOnToday;

  /// The code of an icon you picked, or null for the one that suits the name.
  final String? icon;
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

  Future<Tracker> createTracker(TrackerDraft draft) => db.transaction(() async {
    final d = await _checked(draft);
    final maxOrder = db.trackers.sortOrder.max();
    final last = await (db.selectOnly(
      db.trackers,
    )..addColumns([maxOrder])).map((r) => r.read(maxOrder)).getSingle();
    return _insert(d, (last ?? -1) + 1);
  });

  Future<Tracker> _insert(TrackerDraft d, int sortOrder) async {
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
      sortOrder: sortOrder,
      createdAt: _stamp(),
      icon: d.icon,
    );
    await db.into(db.trackers).insert(tracker);
    return tracker;
  }

  /// For changes that what [old] holds can't follow: deletes it, and puts a new
  /// tracker in its place. The entries of [old] stay as they are.
  Future<Undoable> replaceTracker(Tracker old, TrackerDraft draft) =>
      db.transaction(() async {
        await _checkUnchanged(old);
        final d = await _checked(draft, old: old);
        await _checkNameFree(d.name, old.id);
        await _setHidden(old.id, true);
        final fresh = await _insert(d, old.sortOrder);
        return Undoable(
          () => db.transaction(() async {
            if ((await entriesOf(fresh.id)).isNotEmpty) {
              throw InvalidValue('You have logged something since then.');
            }
            await _erase(fresh.id);
            await _checkNameFree(old.name, old.id);
            await _setHidden(old.id, old.hidden);
          }),
        );
      });

  /// Saves changes to a tracker. When its type or unit changes, everything
  /// already logged moves along as [carryOver] says, all or nothing.
  /// [factor] turns old amounts into the new unit; 1 keeps the numbers. The
  /// usual amount and the goal follow too, unless [draft] has new ones.
  Future<Undoable> updateTracker(
    Tracker old,
    TrackerDraft draft, {
    double factor = 1,
  }) => db.transaction(() async {
    await _checkUnchanged(old);
    final d = await _checked(draft, old: old, factor: factor);
    final changed = old.copyWith(
      name: d.name,
      type: d.type,
      unit: Value(d.unit),
      usualAmount: Value(d.usualAmount),
      goalKind: Value(d.goalKind),
      goalValue: Value(d.goalValue),
      showOnToday: d.showOnToday,
      icon: Value(d.icon),
    );
    final restated = d.type != old.type || d.unit != old.unit;
    final rewritten = d.type != old.type || factor != 1;
    final stamp = _stamp();

    final entries = rewritten ? await entriesOf(old.id) : const <Entry>[];
    // Even when the numbers stay, one named "2 ml" gets another name.
    final usuals = restated ? await _usualsOf(old.id) : const <Usual>[];
    await _putBackAll([
      for (final e in entries)
        switch (carryOver(old, changed, (
          number: e.number,
          words: e.words,
          note: e.note,
        ), factor: factor)) {
          final v? => e.copyWith(
            number: Value(v.number),
            words: Value(v.words),
            note: Value(v.note),
            updatedAt: stamp,
          ),
          null => throw InvalidValue(
            'Some entries can’t be changed to ${d.type.label.toLowerCase()}, '
            'so nothing was saved.',
          ),
        },
    ]);
    for (final u in usuals) {
      final v = carryOver(old, changed, (
        number: u.number,
        words: u.words,
        note: null,
      ), factor: factor);
      // A usual is only a shortcut, so one that makes no sense any more goes.
      if (v == null) {
        await (db.delete(db.usuals)..where((x) => x.id.equals(u.id))).go();
        continue;
      }
      await _putBackUsual(
        u.copyWith(
          label: isNamedAfterValue(old, u)
              ? shortValue(changed, v.number, v.words)
              : u.label,
          number: Value(v.number),
          words: Value(v.words),
        ),
      );
    }
    final link = await _convertLink(old, factor);
    await _writeTracker(changed);

    return Undoable(
      () => db.transaction(() async {
        final now = await tracker(old.id);
        if (now == null) throw InvalidValue('This tracker is no longer here.');
        if (!now.hidden) await _checkNameFree(old.name, old.id);
        final here = {for (final e in await entriesOf(old.id)) e.id: e};
        final before = {for (final e in entries) e.id};
        // Something logged since then has the new type or unit, and would
        // mean something else in the old one.
        if (restated &&
            here.values.any(
              (e) => rewritten
                  ? !before.contains(e.id) || e.updatedAt != stamp
                  : e.updatedAt.isAfter(stamp),
            )) {
          throw InvalidValue('You have logged something since then.');
        }
        await _writeTracker(old.copyWith(hidden: now.hidden));
        await _putBackAll([
          for (final e in entries)
            if (here.containsKey(e.id)) e,
        ]);
        for (final u in usuals) {
          await _putBackUsual(u);
        }
        if (link != null) await _setLink(link);
      }),
    );
  });

  Future<void> _writeTracker(Tracker t) =>
      (db.update(db.trackers)..where((x) => x.id.equals(t.id))).write(
        TrackersCompanion(
          name: Value(t.name),
          type: Value(t.type),
          unit: Value(t.unit),
          usualAmount: Value(t.usualAmount),
          goalKind: Value(t.goalKind),
          goalValue: Value(t.goalValue),
          showOnToday: Value(t.showOnToday),
          hidden: Value(t.hidden),
          icon: Value(t.icon),
        ),
      );

  /// The question you last asked on Trends may be "at least 500 ml of water".
  /// Returns how it was saved before, or null when it has nothing to change.
  Future<String?> _convertLink(Tracker old, double factor) async {
    if (factor == 1) return null;
    final saved = await (db.select(
      db.preferences,
    )..where((p) => p.key.equals(LinkChoice.key))).getSingleOrNull();
    final choice = LinkChoice.decode(saved?.value, [old]);
    final habit = choice.habit;
    if (habit?.kind != HabitKind.atLeast) return null;
    await _setLink(
      LinkChoice(
        habit: Habit.atLeast(old.id, convert(habit!.number!, factor)),
        outcome: choice.outcome,
      ).encode(),
    );
    return saved!.value;
  }

  Future<void> _setLink(String value) =>
      InsightsStore(db).setPreference(LinkChoice.key, value);

  Future<Tracker?> tracker(String id) =>
      (db.select(db.trackers)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// A screen, or the home screen widget, may still hold a tracker as it was
  /// before its unit changed. A "250" for ml must not be saved as 250 cups.
  Future<void> _checkUnchanged(Tracker t) async {
    final now = await tracker(t.id);
    if (now == null) throw InvalidValue('${t.name} is no longer here.');
    if (now.type != t.type || now.unit != t.unit) {
      throw InvalidValue(
        '${now.name} has just been changed. Go back and open it again.',
      );
    }
  }

  /// Newest first.
  Future<List<Entry>> entriesOf(String trackerId) =>
      (db.select(db.entries)
            ..where((e) => e.trackerId.equals(trackerId))
            ..orderBy([(e) => OrderingTerm.desc(e.at)]))
          .get();

  /// Stops offering a tracker, and keeps its entries in the history. One without
  /// any has nothing to keep, so it goes altogether. [kept] says which it was.
  Future<({bool kept, Undoable undo})> deleteTracker(Tracker t) =>
      db.transaction(() async {
        final now = await tracker(t.id);
        if (now == null) throw InvalidValue('${t.name} is no longer here.');
        if ((await entriesOf(t.id)).isNotEmpty) {
          await _setHidden(t.id, true);
          return (kept: true, undo: Undoable(() => _bringBack(now)));
        }
        final usuals = await _usualsOf(t.id);
        final deleted = await (db.select(
          db.deletedEntries,
        )..where((d) => d.trackerId.equals(t.id))).get();
        await _erase(t.id);
        return (
          kept: false,
          undo: Undoable(
            () => db.transaction(() async {
              await _checkNameFree(now.name, now.id);
              await db.into(db.trackers).insert(now);
              for (final u in usuals) {
                await _putBackUsual(u);
              }
              for (final d in deleted) {
                await _putInDeleted(d);
              }
            }),
          ),
        );
      });

  Future<Undoable> bringBackTracker(Tracker t) async {
    await _bringBack(t);
    return Undoable(() => _setHidden(t.id, true));
  }

  Future<void> _bringBack(Tracker t) => db.transaction(() async {
    await _checkNameFree(t.name, t.id);
    await _setHidden(t.id, false);
  });

  Future<void> _setHidden(String id, bool hidden) =>
      (db.update(db.trackers)..where((t) => t.id.equals(id))).write(
        TrackersCompanion(hidden: Value(hidden)),
      );

  /// Only for a tracker without entries. Those you deleted a short while ago
  /// go with it, as they can't be here without their tracker.
  Future<void> _erase(String id) async {
    await _forget((d) => d.trackerId.equals(id));
    await (db.delete(db.usuals)..where((u) => u.trackerId.equals(id))).go();
    await (db.delete(db.trackers)..where((t) => t.id.equals(id))).go();
  }

  Future<TrackerDraft> _checked(
    TrackerDraft d, {
    Tracker? old,
    double factor = 1,
  }) async {
    final name = d.name.trim();
    if (name.isEmpty) throw InvalidValue('Give the tracker a name.');
    if (name.characters.length > 40) {
      throw InvalidValue('Use a name of at most 40 letters.');
    }
    if ((d.unit?.trim().length ?? 0) > 15) {
      throw InvalidValue('Use a unit of at most 15 letters.');
    }
    // A deleted one may share its name with the one that came after it.
    if (old == null || !old.hidden) await _checkNameFree(name, old?.id);
    final isAmount = d.type == TrackerType.amount;
    final unit = d.unit?.trim() ?? '';
    if (isAmount && isOnlyNumber(unit)) {
      throw InvalidValue(
        'A unit is a word, such as cup or ml. A number such as $unit goes '
        'under Usual amount.',
      );
    }
    double? follow(double? v, double? before) =>
        v == null || v != before ? v : convert(v, factor);
    final usual = follow(d.usualAmount, old?.usualAmount);
    final goal = follow(d.goalValue, old?.goalValue);
    if (isAmount && usual != null) {
      checkValue(TrackerType.amount, usual, null);
    }
    if (isAmount && d.goalKind != null) {
      final zeroOk = d.goalKind == GoalKind.atMost;
      if (goal == null ||
          !goal.isFinite ||
          goal < 0 ||
          (goal == 0 && !zeroOk)) {
        throw InvalidValue('Enter a number for the daily goal.');
      }
    }
    return TrackerDraft(
      name: name,
      type: d.type,
      unit: isAmount && unit.isNotEmpty ? unit : null,
      usualAmount: isAmount ? usual : null,
      goalKind: isAmount ? d.goalKind : null,
      goalValue: isAmount && d.goalKind != null ? goal : null,
      showOnToday: d.showOnToday,
      icon: d.icon,
    );
  }

  /// A deleted tracker does not block its name, so "Coffee" can start afresh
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
  }) => db.transaction(() async {
    checkValue(tracker.type, number, words);
    await _checkUnchanged(tracker);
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
  });

  Future<Undoable> editEntry(
    Entry old,
    Tracker tracker, {
    required Moment at,
    double? number,
    String? words,
    String? note,
    List<String> tags = const [],
  }) => db.transaction(() async {
    checkValue(tracker.type, number, words);
    await _checkUnchanged(tracker);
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
  });

  /// Removes an entry, and keeps it for [keptFor] in case you want it back.
  Future<Undoable> deleteEntry(Entry entry) => db.transaction(() async {
    final now = await this.entry(entry.id);
    final t = await tracker(entry.trackerId);
    if (now == null || t == null) {
      throw InvalidValue('This entry is no longer here.');
    }
    final deleted = DeletedEntry(
      id: now.id,
      trackerId: now.trackerId,
      at: now.at,
      offsetMinutes: now.offsetMinutes,
      day: now.day,
      number: now.number,
      words: now.words,
      note: now.note,
      tags: now.tags,
      createdAt: now.createdAt,
      updatedAt: now.updatedAt,
      type: t.type,
      unit: t.unit,
      deletedAt: _stamp(),
    );
    await _putInDeleted(deleted);
    await _remove(now.id);
    return Undoable(() => bringBackEntry(deleted));
  });

  /// Takes back an entry that was logged by mistake a moment ago. As with Undo,
  /// there is nothing to keep.
  Future<void> takeBackEntry(Entry entry) => _remove(entry.id);

  Future<void> _remove(String id) =>
      (db.delete(db.entries)..where((e) => e.id.equals(id))).go();

  /// Writes every column, empty ones too. Passing the entry itself would skip
  /// those, and leave a note that an undone edit had added.
  Future<void> _putBack(Entry e) => db.transaction(() async {
    await db.into(db.entries).insertOnConflictUpdate(e.toCompanion(false));
    // So that it is never both here and deleted.
    await _forget((d) => d.id.equals(e.id));
  });

  /// The same for many, in one go.
  Future<void> _putBackAll(List<Entry> all) => db.batch(
    (b) => b.insertAllOnConflictUpdate(db.entries, [
      for (final e in all) e.toCompanion(false),
    ]),
  );

  // Deleted entries ----------------------------------------------------------

  /// How long a deleted entry can still come back.
  static const keptFor = Duration(days: 1);

  /// The entries of [day] that you deleted a short while ago, the last deleted
  /// first.
  Stream<List<DeletedEntry>> watchDeleted(LocalDay day) =>
      (db.select(db.deletedEntries)
            ..where((d) => d.day.equalsValue(day))
            ..orderBy([
              (d) => OrderingTerm.desc(d.deletedAt),
              (d) => OrderingTerm(expression: d.id),
            ]))
          .watch();

  /// When the next deleted entry goes for good, or null without any.
  Stream<DateTime?> watchNextToForget() {
    final first = db.deletedEntries.deletedAt.min();
    return (db.selectOnly(db.deletedEntries)..addColumns([first]))
        .map((r) => r.read(first))
        .watchSingle()
        .map(
          (ms) => ms == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(
                  ms,
                  isUtc: true,
                ).add(keptFor),
        )
        .distinct();
  }

  /// Removes for good what was deleted [keptFor] ago or longer.
  Future<void> forgetDeleted() => _forget(
    (d) => d.deletedAt.isSmallerOrEqualValue(
      _stamp().subtract(keptFor).millisecondsSinceEpoch,
    ),
  );

  Future<void> _forget(
    Expression<bool> Function($DeletedEntriesTable d) which,
  ) => (db.delete(db.deletedEntries)..where(which)).go();

  /// Puts a deleted entry back as it was. Not when its tracker counts in
  /// something else by now, as "250" for ml would then say 250 cups.
  Future<Undoable> bringBackEntry(DeletedEntry deleted) =>
      db.transaction(() async {
        final d = await (db.select(
          db.deletedEntries,
        )..where((x) => x.id.equals(deleted.id))).getSingleOrNull();
        final t = await tracker(deleted.trackerId);
        if (d == null || t == null) {
          throw InvalidValue('This entry is no longer here.');
        }
        if (!stillFits(d, t)) {
          throw InvalidValue(
            '${t.name} has been changed since, so this entry would say '
            'something else.',
          );
        }
        await _putBack(
          Entry(
            id: d.id,
            trackerId: d.trackerId,
            at: d.at,
            offsetMinutes: d.offsetMinutes,
            day: d.day,
            number: d.number,
            words: d.words,
            note: d.note,
            tags: d.tags,
            createdAt: d.createdAt,
            updatedAt: d.updatedAt,
          ),
        );
        return Undoable(
          () => db.transaction(() async {
            await _remove(d.id);
            await _putInDeleted(d);
          }),
        );
      });

  /// Whether [d] still means the same in [t] as when you deleted it.
  static bool stillFits(DeletedEntry d, Tracker t) =>
      d.type == t.type && sameUnit(d.unit, t.unit);

  Future<void> _putInDeleted(DeletedEntry d) =>
      db.into(db.deletedEntries).insertOnConflictUpdate(d.toCompanion(false));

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
  }) => db.transaction(() async {
    checkValue(tracker.type, number, words);
    await _checkUnchanged(tracker);
    if (label.trim().isEmpty) {
      throw InvalidValue('Give the usual a name.', field: InputField.usualName);
    }
    if (label.trim().characters.length > 60) {
      throw InvalidValue(
        'Use a shorter name for the usual.',
        field: InputField.usualName,
      );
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
    for (final u in await _usualsOf(tracker.id)) {
      if (u.label == usual.label &&
          u.number == usual.number &&
          u.words == usual.words &&
          '${u.tags}' == '${usual.tags}') {
        return null;
      }
    }
    await db.into(db.usuals).insert(usual);
    return usual;
  });

  Future<List<Usual>> _usualsOf(String trackerId) =>
      (_usualsInOrder()..where((u) => u.trackerId.equals(trackerId))).get();

  /// As [_putBack], empty columns too.
  Future<void> _putBackUsual(Usual u) =>
      db.into(db.usuals).insertOnConflictUpdate(u.toCompanion(false));

  Future<Undoable> deleteUsual(Usual u) async {
    await (db.delete(db.usuals)..where((x) => x.id.equals(u.id))).go();
    return Undoable(() => _putBackUsual(u));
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
