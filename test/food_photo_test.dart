import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:everybit/platform/food_photo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// These two come along with image_picker, for which they stand in here.
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path/path.dart' as p;

/// A photo of food gets to the AI without where and when it was taken, and
/// leaves nothing behind on the phone.
void main() {
  test('a photo that lay on its side is turned, and keeps no note of it', () {
    // Red on the left, blue on the right.
    final lying = img.Image(width: 32, height: 16);
    for (final p in lying) {
      p.setRgb(p.x < 16 ? 250 : 0, 0, p.x < 16 ? 0 : 250);
    }
    lying.exif.imageIfd.orientation = 6; // A quarter turn to the right.
    final raw = withoutDetails(img.encodeJpg(lying));
    final photo = upright(raw);
    expect(photo.mime, 'image/jpeg');
    final seen = img.decodeJpg(photo.bytes)!;
    expect((seen.width, seen.height), (16, 32));
    expect(seen.exif.imageIfd.hasOrientation, isFalse);
    expect(seen.getPixel(8, 2).r, greaterThan(200));
    expect(seen.getPixel(8, 29).b, greaterThan(200));
    // Nothing to turn, or nothing that can be read: as it was.
    expect(upright(photo), same(photo));
    final odd = FoodPhoto(
      _bytes([_soi, _turned(6), _size, _scan, _eoi]),
      'image/jpeg',
    );
    expect(upright(odd), same(odd));
  });

  final unreadable = throwsA(
    isA<PhotoException>().having(
      (e) => e.problem,
      'problem',
      PhotoProblem.unreadable,
    ),
  );

  group('a JPEG', () {
    test('keeps its picture and colours, and nothing else', () {
      final private = [
        _part(0xE0, [...'JFXX\x00'.codeUnits, 1, 2, 3]),
        _part(0xE1, [...'http://ns.adobe.com/xap/1.0/\x00<x/>'.codeUnits]),
        _part(0xE2, [...'MPF\x00'.codeUnits, 1, 2, 3]),
        _part(0xED, [...'Photoshop 3.0\x00'.codeUnits]),
        _part(0xEF, [1]),
        _part(0xFE, 'at home'.codeUnits),
      ];
      final icc = _part(0xE2, [...'ICC_PROFILE\x00'.codeUnits, 1, 1, 7]);
      final adobe = _part(0xEE, [...'Adobe'.codeUnits, 0, 100, 0, 0, 0, 0, 1]);
      final photo = withoutDetails(
        _bytes([
          _soi, _jfif(), ...private, icc, adobe, _tables, _size, //
          ...private, _scan, ...private, _tables, _scan, _eoi,
        ]),
      );
      expect(photo.mime, 'image/jpeg');
      expect(
        photo.bytes,
        _bytes([
          _soi, _jfif(), icc, adobe, _tables, _size, _scan, _tables, _scan, //
          _eoi,
        ]),
      );
    });

    test('loses a small preview, and whatever comes after its end', () {
      expect(
        withoutDetails(
          _bytes([
            _soi, _jfif(preview: 2), _size, _scan, _eoi, //
            'a short film'.codeUnits,
          ]),
        ).bytes,
        _bytes([_soi, _jfif(), _size, _scan, _eoi]),
      );
    });

    for (final order in [Endian.little, Endian.big]) {
      final name = order == Endian.little ? 'II' : 'MM';

      test('forgets the place and keeps which side is up, $name', () {
        for (final jfifFirst in [true, false]) {
          final exif = _part(0xE1, _exif(order, orientation: 6));
          expect(ascii.decode(exif, allowInvalid: true), contains('2027:01'));
          final photo = withoutDetails(
            _bytes([
              _soi,
              if (jfifFirst) _jfif(),
              exif,
              if (!jfifFirst) _jfif(),
              _size,
              _scan,
              _eoi,
            ]),
          );
          expect(
            photo.bytes,
            _bytes([_soi, _jfif(), _turned(6), _size, _scan, _eoi]),
          );
        }
      });

      test('needs no word about a side when it is upright, $name', () {
        for (final exif in [
          _exif(order, orientation: 1),
          _exif(order, orientation: null),
          _exif(order, orientation: 0),
          _exif(order, orientation: 9),
          _exif(order, orientation: 6, type: 2), // As text, which is wrong.
        ]) {
          expect(
            withoutDetails(
              _bytes([_soi, _part(0xE1, exif), _size, _scan, _eoi]),
            ).bytes,
            _bytes([_soi, _size, _scan, _eoi]),
          );
        }
      });
    }

    test('may say which side is up in a longer number', () {
      final exif = _exif(Endian.little, orientation: 3, type: 4);
      expect(
        withoutDetails(_bytes([_soi, _part(0xE1, exif), _size, _scan, _eoi]))
            .bytes,
        _bytes([_soi, _turned(3), _size, _scan, _eoi]),
      );
    });

    test('with broken Exif data is fine without it', () {
      final whole = _exif(Endian.big, orientation: 6);
      for (final exif in [
        'Exif\x00\x00'.codeUnits,
        'Exif\x00\x00II*\x00\xFF\xFF\xFF\xFF'.codeUnits,
        'Exif\x00\x00??*\x00\x08\x00\x00\x00'.codeUnits,
        // Says it has two entries, and ends in the first.
        whole.sublist(0, 20),
        'JFIF'.codeUnits,
      ]) {
        final photo = withoutDetails(
          _bytes([
            _soi, _part(0xE1, exif), _part(0xE0, 'JFIF\x00'.codeUnits), //
            _size, _scan, _eoi,
          ]),
        );
        expect(photo.bytes, _bytes([_soi, _size, _scan, _eoi]));
      }
    });

    test('may have fillers in front of a marker', () {
      expect(
        withoutDetails(
          _bytes([
            _soi, [0xFF, 0xFF], _size, _scan, [0xFF], _eoi, //
          ]),
        ).bytes,
        _bytes([_soi, _size, _scan, _eoi]),
      );
    });

    test('that isn’t one is refused', () {
      for (final junk in [
        [_soi, _eoi],
        [_soi, _size, _eoi],
        [_soi, _scan, _eoi],
        [_soi, _tables, _scan, _eoi],
        [_soi, _soi, _size, _scan, _eoi],
        [
          _soi, [0xFF, 0x01], _size, _scan, _eoi, //
        ],
        [
          _soi, [0, 0], _size, _scan, _eoi, //
        ],
        [
          _soi, [0xFF, 0xDB, 0, 1], _size, _scan, _eoi, //
        ],
      ]) {
        expect(() => withoutDetails(_bytes(junk)), unreadable);
      }
    });
  });

  group('a PNG', () {
    final header = _chunk('IHDR', List.filled(13, 1));
    final data = _chunk('IDAT', [1, 2, 3]), end = _chunk('IEND', []);

    test('keeps its picture and colours, and nothing else', () {
      final private = [
        for (final name in ['eXIf', 'tEXt', 'zTXt', 'iTXt', 'tIME', 'caBX'])
          _chunk(name, 'home'.codeUnits),
      ];
      final colours = [
        for (final name in ['gAMA', 'PLTE', 'tRNS']) _chunk(name, [9, 9, 9]),
      ];
      final photo = withoutDetails(
        _bytes([
          _png, header, ...private, ...colours, data, ...private, data, end, //
          'more'.codeUnits,
        ]),
      );
      expect(photo.mime, 'image/png');
      expect(photo.bytes, _bytes([_png, header, ...colours, data, data, end]));
    });

    test('that isn’t one is refused', () {
      for (final junk in [
        [_png],
        [_png, header, end],
        [_png, data, end],
        [_png, header, data],
        [
          _png, header, [0xFF, 0xFF, 0xFF, 0xFF], data, end, //
        ],
      ]) {
        expect(() => withoutDetails(_bytes(junk)), unreadable);
      }
    });
  });

  test('a picture that is cut off anywhere is refused, and so is any other '
      'file', () {
    final whole = [
      _jpeg,
      _bytes([
        _png, _chunk('IHDR', List.filled(13, 1)), _chunk('tEXt', [1]), //
        _chunk('IDAT', [1, 2, 3]), _chunk('IEND', []),
      ]),
    ];
    for (final bytes in whole) {
      withoutDetails(bytes);
      for (var i = 0; i < bytes.length; i++) {
        expect(
          () => withoutDetails(Uint8List.sublistView(bytes, 0, i)),
          unreadable,
          reason: 'after $i',
        );
      }
      // One wrong byte may still be a picture, but never brings the app down.
      for (var i = 0; i < bytes.length; i++) {
        for (final wrong in [0, 1, 0x7F, 0xFF]) {
          try {
            withoutDetails(Uint8List.fromList(bytes)..[i] = wrong);
          } on PhotoException {
            // Fine.
          }
        }
      }
    }
    expect(() => withoutDetails(ascii.encode('RIFF....WEBPVP8 ')), unreadable);
  });

  group('the phone’s camera', () {
    const uuid = '0f8fad5b-d9cb-469f-a165-70867728950e';
    late Directory cache;
    late _FakePicker picker;
    late FoodCamera camera;

    File put(String name, [List<int>? bytes]) => File(p.join(cache.path, name))
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes ?? _jpeg);

    List<String> left() => [
      for (final f in cache.listSync(recursive: true))
        if (f is File) p.relative(f.path, from: cache.path),
    ]..sort();

    Matcher fails(PhotoProblem problem) => throwsA(
      isA<PhotoException>()
          .having((e) => e.problem, 'problem', problem)
          .having((e) => '$e', 'words', 'PhotoException(${problem.name})'),
    );

    setUp(() {
      cache = Directory.systemTemp.createTempSync('everybit_photo');
      addTearDown(() => cache.deleteSync(recursive: true));
      final before = ImagePickerPlatform.instance;
      addTearDown(() => ImagePickerPlatform.instance = before);
      ImagePickerPlatform.instance = picker = _FakePicker();
      camera = PhoneFoodCamera(cache: () async => cache);
    });

    test('gives a small photo without its details', () async {
      picker.pick = (_) => put('scaled_$uuid-123.jpg').path;
      final photo = await camera.take();
      expect(photo!.mime, 'image/jpeg');
      expect(photo.bytes, _bytes([_soi, _turned(6), _size, _scan, _eoi]));
      picker.pick = (_) => put('scaled_dinner.png').path;
      expect(await camera.choose(), isNotNull);
      expect(picker.asked, [
        (ImageSource.camera, 1024.0, 1024.0, 80),
        (ImageSource.gallery, 1024.0, 1024.0, 80),
      ]);
    });

    test('leaves nothing of a photo behind, and everything else', () async {
      final others = [
        put('file_picker/$uuid/mine.everybit'),
        put('notes.jpg'),
        put('$uuid.txt'),
        put('my_scaled_photo.jpg'),
      ];
      final outside = Directory.systemTemp.createTempSync('everybit_gallery');
      addTearDown(() => outside.deleteSync(recursive: true));
      final own = File(p.join(outside.path, 'scaled_mine.jpg'))
        ..writeAsBytesSync(_jpeg);

      picker.pick = (_) {
        put('$uuid/dinner.jpg');
        put('${uuid}123456789.jpg');
        put('$uuid-123456789.jpg');
        put('scaled_old.jpg');
        return put('scaled_dinner.jpg').path;
      };
      final kept = [
        for (final f in others) p.relative(f.path, from: cache.path),
      ]..sort();
      expect(await camera.choose(), isNotNull);
      expect(left(), kept);
      expect(Directory(p.join(cache.path, uuid)).existsSync(), isFalse);

      // Backing out of the camera leaves its empty or half a file.
      picker.pick = (_) {
        put('${uuid}42.jpg');
        return null;
      };
      expect(await camera.take(), isNull);
      expect(left(), kept);

      // A file that isn't in the cache is never ours to delete.
      picker.pick = (_) => own.path;
      expect(await camera.choose(), isNotNull);
      expect(own.existsSync(), isTrue);
    });

    test('calls what it can’t read unreadable, and still tidies up', () async {
      for (final file in [
        () => put('scaled_a.jpg', 'GIF89a'.codeUnits),
        () => File(p.join(cache.path, 'gone.jpg')),
        () {
          final big = put('scaled_big.jpg');
          big.openSync(mode: FileMode.append)
            ..truncateSync(20 * 1024 * 1024 + 1)
            ..closeSync();
          return big;
        },
      ]) {
        picker.pick = (_) => file().path;
        await expectLater(camera.choose(), fails(PhotoProblem.unreadable));
        expect(left(), isEmpty);
      }
    });

    test('says which of the two it is when Android refuses', () async {
      for (final (code, taken, chosen) in [
        ('camera_access_denied', PhotoProblem.noCamera, PhotoProblem.noCamera),
        ('no_available_camera', PhotoProblem.noCamera, PhotoProblem.noCamera),
        (
          'no_valid_image_uri',
          PhotoProblem.unreadable,
          PhotoProblem.unreadable,
        ),
        ('something else', PhotoProblem.noCamera, PhotoProblem.unreadable),
      ]) {
        picker.pick = (_) {
          put('scaled_a.jpg');
          throw PlatformException(code: code);
        };
        await expectLater(camera.take(), fails(taken), reason: code);
        await expectLater(camera.choose(), fails(chosen), reason: code);
        expect(left(), isEmpty);
      }
      picker.pick = (_) => throw MissingPluginException();
      await expectLater(camera.take(), fails(PhotoProblem.noCamera));
    });

    test(
      'takes a second tap for none, and leaves the first its file',
      () async {
        final shutter = Completer<void>();
        picker.before = shutter.future;
        picker.pick = (_) => p.join(cache.path, 'scaled_a.jpg');
        put('scaled_a.jpg');
        final first = camera.take();
        expect(await camera.take(), isNull);
        expect(await camera.choose(), isNull);
        // Also from another part of the app.
        expect(await PhoneFoodCamera(cache: () async => cache).lost(), isNull);
        expect(left(), ['scaled_a.jpg']);
        shutter.complete();
        expect(await first, isNotNull);

        // Android says so itself when the app lost count.
        put('scaled_a.jpg');
        picker.pick = (_) => throw PlatformException(code: 'already_active');
        expect(await camera.take(), isNull);
        expect(left(), ['scaled_a.jpg']);
      },
    );

    test('doesn’t lose a photo over a file it can’t delete', () async {
      picker.pick = (_) => put('scaled_a.jpg').path;
      camera = PhoneFoodCamera(
        cache: () async => throw const FileSystemException('No cache'),
      );
      expect(await camera.take(), isNotNull);
      expect(left(), ['scaled_a.jpg']);
      camera = PhoneFoodCamera(
        cache: () async => _CacheWith(cache, [_Stuck('scaled_b.jpg')]),
      );
      expect(await camera.take(), isNotNull);
      expect(left(), isEmpty);
    });

    group('after Android closed the app behind it', () {
      test('still has the photo, once', () async {
        put('${uuid}42.jpg');
        picker.found = LostDataResponse(
          file: XFile(put('scaled_${uuid}42.jpg').path),
          type: RetrieveType.image,
        );
        expect((await camera.lost())!.mime, 'image/jpeg');
        expect(left(), isEmpty);
        expect(await camera.lost(), isNull);
      });

      test('says so when that can’t be read', () async {
        picker.found = LostDataResponse(
          file: XFile(put('scaled_a.jpg', [1, 2]).path),
          type: RetrieveType.image,
        );
        await expectLater(camera.lost(), fails(PhotoProblem.unreadable));
        expect(left(), isEmpty);
        picker.found = LostDataResponse(
          exception: PlatformException(code: 'no_available_camera'),
          type: RetrieveType.image,
        );
        await expectLater(camera.lost(), fails(PhotoProblem.noCamera));
      });

      test('clears old leftovers, and waits for what is new', () async {
        put('${uuid}42.jpg');
        put('${uuid}41.jpg').setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 2)),
        );
        expect(await camera.lost(), isNull);
        expect(left(), ['${uuid}42.jpg']);
      });

      test('has nothing where that can’t happen', () async {
        for (final e in [
          UnimplementedError(),
          MissingPluginException(),
          PlatformException(code: 'channel-error'),
        ]) {
          picker.refuses = e;
          expect(await camera.lost(), isNull);
        }
      });
    });

    test('has Android show its photo picker, not its file screen', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final android = ImagePickerAndroid();
      ImagePickerPlatform.instance = android;
      // Nobody answers, as there is no Android here.
      await expectLater(camera.choose(), fails(PhotoProblem.unreadable));
      expect(android.useAndroidPhotoPicker, isTrue);
    });
  });
}

