import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
// These two come along with image_picker, which has no setting of its own for
// Android's photo picker.
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    show ImagePickerPlatform;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A picture of food, small and without where or when it was taken.
class FoodPhoto {
  const FoodPhoto(this.bytes, this.mime);
  final Uint8List bytes;

  /// `image/jpeg` or `image/png`.
  final String mime;
}

/// Why there is no photo, other than that you cancelled.
enum PhotoProblem {
  /// No camera, or Android won't open it.
  noCamera,

  /// Not a picture that can be read.
  unreadable,
}

class PhotoException implements Exception {
  const PhotoException(this.problem);
  final PhotoProblem problem;
  @override
  String toString() => 'PhotoException(${problem.name})';
}

/// The phone's own camera and photo picker. Tests replace it. Every method
/// throws a [PhotoException], and gives null when you cancel.
abstract interface class FoodCamera {
  Future<FoodPhoto?> take();
  Future<FoodPhoto?> choose();

  /// A photo you took just before Android closed Everybit for lack of memory.
  Future<FoodPhoto?> lost();

  /// Deletes what was left behind a day or more ago, as no form waits for it
  /// any more. Never throws.
  Future<void> tidy();
}

/// Opens the phone's own camera app and photo picker. Neither needs a
/// permission: Everybit only gets the one picture you take or choose.
class PhoneFoodCamera implements FoodCamera {
  PhoneFoodCamera({Future<Directory> Function()? cache})
    : _cache = cache ?? getTemporaryDirectory;

  final Future<Directory> Function() _cache;
  final _picker = ImagePicker();

  /// Enough to recognise food, and quick to send.
  static const _longSide = 1024.0;
  static const _quality = 80;

  /// Far above any picture of that size. Android passes on a file as it is when
  /// it can't make it smaller.
  static const _tooBig = 20 * 1024 * 1024;

  /// Whether the camera or the picker is open. Then no file may be cleared away
  /// yet, as it could be the picture on its way.
  static var _open = false;

  @override
  Future<FoodPhoto?> take() => _pick(ImageSource.camera);

  @override
  Future<FoodPhoto?> choose() {
    // Without this, Android 15 and older show a file screen instead.
    final android = ImagePickerPlatform.instance;
    if (android is ImagePickerAndroid) android.useAndroidPhotoPicker = true;
    return _pick(ImageSource.gallery);
  }

  Future<FoodPhoto?> _pick(ImageSource source) => _alone(() async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: _longSide,
        maxHeight: _longSide,
        imageQuality: _quality,
        requestFullMetadata: false,
      );
      final photo = file == null ? null : await _read(file.path);
      await _clear();
      return photo;
    } on PlatformException catch (e) {
      // A second tap. The screen that the first one opened is still there.
      if (e.code == 'already_active') return null;
      await _clear();
      throw _problem(e, source);
    } on MissingPluginException {
      throw const PhotoException(PhotoProblem.noCamera);
    } on PhotoException {
      await _clear();
      rethrow;
    }
  });

  @override
  Future<FoodPhoto?> lost() => _alone(() async {
    final LostDataResponse found;
    try {
      found = await _picker.retrieveLostData();
    } on UnimplementedError {
      return null; // Only Android closes an app behind an open camera.
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    final file = found.file, e = found.exception;
    if (file == null) {
      // Something new may be a photo that Android is still handing over, which
      // the next call finds.
      await _clear(olderThan: const Duration(hours: 1));
      if (e != null) throw _problem(e, ImageSource.camera);
      return null;
    }
    try {
      return await _read(file.path);
    } finally {
      await _clear();
    }
  });

  @override
  Future<void> tidy() => _clear(olderThan: const Duration(days: 1));

  static Future<FoodPhoto?> _alone(Future<FoodPhoto?> Function() job) async {
    if (_open) return null;
    _open = true;
    try {
      return await job();
    } finally {
      _open = false;
    }
  }

  static PhotoException _problem(PlatformException e, ImageSource source) =>
      PhotoException(switch (e.code) {
        'camera_access_denied' ||
        'no_available_camera' => PhotoProblem.noCamera,
        'no_valid_image_uri' => PhotoProblem.unreadable,
        _ when source == ImageSource.camera => PhotoProblem.noCamera,
        _ => PhotoProblem.unreadable,
      });

  static Future<FoodPhoto> _read(String path) async {
    try {
      final file = File(path);
      if (await file.length() <= _tooBig) {
        return await compute(_prepare, await file.readAsBytes());
      }
    } on FileSystemException {
      // Gone, or not ours to read.
    }
    throw const PhotoException(PhotoProblem.unreadable);
  }

  /// Deletes what image_picker leaves in the app's cache, as a photo is not
  /// kept. It deletes nothing of that itself, but for a photo it made smaller:
  ///
  /// - `scaled_…`, the small copy we get, from the camera and the picker
  /// - `<uuid>/…`, the full copy of a picture you chose
  /// - `<uuid><number>.jpg`, what the camera wrote, when you cancelled or when
  ///   Android closed the app behind it
  ///
  /// Everything else in the cache stays, and so does a file anywhere else. A
  /// file that can't be deleted is no reason to refuse the photo, and the next
  /// time tries again.
  Future<void> _clear({Duration olderThan = Duration.zero}) async {
    try {
      final cache = await _cache();
      await for (final left in cache.list(followLinks: false)) {
        final name = p.basename(left.path);
        final theirs = left is Directory
            ? _pickedFolder.hasMatch(name)
            : name.startsWith('scaled_') || _cameraFile.hasMatch(name);
        if (!theirs) continue;
        try {
          if (olderThan > Duration.zero) {
            final changed = (await left.stat()).modified;
            if (DateTime.now().difference(changed) < olderThan) continue;
          }
          await left.delete(recursive: true);
        } on FileSystemException {
          // On to the next one.
        }
      }
    } on Exception {
      // No cache to look in.
    }
  }

  static const _uuid = r'[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}';
  static final _pickedFolder = RegExp('^$_uuid\$');
  static final _cameraFile = RegExp('^$_uuid-?\\d+\\.jpg\$');
}

