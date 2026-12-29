import 'dart:convert';

import 'package:drift/drift.dart';

import 'database.dart';

/// A form with something in it that was not saved.
typedef FormDraft = ({
  /// Opens the form again.
  String path,

  /// What it is for, such as "Meals".
  String title,

  /// What the form needs to fill itself in, as JSON can hold it.
  Map<String, Object?> fields,
});

/// Keeps unfinished forms for when Android closes the app behind your back.
///
/// They are in the Settings table, so encrypted like everything else and never
/// in a backup. Android's own way, state restoration, would hand the text to
/// the system.
class DraftStore {
  DraftStore(this.db, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final EverybitDatabase db;
  final DateTime Function() _now;

  /// After this you would no longer know what it was about.
  static const keptFor = Duration(days: 1);

  static const _prefix = 'draft ';

  Future<void> keep(FormDraft draft) => db
      .into(db.settings)
      .insertOnConflictUpdate(
        Setting(
          key: '$_prefix${draft.path}',
          value: jsonEncode({
            'title': draft.title,
            'kept_at': _now().millisecondsSinceEpoch,
            'fields': draft.fields,
          }),
        ),
      );

  /// All of them, by path.
  Stream<List<FormDraft>> watch() =>
      _all().watch().map((rows) => [for (final s in rows) ?_read(s)]);

  /// Hands over the draft of the form at [path], or null without one. From here
  /// on the form itself holds it.
  Future<FormDraft?> take(String path) => db.transaction(() async {
    final saved = await (db.select(
      db.settings,
    )..where((s) => s.key.equals('$_prefix$path'))).getSingleOrNull();
    if (saved == null) return null;
    await drop(path);
    return _read(saved);
  });

  Future<void> drop(String path) => (db.delete(
    db.settings,
  )..where((s) => s.key.equals('$_prefix$path'))).go();

  Future<void> forgetOld() => db.transaction(() async {
    for (final s in await _all().get()) {
      if (_read(s) == null) await drop(s.key.substring(_prefix.length));
    }
  });

  /// Removes those about a tracker, an entry or a medicine that is not one of
  /// [ids]. After a restore there may be nothing left to open them with.
  Future<void> keepOnly(Set<String> ids) => db.transaction(() async {
    for (final s in await _all().get()) {
      final path = s.key.substring(_prefix.length);
      // A form for something new has no ID, as in "/medicine".
      final about = Uri.parse(path).pathSegments.skip(1);
      if (!ids.containsAll(about)) await drop(path);
    }
  });

  SimpleSelectStatement<$SettingsTable, Setting> _all() =>
      db.select(db.settings)
        ..where((s) => s.key.like('$_prefix%'))
        ..orderBy([(s) => OrderingTerm(expression: s.key)]);

  /// Null when it is too old, or can't be read.
  FormDraft? _read(Setting s) {
    try {
      final saved = jsonDecode(s.value) as Map<String, Object?>;
      final keptAt = DateTime.fromMillisecondsSinceEpoch(
        saved['kept_at'] as int,
      );
      if (_now().difference(keptAt) >= keptFor) return null;
      return (
        path: s.key.substring(_prefix.length),
        title: saved['title'] as String,
        fields: saved['fields'] as Map<String, Object?>,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}
