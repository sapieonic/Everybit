import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Why a backup could not be opened, in words fit for the screen.
sealed class BackupProblem implements Exception {
  const BackupProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

class WrongPassword extends BackupProblem {
  const WrongPassword()
    : super('That password doesn’t open this backup. Nothing was changed.');
}

class NotABackup extends BackupProblem {
  const NotABackup()
    : super('This isn’t an Everybit backup file. Nothing was changed.');
}

class DamagedBackup extends BackupProblem {
  const DamagedBackup()
    : super(
        'This backup file is damaged or incomplete. Nothing was changed. '
        'Try another copy of it.',
      );
}

class NewerBackup extends BackupProblem {
  const NewerBackup()
    : super(
        'This backup was made by a newer version of Everybit. '
        'Update the app, then try again. Nothing was changed.',
      );
}

class BackupNotSaved extends BackupProblem {
  const BackupNotSaved()
    : super(
        'Your backup was not saved. Try again, or choose another place for it.',
      );
}

/// How hard it is to guess the password. Stored in each file, so these can be
/// raised later without breaking old backups.
class KdfCost {
  const KdfCost({this.memoryKiB = 19456, this.iterations = 3});
  final int memoryKiB;
  final int iterations;
}

/// Locks and unlocks backup files.
///
/// Layout: magic, format version, header length, header (JSON), encrypted
/// data, tag, then a SHA-256 of everything before it. The checksum tells a
/// damaged file apart from a wrong password. The header is covered by the
/// AES-GCM tag as well.
class BackupCodec {
  static const _magic = 'EVERYBIT';
  static const _version = 1;

  /// How long everything before the header is.
  static const _fixed = _magic.length + 1 + 4;
  static const minPasswordLength = 8;

  /// Runs away from the screen's own thread, as the key takes real work.
  static Future<Uint8List> lock(
    Map<String, Object?> data,
    String password, {
    KdfCost cost = const KdfCost(),
  }) => Isolate.run(() => _lock(data, password, cost));

  static Future<Map<String, Object?>> unlock(Uint8List file, String password) =>
      Isolate.run(() => _unlock(file, password));

  /// Throws when [file] can't be a backup that this app opens, whatever the
  /// password. Fast enough to ask before you type one.
  static Future<void> check(Uint8List file) async {
    if (file.length < _magic.length ||
        !_same(file.sublist(0, _magic.length), ascii.encode(_magic))) {
      throw const NotABackup();
    }
    if (file.length < _fixed + 16 + 32) throw const DamagedBackup();
    final body = Uint8List.sublistView(file, 0, file.length - 32);
    final sum = await const DartSha256().hash(body);
    if (!_same(sum.bytes, file.sublist(file.length - 32))) {
      throw const DamagedBackup();
    }
    if (file[_magic.length] > _version) throw const NewerBackup();
  }

  static Future<Uint8List> _lock(
    Map<String, Object?> data,
    String password,
    KdfCost cost,
  ) async {
    final random = Random.secure();
    List<int> bytes(int n) => [for (var i = 0; i < n; i++) random.nextInt(256)];
    final salt = bytes(16), nonce = bytes(12);
    final keys = await _keys(password, salt, cost.memoryKiB, cost.iterations);
    final header = utf8.encode(
      jsonEncode({
        'kdf': 'argon2id',
        'memory': cost.memoryKiB,
        'iterations': cost.iterations,
        'salt': base64Encode(salt),
        'nonce': base64Encode(nonce),
        'check': base64Encode(keys.check),
      }),
    );
    final start = BytesBuilder()
      ..add(ascii.encode(_magic))
      ..addByte(_version)
      ..add((ByteData(4)..setUint32(0, header.length)).buffer.asUint8List())
      ..add(header);
    final aad = start.toBytes();
    final box = await DartAesGcm.with256bits().encrypt(
      gzip.encode(utf8.encode(jsonEncode(data))),
      secretKey: SecretKeyData(keys.data),
      nonce: nonce,
      aad: aad,
    );
    final body =
        (BytesBuilder()
              ..add(aad)
              ..add(box.cipherText)
              ..add(box.mac.bytes))
            .toBytes();
    final sum = await const DartSha256().hash(body);
    return (BytesBuilder()
          ..add(body)
          ..add(sum.bytes))
        .toBytes();
  }

  static Future<Map<String, Object?>> _unlock(
    Uint8List file,
    String password,
  ) async {
    await BackupCodec.check(file);
    final body = Uint8List.sublistView(file, 0, file.length - 32);
    final headerEnd =
        _fixed + ByteData.sublistView(file).getUint32(_magic.length + 1);
    if (headerEnd > body.length - 16) throw const DamagedBackup();
    final ({List<int> data, List<int> check}) keys;
    final List<int> nonce, check;
    try {
      final h = jsonDecode(utf8.decode(body.sublist(_fixed, headerEnd))) as Map;
      final memory = h['memory'] as int, iterations = h['iterations'] as int;
      // A strange file must not be able to use up the phone's memory.
      if (h['kdf'] != 'argon2id' ||
          memory < 1024 ||
          memory > 262144 ||
          iterations < 1 ||
          iterations > 10) {
        throw const DamagedBackup();
      }
      nonce = base64Decode(h['nonce'] as String);
      check = base64Decode(h['check'] as String);
      final salt = base64Decode(h['salt'] as String);
      if (nonce.length != 12 || salt.length < 8) throw const DamagedBackup();
      keys = await _keys(password, salt, memory, iterations);
    } on FormatException {
      throw const DamagedBackup();
    } on TypeError {
      throw const DamagedBackup();
    }
    if (!_same(check, keys.check)) throw const WrongPassword();
    try {
      final clear = await DartAesGcm.with256bits().decrypt(
        SecretBox(
          body.sublist(headerEnd, body.length - 16),
          nonce: nonce,
          mac: Mac(body.sublist(body.length - 16)),
        ),
        secretKey: SecretKeyData(keys.data),
        aad: body.sublist(0, headerEnd),
      );
      return (jsonDecode(utf8.decode(gzip.decode(clear))) as Map)
          .cast<String, Object?>();
    } on SecretBoxAuthenticationError {
      throw const DamagedBackup();
    } on FormatException {
      throw const DamagedBackup();
    } on TypeError {
      throw const DamagedBackup();
    }
  }

  /// One slow step from the password, then two unrelated keys from that: one
  /// to encrypt, one stored in the file to recognise the right password.
  static Future<({List<int> data, List<int> check})> _keys(
    String password,
    List<int> salt,
    int memoryKiB,
    int iterations,
  ) async {
    final master = await DartArgon2id(
      memory: memoryKiB,
      iterations: iterations,
      parallelism: 1,
      hashLength: 32,
      maxIsolates: 0,
    ).deriveKey(secretKey: SecretKeyData(utf8.encode(password)), nonce: salt);
    final hmac = DartHmac(const DartSha256());
    Future<List<int>> derive(String use) async =>
        (await hmac.calculateMac(utf8.encode(use), secretKey: master)).bytes;
    return (
      data: await derive('everybit backup data'),
      check: await derive('everybit backup password check'),
    );
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
