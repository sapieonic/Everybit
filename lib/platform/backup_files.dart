import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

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
  Future<Uint8List?> pick() async =>
      (await FilePicker.pickFile())?.readAsBytes();
}