Uint8List _bytes(List<List<int>> parts) =>
    Uint8List.fromList([for (final part in parts) ...part]);

List<int> _part(int marker, List<int> inside) => [
  0xFF, marker, (inside.length + 2) >> 8, (inside.length + 2) & 0xFF, //
  ...inside,
];

const _soi = [0xFF, 0xD8], _eoi = [0xFF, 0xD9];
final _tables = _part(0xDB, [1, 2, 3]);
final _size = _part(0xC0, [8, 0, 1, 0, 1, 1, 1, 0x11, 0]);

/// With an FF in the picture, and a marker that only counts.
final _scan = [
  ..._part(0xDA, [1, 1, 0, 0, 63, 0]), //
  1, 2, 0xFF, 0, 3, 0xFF, 0xD0, 4,
];

/// [preview] is how wide and high the small picture in it is.
List<int> _jfif({int preview = 0}) => _part(0xE0, [
  ...'JFIF\x00'.codeUnits, 1, 1, 0, 0, 1, 0, 1, preview, preview, //
  ...List.filled(preview * preview * 3, 7),
]);

/// As a phone writes it: the date, the place and maybe which side is up.
List<int> _exif(Endian order, {required int? orientation, int type = 3}) {
  final out = BytesBuilder();
  void n16(int n) =>
      out.add((ByteData(2)..setUint16(0, n, order)).buffer.asUint8List());
  void n32(int n) =>
      out.add((ByteData(4)..setUint32(0, n, order)).buffer.asUint8List());
  final entries = orientation == null ? 2 : 3;
  final after = 8 + 2 + entries * 12 + 4;

  out.add((order == Endian.little ? 'II' : 'MM').codeUnits);
  n16(42);
  n32(8);
  n16(entries);
  if (orientation != null) {
    n16(0x0112);
    n16(type);
    n32(1);
    if (type == 4) {
      n32(orientation);
    } else {
      n16(orientation);
      n16(0);
    }
  }
  n16(0x0132); // The date.
  n16(2);
  n32(20);
  n32(after);
  n16(0x8825); // Where the place is.
  n16(4);
  n32(1);
  n32(after + 20);
  n32(0);
  out.add('2027:01:01 12:00:00\x00'.codeUnits);
  n16(1);
  n16(0x0002); // The latitude: 52° 22' 12".
  n16(5);
  n32(3);
  n32(after + 20 + 18);
  n32(0);
  for (final part in [52, 22, 12]) {
    n32(part);
    n32(1);
  }
  return [...'Exif\x00\x00'.codeUnits, ...out.takeBytes()];
}

