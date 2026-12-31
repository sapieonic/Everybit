import 'dart:convert';
import 'dart:io';

import 'package:everybit/backup/backup_codec.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/backup_files.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:everybit/platform/home_screen.dart';
import 'package:everybit/platform/phone_ai.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where the app meets the phone: what it asks for, by the names that the other
/// side knows, and what it makes of an answer that is missing or a failure.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final android =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Answers [name] with [answer], and keeps what was asked.
  List<MethodCall> listen(String name, Object? Function(MethodCall) answer) {
    final channel = MethodChannel(name), calls = <MethodCall>[];
    android.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return answer(call);
    });
    addTearDown(() => android.setMockMethodCallHandler(channel, null));
    return calls;
  }

  String kotlin(String name) =>
      File('android/app/src/main/kotlin/com/sapieonic/everybit/$name.kt')
          .readAsStringSync();

  group('reminders', () {
    const plugin = 'dexterous.com/flutter/local_notifications';
    const one = Reminder(
      medicineId: 'a',
      due: ClockTime(9, 0),
      name: 'Iron',
      dose: '1',
      weekday: 5,
    );

    // First, as the plugin starts only once.
    test('that couldn’t start can be tried again', () async {
      var broken = true;
      final calls = listen(plugin, (call) {
        if (broken) throw PlatformException(code: 'invalid_icon');
        return true;
      });
      final phone = PhoneReminders();
      await expectLater(phone.cancel(1), throwsA(isA<PlatformException>()));
      expect(calls.map((c) => c.method), ['initialize']);
      broken = false;
      await phone.cancel(1);
      expect(calls.map((c) => c.method), [
        'initialize',
        'initialize',
        'cancel',
      ]);
    });

    test('ask for each permission and setting by its own name', () async {
      final calls = listen(plugin, (_) => true);
      final phone = PhoneReminders();
      await phone.askToShow();
      await phone.askForExact();
      await phone.openSettings();
      expect(calls.map((c) => c.method).where((m) => m != 'initialize'), [
        'requestNotificationsPermission',
        'requestExactAlarmsPermission',
        'openAppNotificationSettings',
      ]);
    });

    test('count as not allowed when the phone gives no answer', () async {
      listen(plugin, (c) => c.method == 'initialize' ? true : null);
      expect(await PhoneReminders().access(), (allowed: false, exact: false));
    });

    test('leave the screen by number and tag, and by number alone when set '
        'for later', () async {
      final calls = listen(plugin, (_) => true);
      final phone = PhoneReminders();
      await phone.dismiss((id: 7, reminder: one));
      await phone.cancel(7);
      final asked = calls.where((c) => c.method == 'cancel').toList();
      expect(asked.first.arguments, {'id': 7, 'tag': one.slot});
      // Without a tag, one on the screen stays there.
      expect((asked.last.arguments as Map)['tag'], isNull);
    });

    test(
      'on the screen that aren’t Everybit’s own kind are left alone',
      () async {
        listen(
          plugin,
          (call) => call.method != 'getActiveNotifications'
              ? true
              : [
                  for (final (id, tag) in [
                    (1, one.slot),
                    (2, null),
                    (3, 'junk'),
                    (4, '{"evening":1}'),
                    (null, one.slot),
                  ])
                    {
                      'id': id,
                      'tag': tag,
                      'title': 'Iron',
                      'body': one.text,
                      'channelId': 'x',
                      'groupKey': null,
                      'payload': null,
                      'bigText': null,
                    },
                ],
        );
        expect(await PhoneReminders().shown(), [(id: 1, reminder: one)]);
      },
    );
  });

  group('a backup file', () {
    late _Picker picker;
    setUp(() {
      final before = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker = _Picker();
      addTearDown(() => FilePickerPlatform.instance = before);
    });
    final files = PhoneBackupFiles();
    final bytes = Uint8List.fromList([1, 2, 3]);

    test('is saved under its name, unless you back out', () async {
      expect(await files.save('Everybit.bin', bytes), isTrue);
      expect(picker.saved, {'Everybit.bin': bytes});
      picker.backsOut = true;
      expect(await files.save('Other.bin', bytes), isFalse);
      picker.failure = PlatformException(code: 'no_space');
      await expectLater(
        files.save('Other.bin', bytes),
        throwsA(isA<PlatformException>()),
      );
    });

    test('is read whole, and no copy stays in the app', () async {
      picker.file = _File(bytes);
      expect(await files.pick(), bytes);
      expect(picker.cleared, 1);
      picker.backsOut = true;
      expect(await files.pick(), isNull);
    });

    test('far too big for one is never read', () async {
      const most = 100 * 1024 * 1024;
      final film = picker.file = _File(bytes, size: most + 1);
      await expectLater(files.pick(), throwsA(isA<NotABackup>()));
      expect(film.reads, 0);
      // That copy is the last one to keep.
      expect(picker.cleared, 1);
      picker.file = _File(bytes, size: most);
      expect(await files.pick(), bytes);
      // Some places, such as a cloud folder, don't tell.
      picker.file = _File(bytes, size: null);
      expect(await files.pick(), bytes);
    });

    test('is still used when its copy can’t be removed', () async {
      picker
        ..file = _File(bytes)
        ..clearFails = true;
      expect(await files.pick(), bytes);
    });

    test('that can’t be read says why, not that the copy stayed', () async {
      picker
        ..file = _File(bytes, failure: const FileSystemException('gone'))
        ..clearFails = true;
      await expectLater(files.pick(), throwsA(isA<FileSystemException>()));
    });
  });

  test('Health Connect’s settings open, or it says that they didn’t', () async {
    Object? answer = true;
    final calls = listen(
      'everybit/health_connect',
      (_) => answer is Exception ? throw answer : answer,
    );
    final health = PhoneHealthSource();
    expect(await health.openSettings(), isTrue);
    for (final bad in [false, null, PlatformException(code: 'x')]) {
      answer = bad;
      expect(await health.openSettings(), isFalse, reason: '$bad');
    }
    final settings = kotlin('HealthConnectSettings');
    expect(settings, contains('"everybit/health_connect"'));
    expect(settings, contains('"${calls.first.method}"'));
  });

  group('the widget', () {
    test('opens only the places it knows, the one that started the app '
        'first', () async {
      listen(
        'home_widget',
        (c) => c.method == 'initiallyLaunchedFromHomeWidget'
            ? HomeScreenTarget.add.link
            : null,
      );
      const updates = EventChannel('home_widget/updates');
      android.setMockStreamHandler(
        updates,
        MockStreamHandler.inline(
          onListen: (_, sink) => sink
            ..success('everybit://open/anything')
            ..success('everybit://open/today?x=1')
            ..success('::not a link::')
            ..success(HomeScreenTarget.today.link)
            ..endOfStream(),
        ),
      );
      addTearDown(() => android.setMockStreamHandler(updates, null));
      final opened = <HomeScreenTarget>[];
      final sub = const AndroidHomeScreen().opens.listen(opened.add);
      await pumpEventQueue();
      await sub.cancel();
      expect(opened, [HomeScreenTarget.add, HomeScreenTarget.today]);
      final views = kotlin('WidgetViews');
      expect(views, contains(r'"everybit://open/$target"'));
      for (final t in HomeScreenTarget.values) {
        expect(views, contains('"${t.name}"'));
      }
    });

    test('reads by the names it was written with', () {
      final state = kotlin('WidgetState');
      final written = <String>{
        ..._names(
          HomeScreenContent(
            day: LocalDay(2026, 12, 26),
            buttons: const [],
            numbers: const [HomeNumber('Water', '1 L', empty: '–')],
            syncedAt: DateTime.utc(2026),
          ).encode(),
        ),
        for (final note in const [
          HomeScreenNote('Saved', undo: 'e'),
          HomeScreenNote.problem('Not saved'),
        ])
          ..._names(note.encode(until: DateTime.utc(2026))),
      };
      expect(written, containsAll(['day', 'value', 'undo', 'until']));
      for (final name in written) {
        expect(state, contains('"$name"'));
      }
      // And back: what a tap says is understood.
      final taps = kotlin('EverybitWidget');
      expect(taps, contains('scheme("everybit").authority("widget")'));
      expect(taps, contains('"log", "code" to'));
      expect(taps, contains('"at" to'));
      expect(taps, contains('"undo", "entry" to'));
      expect(
        HomeScreenRequest.parse(Uri.parse('everybit://widget/log?code=a&at=5')),
        isA<LogUsual>(),
      );
      expect(
        HomeScreenRequest.parse(Uri.parse('everybit://widget/undo?entry=a')),
        isA<UndoEntry>(),
      );
    });
  });

  test('every failure of the phone’s AI has a name that the app knows', () {
    final code = kotlin('PhoneAi');
    final sent = {
      for (final pattern in [
        // Problem("busy"), error("busy", …) and -> "busy"
        RegExp(r'(?:Problem|\.error)\("(\w+)"'),
        RegExp(r'ErrorCode\.\w+ -> "(\w+)"'),
      ])
        for (final m in pattern.allMatches(code)) m[1]!,
    };
    expect(sent.length, greaterThan(8), reason: 'the code looks different now');
    expect({for (final p in PhoneAiProblem.values) p.name}, containsAll(sent));
    final states = {
      for (final m in RegExp(r'FeatureStatus\.\w+ -> "(\w+)"').allMatches(code))
        m[1]!,
      'unsupported',
    };
    expect(states, {for (final s in PhoneAiStatus.values) s.name});
  });

  test('the page about health data starts by the name Android calls', () {
    expect(kotlin('HealthPrivacyActivity'), contains('"healthPrivacyMain"'));
    expect(
      File('lib/main.dart').readAsStringSync(),
      contains("@pragma('vm:entry-point')\nvoid healthPrivacyMain()"),
    );
  });
}