FoodPhoto _prepare(Uint8List bytes) => upright(withoutDetails(bytes));

/// Many phones keep a photo as the camera lay, with a note of how far to turn
/// it. Not every AI reads that note, and would see the food on its side. So this
/// turns the picture itself, and the note goes too.
FoodPhoto upright(FoodPhoto photo) {
  if (photo.mime != 'image/jpeg' || _turnOf(photo.bytes) == null) return photo;
  try {
    final turned = img.bakeOrientation(img.decodeJpg(photo.bytes)!);
    turned.exif.clear();
    return withoutDetails(img.encodeJpg(turned, quality: 85));
  } catch (_) {
    // A kind of JPEG that the package can't read. On its side is better than
    // no photo.
    return photo;
  }
}

/// How far [jpeg], from [withoutDetails], is to be turned. Its note can only be
/// the first or the second part.
int? _turnOf(Uint8List jpeg) {
  final data = ByteData.sublistView(jpeg);
  for (var at = 2; at + 4 <= jpeg.length && at < 40;) {
    final end = at + 2 + data.getUint16(at + 2);
    if (jpeg[at + 1] == 0xE1) {
      return _turnedIn(Uint8List.sublistView(jpeg, at + 10, end));
    }
    at = end;
  }
  return null;
}

/// The same picture, without what else a phone writes into it: the place, the
/// time, the phone itself, a small preview, or words. image_picker copies these
/// even into the picture it makes smaller.
///
/// Keeps only what is needed to show it, so that something unknown goes too.
/// Throws a [PhotoException] for anything but a whole JPEG or PNG.
FoodPhoto withoutDetails(Uint8List bytes) {
  final jpeg = _plainJpeg(bytes);
  if (jpeg != null) return FoodPhoto(jpeg, 'image/jpeg');
  final png = _plainPng(bytes);
  if (png != null) return FoodPhoto(png, 'image/png');
  throw const PhotoException(PhotoProblem.unreadable);
}

