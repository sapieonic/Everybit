import 'dart:isolate';
import 'dart:ui';

import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../data/open_database.dart';
import 'key_store.dart';

/// The shape of [withSavedData], so that tests can hand over a database.
typedef OpenData = Future<T?> Function<T>(
  Future<T> Function(EverybitDatabase db) work,
);

const _portName = 'everybit_saved_in_background';

/// Runs [work] with the saved data while the app itself may be closed, then
/// tells an open app to refresh its screens. Returns null without running
/// [work] when there is no saved data yet.
///
/// For code that Android starts by itself: a tap on the widget, or a button on
/// a reminder.
Future<T?> withSavedData<T>(
  Future<T> Function(EverybitDatabase db) work,
) async {
  final folder = await getApplicationSupportDirectory();
  final db = await openExisting(folder, PhoneKeyStore());
  if (db == null) return null;
  try {
    return await work(db);
  } finally {
    await db.close();
    IsolateNameServer.lookupPortByName(_portName)?.send(null);
  }
}

/// Refreshes every screen when something was saved in the background. Called
/// once, by the app.
void refreshAfterBackgroundSaves(EverybitDatabase db) {
  final port = ReceivePort();
  IsolateNameServer.removePortNameMapping(_portName);
  IsolateNameServer.registerPortWithName(port.sendPort, _portName);
  port.listen(
    (_) => db.notifyUpdates({
      for (final t in db.allTables) TableUpdate.onTable(t),
    }),
  );
}
