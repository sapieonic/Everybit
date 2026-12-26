import 'dart:typed_data';

import '../data/database.dart';
import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/tracker_type.dart';
import 'backup_codec.dart';

/// What is inside a backup that has been opened and checked, but not restored.
class BackupContents {
  BackupContents({
    required this.madeAt,
    required this.trackers,
    required this.entries,
    required this.usuals,
  });

  final DateTime madeAt;
  final List<Tracker> trackers;
  final List<Entry> entries;
  final List<Usual> usuals;
}

/// Turns your data into a locked file, and back.
class BackupService {
  BackupService(this.repo, {this.cost = const KdfCost()});

  final Repository repo;
  final KdfCost cost;
  EverybitDatabase get _db => repo.db;

  /// Version of the data inside the file, separate from the file's own layout.
  /// Raise it when medicines or anything else you enter joins the backup.
  static const _dataVersion = 1;

  Future<Uint8List> export(String password, {required DateTime at}) async {
    final data = await _db.transaction(
      () async => {
        'data_version': _dataVersion,
        'made_at': at.toUtc().toIso8601String(),
        'trackers': [for (final t in await repo.trackers()) _trackerOut(t)],
        'entries': [
          for (final e in await _db.select(_db.entries).get()) _entryOut(e),
        ],
        'usuals': [
          for (final u in await _db.select(_db.usuals).get()) _usualOut(u),
        ],
      },
    );
    return BackupCodec.lock(data, password, cost: cost);
  }

  /// Opens and checks a file completely. Never touches the database.
  Future<BackupContents> open(Uint8List file, String password) async {
    final data = await BackupCodec.unlock(file, password);
    try {
      if ((data['data_version'] as int) > _dataVersion) {
        throw const NewerBackup();
      }
      List<T> list<T>(String key, T Function(Map<String, Object?>) read) => [
        for (final m in data[key] as List) read((m as Map).cast()),
      ];
      final contents = BackupContents(
        madeAt: DateTime.parse(data['made_at'] as String),
        trackers: list('trackers', _trackerIn),
        entries: list('entries', _entryIn),
        usuals: list('usuals', _usualIn),
      );
      _check(contents);
      return contents;
    } on BackupProblem {
      rethrow;
    } on FormatException {
      throw const DamagedBackup();
    } on InvalidValue {
      throw const DamagedBackup();
    } on TypeError {
      throw const DamagedBackup();
    }
  }

  /// Replaces everything with the backup, in one step. If any part fails, the
  /// database rolls back to what it was.
  Future<void> restore(BackupContents b) async {
    await _db.transaction(() async {
      await _db.delete(_db.usuals).go();
      await _db.delete(_db.entries).go();
      await _db.delete(_db.trackers).go();
      await _db.batch((batch) {
        batch.insertAll(_db.trackers, b.trackers);
        batch.insertAll(_db.entries, b.entries);
        batch.insertAll(_db.usuals, b.usuals);
      });
      await repo.setLastBackup(b.madeAt);
    });
  }

  void _check(BackupContents b) {
    final types = {for (final t in b.trackers) t.id: t.type};
    Never bad() => throw const DamagedBackup();
    if (types.length != b.trackers.length) bad();
    if ({for (final e in b.entries) e.id}.length != b.entries.length) bad();
    if ({for (final u in b.usuals) u.id}.length != b.usuals.length) bad();
    for (final e in b.entries) {
      checkValue(types[e.trackerId] ?? bad(), e.number, e.words);
    }
    for (final u in b.usuals) {
      checkValue(types[u.trackerId] ?? bad(), u.number, u.words);
    }
    for (final t in b.trackers) {
      if ((t.goalKind == null) != (t.goalValue == null)) bad();
    }
  }

  // Written out by hand so that renaming something in the app can never
  // silently change the file format.

  static int _ms(DateTime t) => t.toUtc().millisecondsSinceEpoch;
  static DateTime _time(Object? ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms as int, isUtc: true);
  static double? _double(Object? n) => (n as num?)?.toDouble();
  static List<String> _tags(Object? t) => (t as List).cast<String>().toList();

  static Map<String, Object?> _trackerOut(Tracker t) => {
    'id': t.id,
    'name': t.name,
    'type': t.type.code,
    'unit': t.unit,
    'usual_amount': t.usualAmount,
    'goal_kind': t.goalKind?.code,
    'goal_value': t.goalValue,
    'show_on_today': t.showOnToday,
    'hidden': t.hidden,
    'sort_order': t.sortOrder,
    'created_at': _ms(t.createdAt),
  };

  static Tracker _trackerIn(Map<String, Object?> m) => Tracker(
    id: m['id'] as String,
    name: m['name'] as String,
    type: TrackerType.fromCode(m['type'] as String),
    unit: m['unit'] as String?,
    usualAmount: _double(m['usual_amount']),
    goalKind: m['goal_kind'] == null
        ? null
        : GoalKind.fromCode(m['goal_kind'] as String),
    goalValue: _double(m['goal_value']),
    showOnToday: m['show_on_today'] as bool,
    hidden: m['hidden'] as bool,
    sortOrder: m['sort_order'] as int,
    createdAt: _time(m['created_at']),
  );

  static Map<String, Object?> _entryOut(Entry e) => {
    'id': e.id,
    'tracker': e.trackerId,
    'at': _ms(e.at),
    'offset_minutes': e.offsetMinutes,
    'day': e.day.toString(),
    'number': e.number,
    'words': e.words,
    'note': e.note,
    'tags': e.tags,
    'created_at': _ms(e.createdAt),
    'updated_at': _ms(e.updatedAt),
  };

  static Entry _entryIn(Map<String, Object?> m) => Entry(
    id: m['id'] as String,
    trackerId: m['tracker'] as String,
    at: _time(m['at']),
    offsetMinutes: m['offset_minutes'] as int,
    day: LocalDay.parse(m['day'] as String),
    number: _double(m['number']),
    words: m['words'] as String?,
    note: m['note'] as String?,
    tags: _tags(m['tags']),
    createdAt: _time(m['created_at']),
    updatedAt: _time(m['updated_at']),
  );

  static Map<String, Object?> _usualOut(Usual u) => {
    'id': u.id,
    'tracker': u.trackerId,
    'label': u.label,
    'number': u.number,
    'words': u.words,
    'tags': u.tags,
    'created_at': _ms(u.createdAt),
  };

  static Usual _usualIn(Map<String, Object?> m) => Usual(
    id: m['id'] as String,
    trackerId: m['tracker'] as String,
    label: m['label'] as String,
    number: _double(m['number']),
    words: m['words'] as String?,
    tags: _tags(m['tags']),
    createdAt: _time(m['created_at']),
  );
}
