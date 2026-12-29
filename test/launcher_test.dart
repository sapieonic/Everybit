import 'dart:io';

import 'package:everybit/data/database.dart';
import 'package:everybit/data/open_database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_helpers.dart';

void main() {
  /// The usual test window is too low to show a tracker on an empty Today.
  void usePhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<Repository> working() async {
    final repo = widgetRepo();
    await repo.addStarters();
    return repo;
  }

  testWidgets('data that can’t be opened is never replaced without asking', (
    tester,
  ) async {
    final asked = <bool>[];
    Future<Repository> open({bool fresh = false}) async {
      asked.add(fresh);
      return fresh ? working() : throw StateError('no key');
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    usePhone(tester);
    await tester.pumpWidget(Launcher(open: open));
    await tester.pumpAndSettle();
    const problem = 'Everybit can’t open your saved data';
    expect(find.text(problem), findsOneWidget);
    await tap('Try again');
    expect(find.text(problem), findsOneWidget);
    await tap('Start with an empty app');
    expect(find.textContaining('your medicine reminders stop'), findsOneWidget);
    expect(find.textContaining('entries and medicines'), findsOneWidget);
    await tap('Cancel');
    expect(asked, [false, false]);
    await tap('Start with an empty app');
    await tap('Start empty');
    expect(asked, [false, false, true]);
    expect(find.text('Water'), findsOneWidget);
  });

  testWidgets('trying again opens the app when the problem has passed', (
    tester,
  ) async {
    usePhone(tester);
    var tries = 0;
    await tester.pumpWidget(
      Launcher(
        open: ({bool fresh = false}) async =>
            tries++ == 0 ? throw StateError('busy') : working(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Water'), findsOneWidget);
  });

  test('tidying up that fails doesn’t keep you from your entries', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final folder = Directory.systemTemp.createTempSync();
    final keys = <String, String>{};
    final phone =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const storage = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    phone.setMockMethodCallHandler(paths, (_) async => folder.path);
    phone.setMockMethodCallHandler(storage, (call) async {
      final slot = '${(call.arguments as Map)['options']}';
      if (call.method == 'write') {
        keys[slot] = (call.arguments as Map)['value'] as String;
      }
      return keys[slot];
    });
    final opened = <Repository>[];
    addTearDown(() async {
      phone.setMockMethodCallHandler(paths, null);
      phone.setMockMethodCallHandler(storage, null);
      for (final r in opened) {
        await r.db.close();
      }
      folder.deleteSync(recursive: true);
    });
    opened.add(await Launcher.openOnPhone());
    final db = opened.single.db;
    await db.customStatement('UPDATE trackers SET hidden = 1');
    // As with a full phone.
    await db.customStatement(
      'CREATE TRIGGER full BEFORE DELETE ON trackers '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    opened.add(await Launcher.openOnPhone());
    expect(await opened.last.trackers(), hasLength(4));
  });

  testWidgets('an app that is too old never offers to start empty', (
    tester,
  ) async {
    await tester.pumpWidget(
      Launcher(
        open: ({bool fresh = false}) async =>
            throw CannotOpenData(const NewerData()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This version of Everybit is too old'), findsOneWidget);
    expect(find.text('Start with an empty app'), findsNothing);
  });
}