/// All that is left of it.
List<int> _turned(int orientation) => _part(0xE1, [
  ...'Exif\x00\x00MM\x00\x2A\x00\x00\x00\x08'.codeUnits, //
  0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0,
]);

final _jpeg = _bytes([
  _soi,
  _part(0xE1, _exif(Endian.big, orientation: 6)),
  _size,
  _scan,
  _eoi,
]);

final _png = '\x89PNG\r\n\x1A\n'.codeUnits;

/// The checksum is made up, as nothing here looks at it.
List<int> _chunk(String name, List<int> inside) => [
  0, 0, 0, inside.length, ...name.codeUnits, ...inside, 1, 2, 3, 4, //
];

class _FakePicker extends ImagePickerPlatform {
  String? Function(ImageSource) pick = (_) => null;
  Future<void> before = Future.value();
  LostDataResponse found = LostDataResponse.empty();
  Object? refuses;
  final asked = <(ImageSource, double?, double?, int?)>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    asked.add((
      source,
      options.maxWidth,
      options.maxHeight,
      options.imageQuality,
    ));
    await before;
    final path = pick(source);
    return path == null ? null : XFile(path);
  }

  @override
  Future<LostDataResponse> getLostData() async {
    if (refuses case final e?) throw e;
    final now = found;
    found = LostDataResponse.empty();
    return now;
  }
}

/// A cache with [more] in front of what is really there.
class _CacheWith implements Directory {
  _CacheWith(this.real, this.more);
  final Directory real;
  final List<FileSystemEntity> more;
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    yield* Stream.fromIterable(more);
    yield* real.list(followLinks: followLinks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A file that can't be deleted.
class _Stuck implements File {
  _Stuck(this.path);
  @override
  final String path;
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      throw const FileSystemException('In use');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
