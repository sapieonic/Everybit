import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/backup/backup_codec.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/platform/backup_files.dart';
import 'package:everybit/platform/key_store.dart';

/// Cheap password work, so tests are fast. One test uses the real setting.
const quick = KdfCost(memoryKiB: 1024, iterations: 1);

const india = Duration(hours: 5, minutes: 30);

/// A wall-clock time in India, whatever zone the test machine is in.
Moment at(int y, int mo, int d, int h, [int mi = 0]) =>
    Moment.fromWall(DateTime.utc(y, mo, d, h, mi), india);

Repository memoryRepo({DateTime Function()? now}) {
  // Tests open a source and a target database side by side.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return Repository(EverybitDatabase(NativeDatabase.memory()), now: now);
}

const water = TrackerDraft(
  name: 'Water',
  type: TrackerType.amount,
  unit: 'ml',
  usualAmount: 250,
  goalKind: GoalKind.atLeast,
  goalValue: 2000,
);

/// A clock that moves on a second each time it is read, so that a mixed-up or
/// reset timestamp shows.
DateTime Function() ticking() {
  var t = DateTime.utc(2026, 12, 26, 10);
  return () => t = t.add(const Duration(seconds: 1));
}

class MemoryKeys implements KeyStore {
  final keys = <String, String>{};

  /// Slots that fail every time, like damaged storage on a real phone.
  final broken = <String>{};

  /// The number of the read that fails, counted from now, like storage that
  /// fails for a moment.
  int? failsAtRead;

  /// Accepts keys and loses them.
  bool forgets = false;

  @override
  Future<String?> read(String slot) async {
    final n = failsAtRead;
    if (n != null) failsAtRead = n == 1 ? null : n - 1;
    if (n == 1 || broken.contains(slot)) throw StateError('broken');
    return keys[slot];
  }

  @override
  Future<void> write(String slot, String key) async {
    if (broken.contains(slot)) throw StateError('broken');
    if (!forgets) keys[slot] = key;
  }
}

class MemoryFiles implements BackupFiles {
  Uint8List? saved;
  String? name;

  /// What saving does. The person can cancel, and storage can fail.
  bool Function() outcome = () => true;
  @override
  Future<bool> save(String n, Uint8List bytes) async {
    name = n;
    if (!outcome()) return false;
    saved = bytes;
    return true;
  }

  @override
  Future<Uint8List?> pick() async => saved;
}

/// Every field as text, because two equal tag lists are not `==` in Dart.
List<String> fields(Iterable<Object> rows) => [for (final r in rows) '$r'];
