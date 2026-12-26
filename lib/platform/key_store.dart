import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where database keys live. The rest of the app sees only this, so an iPhone
/// version needs no change elsewhere.
///
/// Each database file has its own [slot], so starting a new file never touches
/// the key to an older one.
abstract interface class KeyStore {
  Future<String?> read(String slot);
  Future<void> write(String slot, String key);
}

class PhoneKeyStore implements KeyStore {
  static const _name = 'database_key';

  static FlutterSecureStorage _storage(String slot) => FlutterSecureStorage(
    aOptions: AndroidOptions(
      // Separate storage for each slot, so damage in one leaves others usable.
      storageNamespace: slot,
      // The default is to wipe the storage after a read error. That would
      // throw away the only key to your entries, so report the error instead.
      resetOnError: false,
    ),
  );

  @override
  Future<String?> read(String slot) => _storage(slot).read(key: _name);
  @override
  Future<void> write(String slot, String key) =>
      _storage(slot).write(key: _name, value: key);
}
