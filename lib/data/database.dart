import 'dart:convert';

import 'package:drift/drift.dart';

import 'retry_busy.dart';
import '../domain/day.dart';
import '../domain/health.dart';
import '../domain/medicine.dart';
import '../domain/tracker_type.dart';

part 'database.g.dart';

// Design notes
//
// * What you log yourself, Fitbit readings and medicines each have tables of
//   their own. New kinds of data get new tables, added by raising
//   [EverybitDatabase.schemaVersion] and creating them in `onUpgrade`.
// * Fitbit readings are a copy, and can be fetched again. Everything else
//   exists only here, so it must be in the backup.
// * IDs are random text, not counters, so entries keep their identity through
//   backup, restore and a move to another phone.

class TrackerTypeConverter extends TypeConverter<TrackerType, String> {
  const TrackerTypeConverter();
  @override
  TrackerType fromSql(String v) => TrackerType.fromCode(v);
  @override
  String toSql(TrackerType v) => v.code;
}

class GoalConverter extends TypeConverter<GoalKind, String> {
  const GoalConverter();
  @override
  GoalKind fromSql(String v) => GoalKind.fromCode(v);
  @override
  String toSql(GoalKind v) => v.code;
}

class DayRuleConverter extends TypeConverter<DayRule, String> {
  const DayRuleConverter();
  @override
  DayRule fromSql(String v) => DayRule.fromCode(v);
  @override
  String toSql(DayRule v) => v.code;
}

class DayConverter extends TypeConverter<LocalDay, String> {
  const DayConverter();
  @override
  LocalDay fromSql(String v) => LocalDay.parse(v);
  @override
  String toSql(LocalDay v) => v.toString();
}

/// Milliseconds since 1970, UTC.
class InstantConverter extends TypeConverter<DateTime, int> {
  const InstantConverter();
  @override
  DateTime fromSql(int v) =>
      DateTime.fromMillisecondsSinceEpoch(v, isUtc: true);
  @override
  int toSql(DateTime v) => v.toUtc().millisecondsSinceEpoch;
}

class TagsConverter extends TypeConverter<List<String>, String> {
  const TagsConverter();
  @override
  List<String> fromSql(String v) => (jsonDecode(v) as List).cast<String>();
  @override
  String toSql(List<String> v) => jsonEncode(v);
}

class HealthKindConverter extends TypeConverter<HealthKind, String> {
  const HealthKindConverter();
  @override
  HealthKind fromSql(String v) => HealthKind.fromCode(v);
  @override
  String toSql(HealthKind v) => v.code;
}

class DayMetricConverter extends TypeConverter<DayMetric, String> {
  const DayMetricConverter();
  @override
  DayMetric fromSql(String v) => DayMetric.fromCode(v);
  @override
  String toSql(DayMetric v) => v.code;
}

class DoseStatusConverter extends TypeConverter<DoseStatus, String> {
  const DoseStatusConverter();
  @override
  DoseStatus fromSql(String v) => DoseStatus.fromCode(v);
  @override
  String toSql(DoseStatus v) => v.code;
}

class ClockTimeConverter extends TypeConverter<ClockTime, String> {
  const ClockTimeConverter();
  @override
  ClockTime fromSql(String v) => ClockTime.parse(v);
  @override
  String toSql(ClockTime v) => v.toString();
}

class ClockTimesConverter extends TypeConverter<List<ClockTime>, String> {
  const ClockTimesConverter();
  @override
  List<ClockTime> fromSql(String v) => [
    for (final t in jsonDecode(v) as List) ClockTime.parse(t as String),
  ];
  @override
  String toSql(List<ClockTime> v) => jsonEncode([for (final t in v) '$t']);
}

class WeekdaysConverter extends TypeConverter<Set<int>, String> {
  const WeekdaysConverter();
  @override
  Set<int> fromSql(String v) => (jsonDecode(v) as List).cast<int>().toSet();
  @override
  String toSql(Set<int> v) => jsonEncode(v.toList()..sort());
}

