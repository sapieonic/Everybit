import 'package:everybit/app.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/home_screen.dart';
import 'package:everybit/platform/reminder_background.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:everybit/ui/energy_providers.dart';
import 'package:everybit/ui/evening_providers.dart';
import 'package:everybit/ui/health_providers.dart';
import 'package:everybit/ui/home_screen_link.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:everybit/ui/tracker_tile.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_evening_phone.dart';
import 'fake_food.dart';
import 'fake_phone.dart';
import 'health_helpers.dart';
import 'helpers.dart';
import 'home_screen_test.dart' show FakeHomeScreen;
import 'phone_zone.dart';
import 'widget_helpers.dart';

/// Someone with a phone that has Everybit on it.
///
/// Everything here goes through what they see and tap. Time runs by itself, also
/// between two taps, and everything on the phone lives by the same clock: the
/// app, its timers, the reminders and Health Connect. What the app has saved
/// outlives the app, as on a real phone.
class Journey {
  Journey(this.tester, {DateTime? at})
    : _start = at ?? DateTime(2026, 12, 26, 15, 40),
      _began = tester.binding.clock.now() {
    // A tap that misses would only show later, as something else.
    WidgetController.hitTestWarningShouldBeFatal = true;
    addTearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
    tester.view.physicalSize = const Size(360, 780) * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    // Setting a brightness also tells the app to read the clock setting again.
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    newPhone();
  }

  final WidgetTester tester;
  final DateTime _start;
  final DateTime _began;

  DateTime get now => _start.add(tester.binding.clock.now().difference(_began));

  /// The clock on the wall.
  DateTime get wall => Moment.fromLocal(now).wall;
  LocalDay get today => LocalDay.ofWall(wall);

  late Repository repo;
  late FakePhone reminders;
  late FakeEveningPhone evenings;
  late FakeHealthSource health;
  late FakeHomeScreen homeScreen;
  final foodAi = FakeFoodAi();
  final camera = FakeFoodCamera();

  /// Where backups go. Not on the phone, so it is still there on the next one.
  final files = MemoryFiles();

  /// An empty phone, with nothing saved on it.
  void newPhone() {
    repo = widgetRepo(now: () => now);
    reminders = FakePhone(() => wall);
    evenings = FakeEveningPhone(() => wall);
    health = FakeHealthSource(() => now);
    homeScreen = FakeHomeScreen();
  }

  // The app and the clock -----------------------------------------------------

