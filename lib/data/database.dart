import 'dart:convert';

import 'package:drift/drift.dart';

import '../domain/day.dart';
import '../domain/tracker_type.dart';

part 'database.g.dart';

// Design notes
//
// * These tables hold only what you log yourself. Fitbit readings and
//   medicines will get tables of their own, added by raising [schemaVersion]
//   and creating them in `onUpgrade`. Nothing here has to change for that.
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
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer()();
  IntColumn get createdAt => integer().map(const InstantConverter())();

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

@DriftDatabase(tables: [Trackers, Entries, Usuals, Settings])
class EverybitDatabase extends _$EverybitDatabase {
  EverybitDatabase(super.e);

  @override
  int get schemaVersion => 1;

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
        throw StateError(
          'This data was saved by a newer version of Everybit. '
          'Install the newer version to open it.',
        );
      }
      // Later versions add their tables here, one step per version. Wrap the
      // steps in a transaction and set user_version in it, as in onCreate.
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );
}
