import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the database key lives. The rest of the app sees only this, so an
/// iPhone version needs no change elsewhere.
abstract interface class KeyStore {
  Future<String?> read();
  Future<void> write(String key);
}

class PhoneKeyStore implements KeyStore {
  static const _name = 'everybit_database_key';
  static const _storage = FlutterSecureStorage(
    // The default is to wipe the storage after a read error. That would throw
    // away the only key to your entries, so report the error instead.
    aOptions: AndroidOptions(resetOnError: false),
  );

  @override
  Future<String?> read() => _storage.read(key: _name);
  @override
  Future<void> write(String key) => _storage.write(key: _name, value: key);
}
