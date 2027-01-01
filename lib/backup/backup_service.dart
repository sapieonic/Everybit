import 'dart:typed_data';

import '../data/database.dart';
import '../data/draft_store.dart';
import '../data/repository.dart';
import '../domain/day.dart';
import '../domain/evening_reminder.dart';
import '../domain/medicine.dart';
import '../domain/tracker_type.dart';
import 'backup_codec.dart';

/// What is inside a backup that has been opened and checked, but not restored.
class BackupContents {
  BackupContents({
    required this.madeAt,
    required this.trackers,
    required this.entries,
    required this.usuals,
    required this.medicines,
    required this.schedules,
    required this.doses,
    required this.explanations,
    required this.preferences,
  });

  final DateTime madeAt;
  final List<Tracker> trackers;
  final List<Entry> entries;
  final List<Usual> usuals;
  final List<Medicine> medicines;
  final List<Schedule> schedules;
  final List<Dose> doses;
  final List<Explanation> explanations;
  final List<Preference> preferences;

  /// Whether it brings reminders, for which the phone has to be asked.
  bool get reminds =>
      medicines.any((m) => m.remind && !m.stopped) ||
      preferences.any(
        (p) => p.key == EveningChoice.key && EveningChoice.decode(p.value).on,
      );
}

/// What restoring a backup would take away.
class BackupLoss {
  const BackupLoss({required this.doses, required this.onlySince});

  /// Whether marked doses are among it.
  final bool doses;

  /// Whether all of it is from after the backup was made. Otherwise the app has
  /// older things that never were in this backup, such as one of another phone.
  final bool onlySince;
}

/// Turns your data into a locked file, and back.
class BackupService {
  BackupService(this.repo, {this.cost = const KdfCost()});

  final Repository repo;
  final KdfCost cost;
  EverybitDatabase get _db => repo.db;