  /// Starts the app, as a tap on its icon does.
  Future<void> open() async {
    await repo.addStarters();
    await repo.clearOutTrackers();
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          backupFilesProvider.overrideWithValue(files),
          backupServiceProvider.overrideWithValue(
            BackupService(repo, cost: quick),
          ),
          remindersProvider.overrideWithValue(reminders),
          eveningRemindersProvider.overrideWithValue(evenings),
          healthSourceProvider.overrideWithValue(health),
          homeScreenProvider.overrideWithValue(homeScreen),
          foodAiProvider.overrideWithValue(foodAi),
          foodCameraProvider.overrideWithValue(camera),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const EverybitApp(),
      ),
    );
    await settle();
  }

  Future<void> settle() => tester.pumpAndSettle();

  /// Goes to another app.
  Future<void> leave() async {
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    // The screen stands still, but the database doesn't.
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> comeBack() async {
    for (final s in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle();
  }

  /// Leaves the app, and Android closes it to free memory. Time can pass before
  /// [open].
  Future<void> closedByAndroid() async {
    await leave();
    // Nothing is drawn while the app is hidden, unless forced.
    tester.binding.scheduleForcedFrame();
    await tester.pumpWidget(const SizedBox());
    homeScreen = FakeHomeScreen()..inUse = homeScreen.inUse;
    for (final s in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  /// Waits until the clock shows [to]. Reminders come on the way, and an open
  /// app notices each new day when it begins.
  Future<void> waitUntil(DateTime to) async {
    while (now.isBefore(to)) {
      final next = today.addDays(1).date;
      // Its own timer for a new day runs a second after it.
      final dayBegins = DateTime(
        next.year,
        next.month,
        next.day,
        dayStartHour,
        0,
        2,
      );
      final step = dayBegins.isBefore(to) ? dayBegins : to;
      final then = Moment.fromLocal(step).wall;
      reminders.passTo(then);
      evenings.passTo(then);
      await tester.pump(step.difference(now));
      await settle();
    }
  }

  Future<void> wait(Duration time) => waitUntil(now.add(time));

  /// Leaves the app, flies to another time zone in no time, and opens it there.
  Future<void> fly(String zone) async {
    await leave();
    final before = now.timeZoneOffset;
    flyTo(zone);
    reminders
      ..travel(now.timeZoneOffset - before)
      ..zone = zone;
    await comeBack();
  }

  // What a person does ----------------------------------------------------------

  static final _lists = find.byWidgetPredicate(
    (w) =>
        w is Scrollable &&
        axisDirectionToAxis(w.axisDirection) == Axis.vertical,
  );

  /// Looks for [f] from the top of the list in front to its end, without
  /// taking any time.
  Future<bool> _scrollTo(Finder f) async {
    final list = tester
        .state<ScrollableState>(_lists.hitTestable().first)
        .position;
    for (var at = 0.0; ; at += 300) {
      list.jumpTo(at.clamp(0, list.maxScrollExtent));
      await tester.pump();
      if (f.evaluate().isNotEmpty) return true;
      if (at >= list.maxScrollExtent) return false;
    }
  }

  /// Scrolls the screen in front until [f] is on it.
  Future<void> reach(Finder f) async {
    await settle();
    if (f.hitTestable().evaluate().isNotEmpty) return;
    if (f.evaluate().isEmpty) {
      expect(
        await _scrollTo(f),
        isTrue,
        reason: 'Not on this screen: $f. It says: $words',
      );
    }
    await Scrollable.ensureVisible(tester.element(f), alignment: .5);
    await settle();
    // A message can lie over the end of a list for a while.
    if (f.hitTestable().evaluate().isEmpty) await wait(messageTime);
  }

  /// A message with Undo is gone after this.
  static const messageTime = Duration(seconds: 8);

  Future<void> tap(Finder f) async {
    await reach(f);
    await tester.tap(f);
    await settle();
  }

  Future<void> tapText(String text) => tap(find.text(text));

  /// Two taps that the app only gets to see together, because it was busy
  /// drawing: nothing on the screen can have changed in between.
  Future<void> tapTwiceAtOnce(Finder f) async {
    await reach(f);
    final at = tester.getCenter(f);
    final finger = TestPointer();
    for (var i = 0; i < 2; i++) {
      tester.binding.handlePointerEvent(finger.down(at));
      tester.binding.handlePointerEvent(finger.up());
    }
    await settle();
  }

  /// Done on the keyboard, twice in the same way.
  Future<void> pressDoneTwiceAtOnce() async {
    for (var i = 0; i < 2; i++) {
      tester.binding.defaultBinaryMessenger
          .handlePlatformMessage(
            SystemChannels.textInput.name,
            SystemChannels.textInput.codec.encodeMethodCall(
              const MethodCall('TextInputClient.performAction', [
                -1, // Whichever field is being typed in.
                'TextInputAction.done',
              ]),
            ),
            null,
          )
          .ignore();
    }
    await settle();
  }

  Future<void> type(String label, String text) async {
    var f = field(label);
    // Of two with the same name, the one in the dialog in front.
    if (f.evaluate().length > 1) f = f.last;
    await reach(f);
    await tester.enterText(f, text);
    await settle();
  }

  Future<void> tab(String name) => tap(
    find.descendant(of: find.byType(TabBarWithGap), matching: find.text(name)),
  );

  /// The round plus in the middle of the tab bar.
  Future<void> openAdd() => tap(find.byType(AddButton));

  /// The tile of a tracker on Today.
  Finder tile(String name) => find.ancestor(
    of: find.text(name, skipOffstage: false),
    matching: find.byType(TrackerTile, skipOffstage: false),
  );

  /// What the tile of a tracker says below its name.
  String tileSays(String name) => tester
      .widgetList<RichText>(
        find.descendant(
          of: tile(name),
          matching: find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().length > 1,
          ),
          skipOffstage: false,
        ),
      )
      .last
      .text
      .toPlainText()
      .trim();

  /// The entries that Today lists for the day it shows, the last one first.
  Future<List<(String time, String what)>> logged() async {
    expect(await _scrollTo(find.byTooltip('Previous day')), isTrue);
    final title = find.text('Logged');
    if (!await _scrollTo(title)) return const [];
    // Its rows are built once they are near the screen.
    await Scrollable.ensureVisible(tester.element(title));
    await tester.pump();
    final below = tester.getRect(title).bottom;
    final rows = [
      for (final e in find.byIcon(Icons.edit_outlined).evaluate())
        if (tester.getRect(find.byWidget(e.widget)).top > below)
          find.ancestor(
            of: find.byWidget(e.widget),
            matching: find.byType(InkWell),
          ),
    ];
    final found = [
      for (final r in rows)
        if (wordsIn(r) case [final time, _, final what, ...]) (time, what),
    ];
    // The day is at the top.
    tester
        .state<ScrollableState>(_lists.hitTestable().first)
        .position
        .jumpTo(0);
    await settle();
    return found;
  }

  Future<void> openTile(String name) =>
      tap(find.descendant(of: tile(name), matching: find.text(name)));

  /// Opens the form of a tracker from Today, fills it in and saves it.
  Future<void> log(String name, {String? value, String? note}) async {
    await openTile(name);
    if (value != null) {
      final chip = find.widgetWithText(ChoiceChip, value);
      if (chip.evaluate().isNotEmpty) {
        await tap(chip);
      } else {
        await type(
          field('Amount').evaluate().isEmpty ? 'What was it?' : 'Amount',
          value,
        );
      }
    }
    if (note != null) await type('Note', note);
    await tap(button('Save'));
  }

  /// Opens the list called [label], and picks [option] in it.
  Future<void> choose(String label, String option) async {
    await tap(
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField),
      ),
    );
    await tap(find.text(option).last);
  }

  /// One of the things to do with a tracker, from its row in Trackers.
  Future<void> trackerMenu(String name, String action) async {
    await tab('Trackers');
    await tap(find.byTooltip(RegExp('Edit or .* $name\$')));
    await tap(find.widgetWithText(MenuItemButton, action));
  }

  /// Asks Explain, and returns all it says.
  Future<String> ask(String question) async {
    await type('Question', question);
    await tap(find.byTooltip('Ask'));
    final all = <String>[];
    for (final e in find.byType(RichText).evaluate()) {
      all.add(
        (e.widget as RichText).text.toPlainText().replaceAll('\u00a0', ' '),
      );
    }
    return all.join('\n');
  }

  /// Types a time into the clock that is open.
  Future<void> pickTime(String time) async {
    final [hour, minute] = time.split(':');
    await tap(find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, hour);
    await tester.enterText(inputs.last, minute);
    await tapText('OK');
  }

  /// Picks a day in the calendar that is open, in the month it shows.
  Future<void> pickDay(int day) async {
    await tap(
      find.descendant(
        of: find.byType(CalendarDatePicker),
        matching: find.text('$day'),
      ),
    );
    await tapText('OK');
  }

  /// The phone's own Back. Returns false when that leaves the app.
  Future<bool> back() async {
    final stays = await tester.binding.handlePopRoute();
    await settle();
    return stays;
  }

  /// Where the app is.
  String get path =>
      GoRouter.of(tester.element(find.byType(Scaffold).last)).state.uri
          .toString();

  /// Every line on the part of the screen in front that shows.
  List<String> get words => _textsOf(find.byType(RichText).hitTestable());

  /// Every line inside [f], also what is out of sight.
  List<String> wordsIn(Finder f) =>
      _textsOf(find.descendant(of: f, matching: find.byType(RichText)));

  static List<String> _textsOf(Finder f) => [
    for (final e in f.evaluate())
      (e.widget as RichText).text.toPlainText().replaceAll('\u00a0', ' '),
  ];

  // Outside the app -------------------------------------------------------------

  Future<T?> _openData<T>(Future<T> Function(EverybitDatabase db) work) async =>
      work(repo.db);

  /// A tap on a button of the widget, or on the Undo that follows it.
  Future<void> tapWidget(String link) async {
    await answerHomeScreen(
      Uri.parse(link),
      homeScreen,
      evening: evenings,
      open: _openData,
      now: () => now,
    );
    await settle();
  }

  /// Taken or Skip on a reminder that is on the phone's screen.
  Future<void> answerReminder(Reminder r, String choice) async {
    await saveReminderButton(
      MedicineStore(repo.db, now: () => now),
      reminders,
      payload: writeReminder(r, zone: reminders.zone, exact: true),
      button: choice,
      now: () => now,
    );
    await settle();
  }

  // The database ----------------------------------------------------------------

  /// From now on every change to [table] fails, as with a full phone.
  Future<void> breakTable(String table) async {
    for (final what in const ['INSERT', 'UPDATE', 'DELETE']) {
      await repo.db.customStatement(
        'CREATE TRIGGER broken_${table}_$what BEFORE $what ON $table '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
    }
  }

  Future<void> mendTable(String table) async {
    for (final what in const ['INSERT', 'UPDATE', 'DELETE']) {
      await repo.db.customStatement('DROP TRIGGER broken_${table}_$what');
    }
  }

  /// Waits for work that is not on the clock of the test, such as locking a
  /// backup.
  Future<void> untilThere(Finder f) async {
    for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    await settle();
    expect(f, findsWidgets);
  }
}