@DataClassName('Tracker')
class Trackers extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get type => text().map(const TrackerTypeConverter())();
  TextColumn get unit => text().nullable()();
  RealColumn get usualAmount => real().nullable()();
  TextColumn get goalKind => text().map(const GoalConverter()).nullable()();
  RealColumn get goalValue => real().nullable()();
  BoolColumn get showOnToday => boolean().withDefault(const Constant(true))();

  /// Deleted in the app: no longer offered, while its entries stay in the
  /// history. The name is from when the app called that "Hide".
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer()();
  IntColumn get createdAt => integer().map(const InstantConverter())();

  /// The code of an icon you picked. Empty means the one that suits the name.
  TextColumn get icon => text().nullable()();

  /// How the entries of one day make one number, if you chose. Empty means
  /// what suits the unit. See `showsLatest` in domain/summary.dart.
  TextColumn get dayRule => text().map(const DayRuleConverter()).nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('Entry')
@TableIndex(name: 'entries_by_day', columns: {#day})
@TableIndex(name: 'entries_by_tracker', columns: {#trackerId, #day})
class Entries extends Table {
  TextColumn get id => text()();
  TextColumn get trackerId => text().references(Trackers, #id)();

  /// The exact instant, and the offset the phone had then, in minutes.
  IntColumn get at => integer().map(const InstantConverter())();
  IntColumn get offsetMinutes => integer()();

  /// The 04:00-to-04:00 day this counts towards.
  TextColumn get day => text().map(const DayConverter())();

  /// Amount, rating, or 1/0 for yes/no. Empty for a words tracker.
  RealColumn get number => real().nullable()();
  TextColumn get words => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get tags =>
      text().map(const TagsConverter()).withDefault(const Constant('[]'))();
  IntColumn get createdAt => integer().map(const InstantConverter())();
  IntColumn get updatedAt => integer().map(const InstantConverter())();

  @override
  Set<Column> get primaryKey => {id};
}

/// Entries you deleted a short while ago, so that you can still get them back.
/// Not part of a backup, as they are on their way out.
@DataClassName('DeletedEntry')
@TableIndex(name: 'deleted_entries_by_day', columns: {#day})
class DeletedEntries extends Table {
  /// The rest is the entry as it was, under the same names as in [Entries].
  TextColumn get id => text()();
  TextColumn get trackerId => text().references(Trackers, #id)();
  IntColumn get at => integer().map(const InstantConverter())();
  IntColumn get offsetMinutes => integer()();
  TextColumn get day => text().map(const DayConverter())();
  RealColumn get number => real().nullable()();
  TextColumn get words => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get tags =>
      text().map(const TagsConverter()).withDefault(const Constant('[]'))();
  IntColumn get createdAt => integer().map(const InstantConverter())();
  IntColumn get updatedAt => integer().map(const InstantConverter())();

  /// What its tracker was then. A "250" for ml means something else in cups.
  TextColumn get type => text().map(const TrackerTypeConverter())();
  TextColumn get unit => text().nullable()();
  IntColumn get deletedAt => integer().map(const InstantConverter())();

  @override
  Set<Column> get primaryKey => {id};
}

/// One-tap items you saved yourself, such as "Breakfast: poha, tea".
@DataClassName('Usual')
class Usuals extends Table {
  TextColumn get id => text()();
  TextColumn get trackerId => text().references(Trackers, #id)();
  TextColumn get label => text()();
  RealColumn get number => real().nullable()();
  TextColumn get words => text().nullable()();
  TextColumn get tags =>
      text().map(const TagsConverter()).withDefault(const Constant('[]'))();
  IntColumn get createdAt => integer().map(const InstantConverter())();

  @override
  Set<Column> get primaryKey => {id};
}

/// Small facts about this installation. Not part of a backup.
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// Choices you made, such as the rules of your own score. Part of a backup.
class Preferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// One record from Health Connect, with all of its values.
@DataClassName('HealthRecord')
@TableIndex(name: 'health_records_by_day', columns: {#day, #kind})
@TableIndex(name: 'health_records_by_time', columns: {#kind, #startAt})
class HealthRecords extends Table {
  /// Health Connect's own ID. A deleted record comes back as only this.
  TextColumn get id => text()();
  TextColumn get kind => text().map(const HealthKindConverter())();
  IntColumn get startAt => integer().map(const InstantConverter())();
  IntColumn get endAt => integer().map(const InstantConverter())();
  IntColumn get offsetMinutes => integer()();

  /// The first calendar day this counts towards. A night counts towards the
  /// day you wake up, with every part of it. See DaySleep.daysOf in domain/sleep.dart.
  TextColumn get day => text().map(const DayConverter())();

  /// The value of a record that has just one.
  RealColumn get number => real().nullable()();

  /// Samples, stages or workout details, as JSON. See domain/health.dart.
  TextColumn get detail => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The daily numbers worked out from [HealthRecords].
///
/// These run from midnight to midnight, unlike your own entries, so that they
/// match what Google Health shows.
@DataClassName('HealthDay')
class HealthDays extends Table {
  TextColumn get day => text().map(const DayConverter())();
  TextColumn get metric => text().map(const DayMetricConverter())();
  RealColumn get value => real()();

  @override
  Set<Column> get primaryKey => {day, metric};
}

@DataClassName('Medicine')
class Medicines extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();

  /// As you would say it, such as "1 tablet". This is how you take it now. What
  /// a day shows is the dose of its schedule.
  TextColumn get dose => text()();
  BoolColumn get remind => boolean().withDefault(const Constant(true))();

  /// Stopped medicines keep their history.
  BoolColumn get stopped => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer()();
  IntColumn get createdAt => integer().map(const InstantConverter())();

  @override
  Set<Column> get primaryKey => {id};
}

/// When a medicine is due, and how much. Changing either ends one schedule and
/// starts another, so that past days keep the doses they really had.
@DataClassName('Schedule')
@TableIndex(name: 'schedules_by_medicine', columns: {#medicineId})
class Schedules extends Table {
  TextColumn get id => text()();
  TextColumn get medicineId => text().references(Medicines, #id)();
  TextColumn get firstDay => text().map(const DayConverter())();

  /// The last day it applies to, or empty while it still does.
  TextColumn get lastDay => text().map(const DayConverter()).nullable()();

  /// Empty for a medicine you take only when you need it.
  TextColumn get times => text().map(const ClockTimesConverter())();
  TextColumn get weekdays => text().map(const WeekdaysConverter())();

  /// How much each time, such as "1 tablet".
  TextColumn get dose => text()();

  /// For "every other day" this is 2, counted from [countFrom], and [weekdays]
  /// has all seven. Both are empty when the weekdays say it all.
  ///
  /// [firstDay] can't be what it counts from: it moves when you change the
  /// dose or the times, and the rhythm must not.
  IntColumn get everyDays => integer().nullable()();
  TextColumn get countFrom => text().map(const DayConverter()).nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A dose you took or skipped. A dose with no row has not been answered.
@DataClassName('Dose')
@TableIndex(name: 'doses_by_day', columns: {#day})
class Doses extends Table {
  TextColumn get id => text()();
  TextColumn get medicineId => text().references(Medicines, #id)();

  /// The 04:00-to-04:00 day and the clock time it was due.
  TextColumn get day => text().map(const DayConverter())();
  TextColumn get due => text().map(const ClockTimeConverter())();
  TextColumn get status => text().map(const DoseStatusConverter())();

  /// When you took or skipped it.
  IntColumn get at => integer().map(const InstantConverter())();
  IntColumn get offsetMinutes => integer()();
  IntColumn get createdAt => integer().map(const InstantConverter())();
  IntColumn get updatedAt => integer().map(const InstantConverter())();

  @override
  Set<Column> get primaryKey => {id};
  @override
  List<Set<Column>> get uniqueKeys => [
    {medicineId, day, due},
  ];
}

/// An answer from Explain, with the numbers it was given.
@DataClassName('Explanation')
class Explanations extends Table {
  TextColumn get id => text()();
  TextColumn get question => text()();
  TextColumn get answer => text()();

  /// The facts handed to the AI, as text.
  TextColumn get facts => text()();
  IntColumn get createdAt => integer().map(const InstantConverter())();

  @override
  Set<Column> get primaryKey => {id};
}

/// The data was saved by a newer version of the app than this one.
class NewerData implements Exception {
  const NewerData();
  @override
  String toString() => 'This data was saved by a newer version of Everybit.';
}

@DriftDatabase(
  tables: [
    Trackers,
    Entries,
    DeletedEntries,
    Usuals,
    Settings,
    Preferences,
    HealthRecords,
    HealthDays,
    Medicines,
    Schedules,
    Doses,
    Explanations,
  ],
)
class EverybitDatabase extends _$EverybitDatabase {
  EverybitDatabase(super.e);

  @override
  int get schemaVersion => 5;

  /// Runs again when the widget or a reminder was saving at the same moment, so
  /// [action] must only touch the database.
  @override
  Future<T> transaction<T>(
    Future<T> Function() action, {
    bool requireNew = false,
  }) => retryBusy(() => super.transaction(action, requireNew: requireNew));

  @override
  MigrationStrategy get migration => MigrationStrategy(
    // In a transaction with the version number, so that a phone that dies
    // halfway leaves either the old database or the new one, never a mix.
    onCreate: (m) => transaction(() async {
      await m.createAll();
      await customStatement('PRAGMA user_version = $schemaVersion');
    }),
    onUpgrade: (m, from, to) async {
      if (from > to) {
        // An older app must never "upgrade" a newer database.
        throw const NewerData();
      }
      // One step per version, all in a transaction with the version number, as
      // in onCreate.
      await transaction(() async {
        // The widget may have upgraded it a moment ago, from the background.
        final now = await customSelect('PRAGMA user_version').getSingle();
        if (now.read<int>('user_version') == to) return;
        if (from < 2) {
          await m.createTable(preferences);
          await m.createTable(healthRecords);
          await m.createIndex(healthRecordsByDay);
          await m.createIndex(healthRecordsByTime);
          await m.createTable(healthDays);
          await m.createTable(medicines);
          await m.createTable(schedules);
          await m.createIndex(schedulesByMedicine);
          await m.createTable(doses);
          await m.createIndex(dosesByDay);
          await m.createTable(explanations);
        } else if (from < 3) {
          // Version 2 knew only one dose per medicine, so that is what all of
          // its days get.
          await m.alterTable(
            TableMigration(
              schedules,
              newColumns: [
                schedules.dose,
                schedules.everyDays,
                schedules.countFrom,
              ],
              columnTransformer: {
                schedules.dose: const CustomExpression<String>(
                  '(SELECT m.dose FROM medicines m '
                  'WHERE m.id = schedules.medicine_id)',
                ),
              },
            ),
          );
        }
        if (from < 4) await m.addColumn(trackers, trackers.icon);
        if (from < 5) {
          await m.addColumn(trackers, trackers.dayRule);
          await m.createTable(deletedEntries);
          await m.createIndex(deletedEntriesByDay);
          // Coming from an older version, the steps above have just made this
          // table in its newest form.
          if (from >= 3) {
            await m.addColumn(schedules, schedules.everyDays);
            await m.addColumn(schedules, schedules.countFrom);
          }
        }
        await customStatement('PRAGMA user_version = $to');
      });
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );
}
