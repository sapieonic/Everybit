import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../backup/backup_codec.dart' show NotABackup;

/// Lets you choose where a backup goes, using the phone's own file screen.
abstract interface class BackupFiles {
  /// Returns false if you backed out.
  Future<bool> save(String name, Uint8List bytes);

  /// Returns null if you backed out.
  Future<Uint8List?> pick();
}

class PhoneBackupFiles implements BackupFiles {
  @override
  Future<bool> save(String name, Uint8List bytes) async =>
      await FilePicker.saveFile(fileName: name, bytes: bytes) != null;

  @override
  Future<Uint8List?> pick() async {
    try {
      final file = await FilePicker.pickFile();
      if (file == null) return null;
      // Far above any real backup, and low enough to fit in memory.
      if ((await file.length() ?? 0) > _tooBig) throw const NotABackup();
      return await file.readAsBytes();
    } finally {
      // The picker keeps a copy inside the app. Failing to remove it is no
      // reason to refuse the restore.
      try {
        await FilePicker.clearTemporaryFiles();
      } catch (_) {}
    }
  }

  static const _tooBig = 100 * 1024 * 1024;
}