/// Every name in [json], at any depth.
Iterable<String> _names(String json) sync* {
  Iterable<String> inside(Object? v) sync* {
    if (v is Map) {
      for (final MapEntry(:key, :value) in v.entries) {
        yield '$key';
        yield* inside(value);
      }
    } else if (v is List) {
      for (final x in v) {
        yield* inside(x);
      }
    }
  }

  yield* inside(jsonDecode(json));
}

class _Picker extends FilePickerPlatform {
  final saved = <String, Uint8List>{};
  _File? file;
  bool backsOut = false, clearFails = false;
  Exception? failure;
  int cleared = 0;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => backsOut ? null : file;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileSaving,
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (failure case final f?) throw f;
    if (backsOut) return null;
    saved[fileName] = bytes;
    return Uri.parse('content://documents/1');
  }

  @override
  Future<void> clearTemporaryFiles() async {
    cleared++;
    if (clearFails) throw PlatformException(code: 'busy');
  }
}

/// Has [size] bytes, as far as the phone says.
final class _File extends PlatformFile {
  _File(this.bytes, {this.size = 3, this.failure});
  final Uint8List bytes;
  final int? size;
  final Exception? failure;
  int reads = 0;

  @override
  String get name => 'Everybit.bin';
  @override
  Uri get uri => Uri.parse('content://documents/1');
  @override
  Never get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => size;
  @override
  Future<int?> length() async => size;
  @override
  Future<Uint8List> readAsBytes() async {
    reads++;
    if (failure case final f?) throw f;
    return bytes;
  }

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}