  /// Version of the data inside the file, separate from the file's own layout.
  /// Raise it when anything else you enter joins the backup, and give older
  /// files a sensible default in [open].
  ///
  /// 1: trackers, entries and usuals.
  /// 2: also medicines, explanations and preferences.
  /// 3: each schedule has its own dose.
  /// 4: a tracker can have an icon.
  /// 5: a tracker can say how its day is counted, and a schedule can skip days.
  static const _dataVersion = 5;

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
        'medicines': [
          for (final m in await _db.select(_db.medicines).get())
            _medicineOut(m),
        ],
        'schedules': [
          for (final s in await _db.select(_db.schedules).get())
            _scheduleOut(s),
        ],
        'doses': [
          for (final d in await _db.select(_db.doses).get()) _doseOut(d),
        ],
        'explanations': [
          for (final x in await _db.select(_db.explanations).get())
            _explanationOut(x),
        ],
        'preferences': [
          for (final p in await _db.select(_db.preferences).get())
            {'key': p.key, 'value': p.value},
        ],
      },
    );
    return BackupCodec.lock(data, password, cost: cost);
  }

  /// Opens and checks a file completely. Never touches the database.
  Future<BackupContents> open(Uint8List file, String password) async {
    final data = await BackupCodec.unlock(file, password);
    try {
      final version = data['data_version'] as int;
      if (version > _dataVersion) throw const NewerBackup();
      List<T> list<T>(
        String key,
        T Function(Map<String, Object?>) read, {
        int since = 1,
      }) => [
        // A list that this version should have, but does not, is damage.
        if (version >= since)
          for (final m in data[key] as List) read((m as Map).cast()),
      ];
      final medicines = list('medicines', _medicineIn, since: 2);
      final doseNow = {for (final m in medicines) m.id: m.dose};
      final contents = BackupContents(
        madeAt: DateTime.parse(data['made_at'] as String),
        trackers: list('trackers', _trackerIn),
        entries: list('entries', _entryIn),
        usuals: list('usuals', _usualIn),
        medicines: medicines,
        schedules: list(
          'schedules',
          (m) => _scheduleIn({
            ...m,
            // Before version 3 there was only one dose per medicine.
            if (version < 3) 'dose': doseNow[m['medicine']],
          }),
          since: 2,
        ),
        doses: list('doses', _doseIn, since: 2),
        explanations: list('explanations', _explanationIn, since: 2),
        preferences: list(
          'preferences',
          (m) =>
              Preference(key: m['key'] as String, value: m['value'] as String),
          since: 2,
        ),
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
    } on RangeError {
      // Such as a time in the year 300,000.
      throw const DamagedBackup();
    }
  }

  /// What you entered that is not in [b], or null when there is nothing. The
  /// trackers aren't looked at: a new app has a few that nobody added.
  Future<BackupLoss?> lossFrom(BackupContents b) async {
    bool isNew(DateTime at) => at.isAfter(b.madeAt);
    final entries = {for (final e in b.entries) e.id: e.updatedAt};
    final doses = {for (final d in b.doses) d.id: d.updatedAt};
    final usuals = {for (final u in b.usuals) u.id};
    final answers = {for (final x in b.explanations) x.id};
    final medicines = {for (final m in b.medicines) m.id: m};
    final schedules = {for (final s in b.schedules) '$s'};
    final lostDoses = [
      for (final d in await _db.select(_db.doses).get())
        if (doses[d.id] != d.updatedAt) isNew(d.updatedAt),
    ];
    // For each thing that goes, whether it is newer than the backup.
    final lost = [
      ...lostDoses,
      for (final e in await _db.select(_db.entries).get())
        if (entries[e.id] != e.updatedAt) isNew(e.updatedAt),
      for (final u in await _db.select(_db.usuals).get())
        if (!usuals.contains(u.id)) isNew(u.createdAt),
      for (final x in await _db.select(_db.explanations).get())
        if (!answers.contains(x.id)) isNew(x.createdAt),
      for (final m in await _db.select(_db.medicines).get())
        // One that is in the backup too was changed after it.
        if (medicines[m.id] != m)
          medicines.containsKey(m.id) || isNew(m.createdAt),
      for (final s in await _db.select(_db.schedules).get())
        if (!schedules.contains('$s') && medicines.containsKey(s.medicineId))
          true,
    ];
    return lost.isEmpty
        ? null
        : BackupLoss(
            doses: lostDoses.isNotEmpty,
            onlySince: !lost.contains(false),
          );
  }

  /// Replaces everything you entered with the backup, in one step. If any part
  /// fails, the database rolls back to what it was. Fitbit data stays, because
  /// it is only a copy and is not in the backup.
  Future<void> restore(BackupContents b) async {
    await _db.transaction(() async {
      await _db.delete(_db.preferences).go();
      await _db.delete(_db.explanations).go();
      await _db.delete(_db.doses).go();
      await _db.delete(_db.schedules).go();
      await _db.delete(_db.medicines).go();
      await _db.delete(_db.usuals).go();
      await _db.delete(_db.entries).go();
      await _db.delete(_db.deletedEntries).go();
      await _db.delete(_db.trackers).go();
      await _db.batch((batch) {
        batch.insertAll(_db.trackers, b.trackers);
        batch.insertAll(_db.entries, b.entries);
        batch.insertAll(_db.usuals, b.usuals);
        batch.insertAll(_db.medicines, b.medicines);
        batch.insertAll(_db.schedules, b.schedules);
        batch.insertAll(_db.doses, b.doses);
        batch.insertAll(_db.explanations, b.explanations);
        batch.insertAll(_db.preferences, b.preferences);
      });
      await DraftStore(_db).keepOnly({
        for (final t in b.trackers) t.id,
        for (final e in b.entries) e.id,
        for (final m in b.medicines) m.id,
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

    void unique(Iterable<Object> keys) {
      if (keys.toSet().length != keys.length) bad();
    }

    final medicines = {for (final m in b.medicines) m.id};
    unique([for (final m in b.medicines) m.id]);
    unique([for (final s in b.schedules) s.id]);
    unique([for (final d in b.doses) d.id]);
    unique([for (final d in b.doses) '${d.medicineId} ${d.day} ${d.due}']);
    unique([for (final x in b.explanations) x.id]);
    unique([for (final p in b.preferences) p.key]);
    for (final s in b.schedules) {
      if (!medicines.contains(s.medicineId)) bad();
      checkSchedule(
        s.times,
        s.weekdays,
        everyDays: s.everyDays,
        countFrom: s.countFrom,
      );
    }
    for (final d in b.doses) {
      if (!medicines.contains(d.medicineId)) bad();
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
    'icon': t.icon,
    'day_rule': t.dayRule?.code,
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
    icon: m['icon'] as String?,
    dayRule: m['day_rule'] == null
        ? null
        : DayRule.fromCode(m['day_rule'] as String),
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

  static Map<String, Object?> _medicineOut(Medicine m) => {
    'id': m.id,
    'name': m.name,
    'dose': m.dose,
    'remind': m.remind,
    'stopped': m.stopped,
    'sort_order': m.sortOrder,
    'created_at': _ms(m.createdAt),
  };

  static Medicine _medicineIn(Map<String, Object?> m) => Medicine(
    id: m['id'] as String,
    name: m['name'] as String,
    dose: m['dose'] as String,
    remind: m['remind'] as bool,
    stopped: m['stopped'] as bool,
    sortOrder: m['sort_order'] as int,
    createdAt: _time(m['created_at']),
  );

  static Map<String, Object?> _scheduleOut(Schedule s) => {
    'id': s.id,
    'medicine': s.medicineId,
    'first_day': '${s.firstDay}',
    'last_day': s.lastDay?.toString(),
    'times': [for (final t in s.times) '$t'],
    'weekdays': s.weekdays.toList()..sort(),
    'dose': s.dose,
    'every_days': s.everyDays,
    'count_from': s.countFrom?.toString(),
  };

  static Schedule _scheduleIn(Map<String, Object?> m) => Schedule(
    id: m['id'] as String,
    medicineId: m['medicine'] as String,
    firstDay: LocalDay.parse(m['first_day'] as String),
    lastDay: m['last_day'] == null
        ? null
        : LocalDay.parse(m['last_day'] as String),
    times: [for (final t in m['times'] as List) ClockTime.parse(t as String)],
    weekdays: (m['weekdays'] as List).cast<int>().toSet(),
    dose: m['dose'] as String,
    everyDays: m['every_days'] as int?,
    countFrom: m['count_from'] == null
        ? null
        : LocalDay.parse(m['count_from'] as String),
  );

  static Map<String, Object?> _doseOut(Dose d) => {
    'id': d.id,
    'medicine': d.medicineId,
    'day': '${d.day}',
    'due': '${d.due}',
    'status': d.status.code,
    'at': _ms(d.at),
    'offset_minutes': d.offsetMinutes,
    'created_at': _ms(d.createdAt),
    'updated_at': _ms(d.updatedAt),
  };

  static Dose _doseIn(Map<String, Object?> m) => Dose(
    id: m['id'] as String,
    medicineId: m['medicine'] as String,
    day: LocalDay.parse(m['day'] as String),
    due: ClockTime.parse(m['due'] as String),
    status: DoseStatus.fromCode(m['status'] as String),
    at: _time(m['at']),
    offsetMinutes: m['offset_minutes'] as int,
    createdAt: _time(m['created_at']),
    updatedAt: _time(m['updated_at']),
  );

  static Map<String, Object?> _explanationOut(Explanation x) => {
    'id': x.id,
    'question': x.question,
    'answer': x.answer,
    'facts': x.facts,
    'created_at': _ms(x.createdAt),
  };

  static Explanation _explanationIn(Map<String, Object?> m) => Explanation(
    id: m['id'] as String,
    question: m['question'] as String,
    answer: m['answer'] as String,
    facts: m['facts'] as String,
    createdAt: _time(m['created_at']),
  );
}