/// A JPEG is a row of parts, each with a marker (FF and a number) and mostly a
/// length. Null if [b] isn't a whole one.
Uint8List? _plainJpeg(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  final data = ByteData.sublistView(b);
  Uint8List? jfif;
  int? turned;
  var hasSize = false, hasPicture = false;
  final rest = BytesBuilder(copy: false);

  var at = 2;
  while (at + 2 <= b.length) {
    if (b[at] != 0xFF) return null;
    final marker = b[at + 1];
    if (marker == 0xFF) {
      at++; // Any number of these may stand in front of a marker.
      continue;
    }
    if (marker == 0xD9) {
      if (!hasPicture) return null;
      // The end. Some phones put a short film or more pictures after it.
      return (BytesBuilder(copy: false)
            ..add(const [0xFF, 0xD8])
            ..add(jfif ?? const [])
            ..add(turned == null ? const [] : _turnedExif(turned))
            ..add(rest.takeBytes())
            ..add(const [0xFF, 0xD9]))
          .takeBytes();
    }
    // No other marker without a length belongs here.
    if (marker < 0xC0 || marker >= 0xD0 && marker <= 0xD8) return null;
    if (at + 4 > b.length) return null;
    final length = data.getUint16(at + 2);
    var end = at + 2 + length;
    if (length < 2 || end > b.length) return null;
    final inside = Uint8List.sublistView(b, at + 4, end);

    switch (marker) {
      case 0xE0:
        // Up to its own small preview, which is left out.
        if (_startsWith(inside, 'JFIF\x00') && inside.length >= 14) {
          jfif ??= Uint8List.fromList([
            0xFF, 0xE0, 0, 16, ...inside.take(12), 0, 0, //
          ]);
        }
      case 0xE1:
        if (_startsWith(inside, 'Exif\x00\x00')) {
          turned ??= _turnedIn(Uint8List.sublistView(inside, 6));
        }
      case 0xE2 when _startsWith(inside, 'ICC_PROFILE\x00'):
      case 0xEE when _startsWith(inside, 'Adobe'):
        // What the colours mean.
        rest.add(Uint8List.sublistView(b, at, end));
      case 0xDA:
        // The picture itself has no length. It goes on until a marker other
        // than FF00, which stands for a plain FF, and the eight that only count.
        if (!hasSize) return null;
        hasPicture = true;
        while (end + 1 < b.length &&
            (b[end] != 0xFF ||
                b[end + 1] == 0 ||
                b[end + 1] >= 0xD0 && b[end + 1] <= 0xD7)) {
          end++;
        }
        rest.add(Uint8List.sublistView(b, at, end));
      case <= 0xDD:
        // C4, C8 and CC are tables, and the others up to CF give the size.
        if (marker <= 0xCF && !const {0xC4, 0xC8, 0xCC}.contains(marker)) {
          hasSize = true;
        }
        rest.add(Uint8List.sublistView(b, at, end));
      default:
        break; // For apps, or a comment.
    }
    at = end;
  }
  return null;
}

/// How far the camera was turned, 2 to 8, from the start of Exif data. Null if
/// it was upright, or if that can't be read: the picture is fine without.
int? _turnedIn(Uint8List tiff) {
  if (tiff.length < 8) return null;
  final order = switch ((tiff[0], tiff[1])) {
    (0x49, 0x49) => Endian.little,
    (0x4D, 0x4D) => Endian.big,
    _ => null,
  };
  if (order == null) return null;
  final data = ByteData.sublistView(tiff);
  final list = data.getUint32(4, order);
  if (list + 2 > tiff.length) return null;
  final count = data.getUint16(list, order);
  for (var i = 0; i < count; i++) {
    final entry = list + 2 + i * 12;
    if (entry + 12 > tiff.length) return null;
    if (data.getUint16(entry, order) != _orientation) continue;
    final value = switch (data.getUint16(entry + 2, order)) {
      3 => data.getUint16(entry + 8, order),
      4 => data.getUint32(entry + 8, order),
      _ => 1,
    };
    return value >= 2 && value <= 8 ? value : null;
  }
  return null;
}

const _orientation = 0x0112;

/// Exif data that says how far the camera was turned, and nothing else.
List<int> _turnedExif(int turned) => [
  0xFF, 0xE1, 0, 34, ...'Exif\x00\x00'.codeUnits, //
  ...'MM'.codeUnits, 0, 42, 0, 0, 0, 8, // A list follows at 8,
  0, 1, // of one thing:
  _orientation >> 8, _orientation & 0xFF, 0, 3, 0, 0, 0, 1, 0, turned, 0, 0,
  0, 0, 0, 0, // And no other list.
];

/// The parts of a PNG that decide what you see. All others, such as eXIf, tEXt,
/// zTXt, iTXt and tIME, are left out.
const _pngParts = {
  'IHDR', 'PLTE', 'IDAT', 'IEND', 'tRNS', 'bKGD', //
  'cHRM', 'gAMA', 'sRGB', 'iCCP', 'sBIT', 'cICP',
};

/// A PNG is a row of parts too: a length, a name of four letters, what is in
/// it, and a checksum. Null if [b] isn't a whole one.
Uint8List? _plainPng(Uint8List b) {
  const start = '\x89PNG\r\n\x1A\n';
  if (!_startsWith(b, start)) return null;
  final data = ByteData.sublistView(b);
  final out = BytesBuilder(copy: false)..add(start.codeUnits);
  var hasPicture = false;
  var at = start.length;
  while (at + 12 <= b.length) {
    final end = at + 12 + data.getUint32(at);
    if (end > b.length) return null;
    final name = String.fromCharCodes(b, at + 4, at + 8);
    if (at == start.length && name != 'IHDR') return null;
    if (_pngParts.contains(name)) out.add(Uint8List.sublistView(b, at, end));
    if (name == 'IDAT') hasPicture = true;
    if (name == 'IEND') return hasPicture ? out.takeBytes() : null;
    at = end;
  }
  return null;
}

bool _startsWith(Uint8List bytes, String text) {
  if (bytes.length < text.length) return false;
  for (var i = 0; i < text.length; i++) {
    if (bytes[i] != text.codeUnitAt(i)) return false;
  }
  return true;
}
