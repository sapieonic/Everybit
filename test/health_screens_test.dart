import 'dart:async';

import 'package:everybit/app.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:everybit/ui/health_privacy.dart';
import 'package:everybit/ui/health_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'health_helpers.dart';
import 'widget_helpers.dart';

void main() {
  late HealthStore store;
  late FakeHealthSource source;
  // In whatever time zone the test machine has.
  var now = DateTime(2026, 12, 26, 15, 40);

  setUpAll(loadFont);
  setUp(() {
    now = DateTime(2026, 12, 26, 15, 40);
    source = FakeHealthSource(() => now);
  });

  /// Opens the app at Data. [small] is a small phone with very large text.
  Future<void> start(
    WidgetTester tester, {
    bool connected = false,
    bool small = false,
  }) async {
    tester.view.physicalSize = small
        ? const Size(640, 1280)
        : const Size(1080, 2340);
    tester.view.devicePixelRatio = small ? 2 : 3;
    if (small) tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.platformBrightnessTestValue = small
        ? Brightness.dark
        : Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final repo = widgetRepo(now: () => now);
    store = HealthStore(repo.db);
    if (connected) {
      final a = await source.access();
      await store.saveAccess(
        supported: a.supported,
        granted: a.granted,
        history: a.history,
      );
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          healthSourceProvider.overrideWithValue(source),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();
  }

  Finder inList(Finder f) =>
      find.descendant(of: f, matching: find.byType(Scrollable)).first;

  /// Scrolls to [f] on the screen in front.
  Future<void> show(WidgetTester tester, Finder f) async {
    if (f.evaluate().isEmpty) {
      // Lists only build what is near the screen, so look from the top.
      final list = inList(find.byType(ListView).last);
      tester.state<ScrollableState>(list).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(f, 200, scrollable: list, maxScrolls: 60);
    }
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await show(tester, f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Finder tick(String text) => find.widgetWithText(CheckboxListTile, text);

  /// The value beside [label] on the Data screen.
  Future<void> expectRow(
    WidgetTester tester,
    String label,
    String value,
  ) async {
    await show(tester, find.text(label));
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text(label),
          matching: find.byType(MergeSemantics),
        ),
        matching: find.text(value),
      ),
      findsOneWidget,
      reason: '$label: $value',
    );
  }

  SourceRecord walk(String id, {String app = googleHealthApp, int day = 26}) =>
      SourceRecord(
        app: app,
        id: id,
        kind: HealthKind.steps,
        start: DateTime(2026, 12, day, 9),
        end: DateTime(2026, 12, day, 10, 5),
        number: 100,
      );

  testWidgets('before connecting there is one calm card, and nothing is read', (
    tester,
  ) async {
    await start(tester);
    await show(tester, find.text('Have a Fitbit?'));
    expect(find.text('Sync now'), findsNothing);
    expect(source.calls, isEmpty);
    expect(source.asked, isEmpty);
  });

  testWidgets('connecting asks only for what you chose, then syncs', (
    tester,
  ) async {
    source.granted = {};
    source.put(walk('a'));
    await start(tester);
    await tap(tester, find.text('Connect'));
    expect(find.textContaining('your own trackers still work'), findsOneWidget);
    expect(find.textContaining('Partner apps'), findsOneWidget);
    await tap(tester, tick('Weight'));
    await tap(tester, tick('Data older than 30 days'));
    await tap(tester, button('Continue to Health Connect'));
    expect(
      source.asked.single,
      {...HealthKind.values}..remove(HealthKind.weight),
    );
    expect(source.askedHistory, 1);
    // Back on Data, with the first numbers.
    await expectRow(tester, 'Last synced', 'Today, 15:40');
    // Values line up on the right, as far from the card's side as the names.
    expect(tester.getTopRight(find.text('Today, 15:40')).dx, 330);
    expect(tester.getTopLeft(find.text('Last synced')).dx, 30);
    await expectRow(tester, 'Steps', 'Today, 10:05');
    await expectRow(tester, 'Weight', 'Off');
    await expectRow(tester, 'Sleep', 'Nothing yet');
    await expectRow(tester, 'Blood oxygen', 'Not shared by Google');
    await show(tester, find.textContaining('Numbers look old?'));
  });

  testWidgets('every kind has a place on the connect screen', (tester) async {
    await start(tester);
    await tap(tester, find.text('Connect'));
    for (final k in HealthKind.values) {
      await show(tester, tick(k.label));
    }
    // With nothing ticked there is nothing to continue with.
    for (final k in HealthKind.values) {
      await tap(tester, tick(k.label));
    }
    expect(
      tester
          .widget<FilledButton>(button('Continue to Health Connect'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('allowing nothing connects nothing, and explains the way back', (
    tester,
  ) async {
    source.granted = {};
    source.answer = (_) => {};
    await start(tester);
    await tap(tester, find.text('Connect'));
    await tap(tester, button('Continue to Health Connect'));
    expect(await store.connection(), isNull);
    expect(source.askedHistory, 0);
    await show(tester, find.textContaining('Nothing was allowed'));
    await tap(tester, find.text('Open Health Connect'));
    expect(source.settingsOpened, 1);
    // Allowed there. Continue doesn't need to ask again.
    source.granted = {...HealthKind.values};
    source.asked.clear();
    await tap(tester, button('Continue to Health Connect'));
    expect(await store.connection(), isNotNull);
  });

  testWidgets('Health Connect can be installed first on older phones', (
    tester,
  ) async {
    source.availability = HealthAvailability.needsInstall;
    await start(tester);
    await tap(tester, find.text('Connect'));
    await tap(tester, button('Get Health Connect'));
    expect(source.installs, 1);
    source.availability = HealthAvailability.ready;
    // Off to the store and back.
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(button('Continue to Health Connect'), findsOneWidget);
  });

  testWidgets('a phone without Health Connect gets no dead button', (
    tester,
  ) async {
    source.availability = HealthAvailability.missing;
    await start(tester);
    await tap(tester, find.text('Connect'));
    expect(find.text('This phone has no Health Connect'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('it syncs again when you come back to the app', (tester) async {
    await start(tester, connected: true);
    await show(tester, find.text('Nothing from Google Health yet'));
    source.put(walk('a'));
    now = now.add(const Duration(minutes: 20));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await expectRow(tester, 'Last synced', 'Today, 16:00');
    await expectRow(tester, 'Steps', 'Today, 10:05');
  });

  testWidgets('a slow sync blocks nothing', (tester) async {
    await start(tester, connected: true);
    final gate = Completer<void>();
    source.before = (_) => gate.future;
    source.put(walk('a'));
    await show(tester, button('Sync now'));
    await tester.tap(button('Sync now'));
    await tester.pump(const Duration(milliseconds: 100));
    // It says so, and everything else still works.
    expect(tester.widget<FilledButton>(button('Sync now')).onPressed, isNull);
    await tester.tap(find.text('Today'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(AddButton).hitTestable(), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();
    await expectRow(tester, 'Steps', 'Today, 10:05');
  });

  testWidgets('a kind you switch off keeps its last reading', (tester) async {
    source.put(walk('a'));
    await start(tester, connected: true);
    source.granted = {...HealthKind.values}..remove(HealthKind.steps);
    await tap(tester, button('Sync now'));
    await expectRow(tester, 'Steps', 'Off, last reading today, 10:05');
    await tap(tester, find.text('Open Health Connect'));
    expect(source.settingsOpened, 1);
    source.hasSettings = false;
    await tap(tester, find.text('Open Health Connect'));
    expect(find.textContaining('could not be opened'), findsOneWidget);
  });

  testWidgets('a problem is explained and goes once it is solved', (
    tester,
  ) async {
    source.put(walk('a'));
    await start(tester, connected: true);
    source.before = (_) async =>
        throw const HealthSourceException(HealthTrouble.tooMany);
    now = now.add(const Duration(hours: 1));
    await tap(tester, button('Sync now'));
    await expectRow(tester, 'Last synced', 'Today, 15:40');
    expect(find.textContaining('about 15 minutes'), findsOneWidget);
    await expectRow(tester, 'Steps', 'Today, 10:05');
    source.before = null;
    await tap(tester, button('Sync now'));
    await expectRow(tester, 'Last synced', 'Today, 16:40');
    expect(find.textContaining('about 15 minutes'), findsNothing);
  });

  testWidgets('a kind that can’t be read is named', (tester) async {
    source.put(walk('a'));
    source.before = (call) async {
      if (call.endsWith(HealthKind.skinTemperature.code)) {
        throw const HealthSourceException(HealthTrouble.failed);
      }
    };
    await start(tester, connected: true);
    await expectRow(tester, 'Last synced', 'Today, 15:40');
    expect(
      find.textContaining('Could not read everything for: Skin temperature.'),
      findsOneWidget,
    );
    await expectRow(tester, 'Steps', 'Today, 10:05');
  });

  testWidgets('older data can still be added after connecting', (tester) async {
    source.put(walk('a'));
    source.put(
      SourceRecord(
        app: googleHealthApp,
        id: 'old',
        kind: HealthKind.weight,
        start: DateTime(2026, 10, 1, 8),
        end: DateTime(2026, 10, 1, 8),
        number: 70,
      ),
    );
    await start(tester, connected: true);
    // Health Connect is within reach although nothing is off.
    await tap(tester, find.text('Open Health Connect'));
    expect(source.settingsOpened, 1);
    source.allowHistory = false;
    await tap(tester, find.text('Add older data'));
    expect(find.textContaining('wasn’t allowed'), findsOneWidget);
    // The message covers the button for a moment.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    await expectRow(tester, 'Weight', 'Nothing yet');
    source.allowHistory = true;
    await tap(tester, find.text('Add older data'));
    expect(source.askedHistory, 2);
    await expectRow(tester, 'Weight', 'Thu 1 Oct, 08:00');
    await show(tester, button('Sync now'));
    expect(find.text('Add older data'), findsNothing);
  });

  testWidgets(
    'Sync now works after adding older data, although coming back from '
    'Android’s own screen starts a sync too',
    (tester) async {
      final phone = _OwnScreen(() => now);
      source = phone;
      source.put(walk('a'));
      await start(tester, connected: true);
      // Long enough for the sync on coming back to look for something new.
      now = now.add(const Duration(minutes: 10));
      final gate = Completer<void>();
      source.before = (call) async {
        if (!phone.slow) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (call.startsWith('read') &&
            source.reads.last.to.isBefore(DateTime(2026, 11, 25))) {
          await gate.future;
        }
      };
      await show(tester, find.text('Add older data'));
      phone.slow = true;
      await tester.tap(find.text('Add older data'));
      Future<void> wait() async {
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final button = find.widgetWithText(
        FilledButton,
        'Sync now',
        skipOffstage: false,
      );
      await wait();
      // It has come to the older days, and those take long.
      expect(source.reads.last.to.isBefore(DateTime(2026, 11, 25)), isTrue);
      expect(
        find.text('Looking for new data…', skipOffstage: false),
        findsNothing,
      );
      expect(tester.widget<FilledButton>(button).enabled, isTrue);
      gate.complete();
      await wait();
      expect(tester.widget<FilledButton>(button).enabled, isTrue);
    },
  );

  testWidgets('Sync now works while older days are read', (tester) async {
    await start(tester, connected: true);
    final gate = Completer<void>();
    source.before = (call) async {
      if (call.startsWith('read')) await gate.future;
    };
    source.history = HistoryAccess.on;
    await show(tester, button('Sync now'));
    await tester.tap(button('Sync now'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // What is new is in. Only older days are left.
    source.put(walk('a'));
    expect(
      tester.widget<FilledButton>(button('Sync now')).onPressed,
      isNotNull,
    );
    // The progress bar pushed it down.
    await tester.ensureVisible(button('Sync now'));
    await tester.pump();
    await tester.tap(button('Sync now'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<FilledButton>(button('Sync now')).onPressed, isNull);
    gate.complete();
    await tester.pumpAndSettle();
    await expectRow(tester, 'Steps', 'Today, 10:05');
  });

  testWidgets('with data only from another app, you can choose that one', (
    tester,
  ) async {
    source.put(walk('phone', app: phoneItself));
    source.put(walk('fit', app: 'com.google.android.apps.fitness', day: 25));
    await start(tester, connected: true);
    await show(tester, find.text('Nothing from Google Health yet'));
    expect(find.textContaining('Partner apps'), findsOneWidget);
    await tap(tester, find.text('Use another app’s data'));
    expect(find.text('This phone’s step counter'), findsOneWidget);
    await tap(tester, find.text('Google Fit'));
    await tap(tester, button('Use this app'));
    expect((await store.connection())!.app, 'com.google.android.apps.fitness');
    await expectRow(tester, 'Steps', 'Yesterday, 10:05');
    // Advice about Google Health would be wrong now.
    await show(tester, find.text('From Google Fit'));
    await show(tester, button('Sync now'));
    expect(find.textContaining('Google Health and pull down'), findsNothing);
  });

  testWidgets('a source that can’t be read leaves everything as it was', (
    tester,
  ) async {
    source.put(walk('a'));
    source.put(walk('phone', app: phoneItself));
    await start(tester, connected: true);
    await tap(tester, find.text('Use another app’s data'));
    await tap(tester, find.text('This phone’s step counter'));
    source.before = (_) async =>
        throw const HealthSourceException(HealthTrouble.failed);
    await tap(tester, button('Use this app'));
    expect(find.textContaining('Nothing was changed.'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect((await store.connection())!.app, googleHealthApp);
    await expectRow(tester, 'Steps', 'Today, 10:05');
  });

  testWidgets('Today says that no Fitbit data has come, until some has', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Today'));
    final silent = find.text('No Fitbit data yet');
    // The way to connect says enough.
    expect(silent, findsNothing);
    await tap(tester, find.textContaining('Connect your Fitbit'));
    await tap(tester, button('Continue to Health Connect'));
    // It can't know whether anything is coming.
    expect(find.textContaining('on its way'), findsNothing);
    expect(
      find.text('Connected. Looking for your Fitbit data…'),
      findsOneWidget,
    );
    expect(silent, findsOneWidget);
    await tap(tester, silent);
    expect(find.text('Your data'), findsOneWidget);
    await show(tester, find.text('Nothing from Google Health yet'));
    await show(tester, find.textContaining('Partner apps'));

    // Steps of the phone itself are not from the Fitbit.
    source.put(walk('phone', app: phoneItself));
    await show(tester, button('Sync now'));
    await tap(tester, button('Sync now'));
    await tap(tester, find.text('Today'));
    expect(silent, findsOneWidget);

    source.put(walk('a'));
    await tap(tester, find.text('Data'));
    await show(tester, button('Sync now'));
    await tap(tester, button('Sync now'));
    await tap(tester, find.text('Today'));
    expect(silent, findsNothing);
    // Data came once, so the set-up works.
    source.delete('a');
    await tap(tester, find.text('Data'));
    await show(tester, button('Sync now'));
    await tap(tester, button('Sync now'));
    await tap(tester, find.text('Today'));
    expect(silent, findsNothing);
  });

  testWidgets('Today doesn’t say so while it still looks at older days', (
    tester,
  ) async {
    // Not worn for the last ten days.
    source.put(walk('a', day: 10));
    final gate = Completer<void>();
    var steps = 0;
    source.before = (call) async {
      if (call == 'read steps' && ++steps > 1) await gate.future;
    };
    await start(tester);
    await tap(tester, find.text('Today'));
    final silent = find.text('No Fitbit data yet');
    await tester.tap(find.textContaining('Connect your Fitbit'));
    await tester.pumpAndSettle();
    await tester.tap(button('Continue to Health Connect'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(silent, findsNothing, reason: '$i');
    }
    expect(steps, 2);
    gate.complete();
    await tester.pumpAndSettle();
    expect((await store.connection())!.seen, contains(googleHealthApp));
    expect(silent, findsNothing);
  });

  testWidgets('a change of source that was interrupted says to choose again', (
    tester,
  ) async {
    source.put(walk('a'));
    source.put(walk('phone', app: phoneItself));
    await start(tester, connected: true);
    await tap(tester, find.text('Use another app’s data'));
    await tap(tester, find.text('This phone’s step counter'));
    source.before = (_) async =>
        throw const HealthSourceException(HealthTrouble.busy);
    await tap(tester, button('Use this app'));
    expect(find.textContaining('The change didn’t finish'), findsOneWidget);
    expect(find.textContaining('carries on'), findsNothing);
    expect(find.textContaining('last sync'), findsNothing);
    // The app is still chosen, so one tap is enough.
    source.before = null;
    await tap(tester, button('Use this app'));
    expect((await store.connection())!.app, phoneItself);
  });

  testWidgets('a change of source can be cancelled while it reads', (
    tester,
  ) async {
    source.put(walk('a'));
    source.put(walk('phone', app: phoneItself));
    await start(tester, connected: true);
    for (final cancel in [
      () => tester.tap(find.text('Cancel')),
      tester.binding.handlePopRoute,
    ]) {
      await tap(tester, find.text('Use another app’s data'));
      await tap(tester, find.text('This phone’s step counter'));
      final gate = Completer<void>();
      source.before = (call) async {
        if (call == 'read steps') await gate.future;
      };
      await tester.tap(button('Use this app'));
      await tester.pump(const Duration(milliseconds: 50));
      await cancel();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(AlertDialog), findsNothing);
      gate.complete();
      source.before = null;
      await tester.pumpAndSettle();
      expect((await store.connection())!.app, googleHealthApp);
      await expectRow(tester, 'Steps', 'Today, 10:05');
    }
  });

  testWidgets('what happens to the data is a page of its own', (tester) async {
    await start(tester);
    await tap(tester, find.text('Connect'));
    await tap(tester, find.text('What happens to my data?'));
    expect(find.text('It stays on this phone'), findsOneWidget);
    await tester.pumpWidget(const HealthPrivacyApp());
    expect(find.text('It stays on this phone'), findsOneWidget);
    expect(find.textContaining('is never sent anywhere'), findsOneWidget);
    expect(find.textContaining('online for one thing only'), findsOneWidget);
  });

  testWidgets('nothing overflows with large text on a small phone, in the '
      'dark', (tester) async {
    source.put(walk('phone', app: phoneItself));
    await start(tester, small: true);
    await tap(tester, find.text('Connect'));
    await tap(tester, find.text('What happens to my data?'));
    final title = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text('Your health data'),
        matching: find.byType(RichText),
      ),
    );
    expect(title.didExceedMaxLines, isFalse);
    await show(tester, find.text('You stay in charge'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await show(tester, tick('Data older than 30 days'));
    await tap(tester, button('Continue to Health Connect'));
    source.granted = {...HealthKind.values}..remove(HealthKind.variability);
    await tap(tester, button('Sync now'));
    await tap(tester, find.text('Use another app’s data'));
    await tap(tester, find.text('This phone’s step counter'));
    await tap(tester, button('Use this app'));
    await expectRow(tester, 'Heart rate variability', 'Off');
    await show(tester, button('Sync now'));
  });
}

/// Leaves the app for Android's own screen when asked for older data, and comes
/// back.
class _OwnScreen extends FakeHealthSource {
  _OwnScreen(super.now);

  /// As on a phone, every answer takes a moment. So the sync that starts on
  /// coming back is ahead.
  bool slow = false;

  @override
  Future<void> requestHistory() async {
    final app = TestWidgetsFlutterBinding.instance;
    app.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await super.requestHistory();
    app.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  @override
  Future<HealthAccess> access() async {
    if (slow) await Future<void>.delayed(const Duration(milliseconds: 1));
    return super.access();
  }
}
