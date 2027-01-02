import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:everybit/app.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/draft_store.dart';
import 'package:everybit/data/explain_store.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health_connection.dart' show HistoryAccess;
import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/domain/explain.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/platform/food_ai.dart';
import 'package:everybit/platform/food_photo.dart';
import 'package:everybit/ui/energy_providers.dart';
import 'package:everybit/ui/evening_providers.dart';
import 'package:everybit/ui/explain_providers.dart';
import 'package:everybit/ui/health_providers.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:everybit/platform/phone_ai.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_evening_phone.dart';
import 'fake_food.dart';
import 'fake_phone.dart';
import 'health_helpers.dart' show FakeHealthSource;
import 'helpers.dart';
import 'sample_days.dart';
import 'widget_helpers.dart';

/// How a phone is set up. Every screen is looked at on several of these.
class Setting {
  const Setting(
    this.name, {
    this.size = phone,
    this.text = 1,
    this.dark = false,
    this.hours24 = true,
  });
  final String name;
  final Size size;
  final double text;
  final bool dark;
  final bool hours24;

  static const small = Size(320, 568);
  static const phone = Size(360, 780);
  static const onItsSide = Size(780, 360);
  static const tablet = Size(800, 1280);

  @override
  String toString() => name;
}

/// Every size, theme, text size and clock at least once, and the hard ones
/// together. All combinations would be 72, and most would find the same.
const settings = [
  Setting('phone'),
  Setting('phone, dark, larger text', text: 1.3, dark: true, hours24: false),
  Setting('small phone', size: Setting.small, dark: true),
  Setting(
    'small phone, larger text',
    size: Setting.small,
    text: 1.3,
    hours24: false,
  ),
  Setting(
    'small phone, largest text',
    size: Setting.small,
    text: 2,
    dark: true,
    hours24: false,
  ),
  Setting('phone, largest text', text: 2),
  Setting('phone on its side', size: Setting.onItsSide, hours24: false),
  Setting(
    'phone on its side, largest text',
    size: Setting.onItsSide,
    text: 2,
    dark: true,
  ),
  Setting('tablet', size: Setting.tablet, text: 1.3, hours24: false),
];

/// The ones where dialogs are tightest, in both themes.
final tightSettings = [
  for (final s in settings)
    if (s.size != Setting.tablet && (s.text == 2 || s.name == 'phone')) s,
];

/// What is in the app when a test starts.
enum Contents { empty, filled, longNames }

/// As long as a name can be: 60 for a medicine and 40 for a tracker. One has an
/// emoji, one is read from right to left.
const longMedicine =
    'Magnesium glycinate with vitamin B6, 2 capsules at dinner 🌙';
const rtlMedicine =
    'فيتامين د مع الكالسيوم والمغنيسيوم بعد وجبة الإفطار كل صباح';
const longTracker = 'Glasses of sparkling water with lemon 🍋🌙';
const rtlTracker = 'أكواب الماء الفوار مع شرائح الليمون يومي';

/// An AI that the phone doesn't have.
class NoAi implements PhoneAi {
  @override
  Future<PhoneAiStatus> status() async => PhoneAiStatus.unsupported;
  @override
  Stream<DownloadProgress> download() => const Stream.empty();
  @override
  Future<String> generate(String prompt) =>
      throw const PhoneAiException(PhoneAiProblem.unsupported);
  @override
  Future<void> cancel() async {}
}

/// The whole app, on a phone with a [Setting] and some [Contents].
class World {
  World._(this.tester, this.setting);
  final WidgetTester tester;
  final Setting setting;

  static final now = DateTime(2026, 12, 26, 15, 40);
  static final today = LocalDay(2026, 12, 26);

  late final Repository repo;
  late final MedicineStore medicines;
  late final FakePhone phone;
  late final FakeEveningPhone evening;
  late final FakeHealthSource source;
  final files = MemoryFiles();

  /// Most phones have none.
  PhoneAi ai = NoAi();

  /// Null for an app built without one.
  FoodAi? foodAi = FakeFoodAi();
  FoodCamera camera = FakeFoodCamera();
  String? foodAiTrouble;

  static Future<World> open(
    WidgetTester tester, {
    Setting setting = const Setting('phone'),
    Contents contents = Contents.filled,
    Future<void> Function(World)? before,
  }) async {
    useSetting(tester, setting);
    final w = World._(tester, setting);
    DateTime clock() => now;
    DateTime wall() => Moment.fromLocal(now).wall;
    w
      ..repo = widgetRepo(now: clock)
      ..medicines = MedicineStore(w.repo.db, now: clock)
      ..phone = FakePhone(wall)
      ..evening = FakeEveningPhone(wall)
      ..source = FakeHealthSource(clock);
    switch (contents) {
      case Contents.empty:
        await w.repo.addStarters();
      case Contents.filled:
        await w._fill();
      case Contents.longNames:
        await w._fillWithLongNames();
    }
    await before?.call(w);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(w.repo),
          backupFilesProvider.overrideWithValue(w.files),
          backupServiceProvider.overrideWithValue(
            BackupService(w.repo, cost: quick),
          ),
          nowProvider.overrideWithValue(clock),
          remindersProvider.overrideWithValue(w.phone),
          eveningRemindersProvider.overrideWithValue(w.evening),
          healthSourceProvider.overrideWithValue(w.source),
          phoneAiProvider.overrideWithValue(w.ai),
          foodAiProvider.overrideWithValue(w.foodAi),
          foodCameraProvider.overrideWithValue(w.camera),
          foodAiTroubleProvider.overrideWithValue(w.foodAiTrouble),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
    return w;
  }

  static DateTime at(int day, int hour, [int minute = 0]) =>
      DateTime.utc(2026, 12, day, hour, minute);

  Future<Tracker> tracker(String name) async =>
      (await repo.trackers()).firstWhere((t) => t.name == name);

  Future<void> log(
    String name,
    int hour, {
    int minute = 0,
    int daysAgo = 0,
    double? number,
    String? words,
    String? note,
    List<String> tags = const [],
  }) async => repo.addEntry(
    await tracker(name),
    at: Moment.fromPhoneWall(today.addDays(-daysAgo).wallAt(hour, minute)),
    number: number,
    words: words,
    note: note,
    tags: tags,
  );

  Future<Medicine> medicine(
    String name, {
    String dose = '1 tablet',
    List<String> times = const [],
    LocalDay? lastDay,
  }) async {
    // Before today, so that there are doses in the days behind.
    final then = MedicineStore(repo.db, now: () => DateTime(2026, 12, 18, 5));
    final (m, _) = await then.create(
      MedicineDraft(
        name: name,
        dose: dose,
        times: [for (final t in times) ClockTime.parse(t)],
        whenNeeded: times.isEmpty,
        lastDay: lastDay,
      ),
    );
    return m;
  }

  Future<void> _fill() async {
    final days = SampleDays(last: today.addDays(-1), count: 45, pulseTrend: 6);
    await days.saveTo(repo.db);
    final water = await repo.tracker('water');
    await repo.updateTracker(
      water!,
      const TrackerDraft(
        name: 'Water',
        type: TrackerType.amount,
        unit: 'ml',
        usualAmount: 250,
        goalKind: GoalKind.atLeast,
        goalValue: 2000,
      ),
    );
    final coffee = await repo.tracker('coffee');
    await repo.updateTracker(
      coffee!,
      const TrackerDraft(
        name: 'Coffee',
        type: TrackerType.amount,
        unit: 'cup',
        usualAmount: 1,
        goalKind: GoalKind.atMost,
        goalValue: 2,
      ),
    );
    await repo.createTracker(
      const TrackerDraft(name: 'Weight', type: TrackerType.amount, unit: 'kg'),
    );
    final gone = await repo.createTracker(
      const TrackerDraft(name: 'Smoke', type: TrackerType.yesNo),
    );
    final other = await repo.createTracker(
      const TrackerDraft(name: 'Stretching', type: TrackerType.yesNo),
    );
    await log('Smoke', 12, daysAgo: 3, number: 1);
    await log('Stretching', 12, daysAgo: 4, number: 1);
    await repo.deleteTracker(gone);
    await repo.deleteTracker(other);

    await log('Weight', 7, daysAgo: 1, number: 72.4);
    await log('Water', 9, number: 1250, note: 'After a run');
    await log('Coffee', 8, minute: 10, number: 1);
    await log('Coffee', 14, minute: 30, number: 2);
    await log('Mood', 10, number: 4);
    await log(
      'Meals',
      13,
      words: 'Lentil soup and bread',
      tags: ['lunch', 'home'],
    );
    await log('Ate out', 13, number: 0);
    for (final (hour, amount) in [(11, 300.0), (12, 150.0)]) {
      await log('Water', hour, number: amount);
      final all = await repo.entriesOn(today);
      await repo.deleteEntry(all.firstWhere((e) => e.number == amount));
    }
    await repo.addUsual(
      (await tracker('Meals')),
      label: 'Breakfast',
      words: 'Oats with berries',
      tags: ['breakfast'],
    );
    await repo.addUsual(
      (await tracker('Coffee')),
      label: 'Double espresso',
      number: 2,
    );

    final iron = await medicine('Iron', times: ['09:00', '21:00']);
    await medicine('Vitamin D', dose: '2 drops', times: ['14:00']);
    final ibuprofen = await medicine('Ibuprofen', dose: '400 mg');
    await medicine(
      'Antibiotic',
      times: ['08:00'],
      lastDay: LocalDay(2026, 12, 24),
    );
    final stopped = await medicine('Zinc', times: ['12:00']);
    await medicines.answer(
      iron.id,
      today,
      ClockTime.parse('09:00'),
      DoseStatus.taken,
    );
    await medicines.answer(
      iron.id,
      today.addDays(-1),
      ClockTime.parse('09:00'),
      DoseStatus.skipped,
    );
    await medicines.logNeeded(
      ibuprofen.id,
      at: Moment.fromPhoneWall(today.wallAt(11, 20)),
    );
    await medicines.stop(stopped);

    final health = HealthStore(repo.db);
    source.history = HistoryAccess.off;
    await saveNumbers(repo, today, {
      DayMetric.asleepMinutes: 434,
      DayMetric.steps: 8214,
      DayMetric.restingHeartRate: 61,
      DayMetric.variability: 42,
      DayMetric.breathing: 14.2,
      DayMetric.exerciseMinutes: 32,
    });
    await repo.db.batch(
      (b) => b.insertAll(repo.db.healthRecords, [
        healthRecord(
          HealthKind.sleep,
          at(25, 23, 10),
          at(26, 6, 52),
          detail: stages(mockupNight),
        ),
        healthRecord(
          HealthKind.sleep,
          at(26, 14),
          at(26, 14, 35),
          detail: stages('L35'),
        ),
        healthRecord(
          HealthKind.steps,
          at(26, 12),
          at(26, 12, 40),
          number: 1820,
        ),
        for (var i = 0; i < 12; i++)
          healthRecord(
            HealthKind.heartRate,
            at(26, 7, i * 30),
            at(26, 7, i * 30 + 29),
            detail: HeartDetail([(second: 0, bpm: 60.0 + 3 * i)]).encode(),
          ),
      ]),
    );
    // Without a connection, as opening the app would then read everything
    // again from a source that has nothing. Data has a test of its own.
    await health.setLastSync(now);

    final insights = InsightsStore(repo.db);
    await insights.setPreference(
      EveningChoice.key,
      EveningChoice(on: true, trackers: {water.id}).encode(),
    );
    await insights.setPreference(
      ScoreRules.key,
      ScoreRules.initial.withOn(true).encode(),
    );
    final answers = ExplainStore(repo.db, now: () => now);
    for (final (question, sentence) in [
      ('How did you sleep last night?', 'Last night you slept 7 h 14 min.'),
      ('How many steps today?', 'You walked 8,214 steps so far today.'),
    ]) {
      await answers.add(
        ExplainTopic(
          question: question,
          statements: [
            Statement(
              subject: 'health:asleep',
              period: '2026-12-26',
              text: sentence,
              dates: const [
                (label: 'Last night', value: 'The night to Saturday'),
              ],
            ),
          ],
        ),
        today,
      );
    }
    final drafts = DraftStore(repo.db, now: () => now);
    await drafts.keep((
      path: '/log/coffee',
      title: 'Coffee',
      fields: {
        'type': TrackerType.amount.code,
        'unit': 'cup',
        'value': '3',
        'at': null,
        'offset': null,
        'as_usual': false,
        'usual_name': '',
      },
    ));
    await drafts.keep((
      path: '/log/meals',
      title: 'Meals',
      fields: {
        'type': TrackerType.words.code,
        'unit': null,
        'value': 'Half a sandw',
        'at': null,
        'offset': null,
        'as_usual': false,
        'usual_name': '',
      },
    ));
  }

  Future<void> _fillWithLongNames() async {
    for (final name in [longTracker, rtlTracker]) {
      final t = await repo.createTracker(
        TrackerDraft(
          name: name,
          type: TrackerType.amount,
          unit: 'big glasses 🌙',
          usualAmount: 1234.5,
          goalKind: GoalKind.atLeast,
          goalValue: 12345.5,
        ),
      );
      await repo.addUsual(t, label: 'Usual $name', number: 1234.5);
      await log(name, 9, number: 123456.75, note: name * 3, tags: [name]);
      await log(name, 9, daysAgo: 1, number: 1);
    }
    for (final name in [longMedicine, rtlMedicine]) {
      await medicine(name, dose: name, times: ['09:00', '21:00']);
    }
    await medicine('Needed $rtlTracker', dose: longMedicine);
  }

  GoRouter get router => GoRouter.of(tester.element(_front));
  Finder get _front => find.byType(Scaffold).last;

  /// Opens a screen the way a link does.
  Future<void> go(String path, {Object? extra}) async {
    tabs.contains(path) ? router.go(path) : router.push(path, extra: extra);
    await tester.pumpAndSettle();
  }

  static const tabs = {'/today', '/trends', '/trackers', '/data'};

  /// Closes everything that is open on top of Today.
  Future<void> home() async {
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    // Also a menu, which is open inside its own tab.
    final all = tester.stateList<NavigatorState>(find.byType(Navigator));
    for (final n in all.toList().reversed) {
      n.popUntil((r) => r.isFirst);
    }
    router.go('/today');
    await tester.pumpAndSettle();
    frontList(tester)?.position.jumpTo(0);
    await tester.pumpAndSettle();
    if (find.text('Day').hitTestable().evaluate().isNotEmpty) {
      await tapText('Day');
    }
    final today = find.text('Back to today');
    if (today.evaluate().isNotEmpty) await tap(today);
  }

  /// The date between two arrows, which opens a calendar.
  Finder get date => find.byWidgetPredicate(
    (w) =>
        w is Semantics &&
        (w.properties.hint?.startsWith('Choose a day') ?? false),
  );

  /// Scrolls to [f] on the screen in front, and taps it.
  Future<void> tap(Finder f) async {
    await reach(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// Waits for work on another isolate, such as opening a backup.
  Future<void> settleReal(Finder f) async {
    for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(f, findsOneWidget);
  }

  Future<void> tapText(String text) => tap(find.text(text).hitTestable());

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> reach(Finder f) async {
    if (f.evaluate().isEmpty) {
      final list = frontList(tester);
      if (list == null) fail('$f is not on the screen');
      list.position.jumpTo(0);
      await tester.pumpAndSettle();
      while (f.evaluate().isEmpty) {
        final p = list.position;
        if (p.pixels >= p.maxScrollExtent) {
          fail('$f is not on the screen, on a $setting');
        }
        p.jumpTo((p.pixels + 200).clamp(0, p.maxScrollExtent));
        await tester.pumpAndSettle();
      }
    }
    await Scrollable.ensureVisible(f.evaluate().first, alignment: .5);
    await tester.pumpAndSettle();
  }
}

/// Makes the test's window a phone with this [setting].
void useSetting(WidgetTester tester, Setting setting) {
  tester.view.physicalSize = setting.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final platform = tester.platformDispatcher;
  platform
    ..alwaysUse24HourFormatTestValue = setting.hours24
    ..textScaleFactorTestValue = setting.text
    ..platformBrightnessTestValue = setting.dark
        ? Brightness.dark
        : Brightness.light;
  addTearDown(platform.clearAllTestValues);
}

/// The list in front that goes furthest, or null when everything fits.
ScrollableState? frontList(WidgetTester tester) {
  ScrollableState? longest;
  for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
    final s = (e as StatefulElement).state as ScrollableState;
    if (s.axisDirection != AxisDirection.down) continue;
    if (!s.position.hasContentDimensions) continue;
    // A text field scrolls too.
    if (e.findAncestorWidgetOfExactType<EditableText>() != null) continue;
    if (s.position.maxScrollExtent <= 0) continue;
    if (longest == null ||
        s.position.maxScrollExtent > longest.position.maxScrollExtent) {
      longest = s;
    }
  }
  return longest;
}

/// What makes a screen hard to use, found by looking at all of it.
class Inspector {
  Inspector(this.tester, {this.mayCutNames = false});
  final WidgetTester tester;

  /// Whether a name may end in "…". A screen reader still reads all of it.
  final bool mayCutNames;

  /// Each with the screen it was found on.
  final problems = <String>{};

  /// How many screens, and how many views of them, were looked at.
  int screens = 0, views = 0;

  /// Looks at the screen in front from top to bottom.
  Future<void> look(String screen, {bool contrast = true}) async {
    screens++;
    // Scrolling closes a menu.
    final isMenu = find.byType(MenuItemButton).evaluate().isNotEmpty;
    final list = isMenu ? null : frontList(tester);
    list?.position.jumpTo(0);
    await tester.pumpAndSettle();
    while (true) {
      // Scrolling moves what a screen reader knows of the page without cutting
      // it to size again, which leaves half a button where a whole one is.
      _measureAgain(tester.binding.renderViews.single);
      await tester.pump();
      await _lookHere(screen, contrast: contrast);
      if (list == null || !list.mounted) break;
      final p = list.position;
      if (p.pixels >= p.maxScrollExtent) break;
      p.jumpTo(
        (p.pixels + p.viewportDimension * .7).clamp(0, p.maxScrollExtent),
      );
      await tester.pumpAndSettle();
    }
  }

  static void _measureAgain(RenderObject o) {
    o.markNeedsSemanticsUpdate();
    o.visitChildren(_measureAgain);
  }

  void _add(String screen, String problem) => problems.add('$screen: $problem');

  Future<void> _lookHere(String screen, {required bool contrast}) async {
    views++;
    if (tester.takeException() case final e?) {
      _add(screen, '$e'.split('\n').take(3).join(' '));
    }
    for (final rule in [_TapTargets(tester), labeledTapTargetGuideline]) {
      final found = await rule.evaluate(tester);
      if (!found.passed) {
        for (final line in found.reason!.split('\n')) {
          if (line.startsWith('Semantics')) _add(screen, line);
        }
      }
    }
    for (final p in [
      ...twins(tester),
      ...withoutRole(tester),
      ...cutText(tester, mayCutNames: mayCutNames),
      if (contrast) ...await paleText(tester),
    ]) {
      _add(screen, p);
    }
  }

  void expectNone() {
    if (problems.isNotEmpty) {
      fail('Hard to use:\n${problems.map((p) => '• $p').join('\n')}');
    }
  }
}

/// Flutter's rule that everything to tap is at least 48 by 48, without what is
/// only half on the screen. It leaves that out itself in a ListView, but not in
/// a SingleChildScrollView, which most forms here have.
class _TapTargets extends MinimumTapTargetGuideline {
  _TapTargets(WidgetTester tester)
    : _edges = [for (final e in find.byType(Scrollable).evaluate()) _rectOf(e)],
      _calendars = [
        for (final e in find.byType(CalendarDatePicker).evaluate()) _rectOf(e),
      ],
      super(
        size: const Size(48, 48),
        link: 'https://support.google.com/accessibility/android/answer/7101858',
      );
  final List<Rect> _edges;

  /// Seven days side by side get less than 48 each on most phones. That is how
  /// Android's own calendar has it, and how anyone expects a week to look. In
  /// the app's own weeks and months, a day is at least 40 wide and 48 high.
  final List<Rect> _calendars;

  @override
  bool shouldSkipNode(SemanticsNode node) {
    if (super.shouldSkipNode(node)) return true;
    var rect = node.rect;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      if (n.transform case final t?) rect = MatrixUtils.transformRect(t, rect);
    }
    if (_calendars.any((c) => c.contains(rect.center)) &&
        int.tryParse(node.label.split(',').first) != null) {
      return true;
    }
    if (node.hint == 'Open this day' && rect.width >= 40 && rect.height >= 48) {
      return true;
    }
    return _edges.any(
      (e) =>
          e.overlaps(rect) &&
          (rect.top < e.top + 1 || rect.bottom > e.bottom - 1),
    );
  }
}

Rect _rectOf(Element e) {
  final box = e.renderObject! as RenderBox;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

/// Everything a screen reader stops at, also what is just out of sight.
List<SemanticsData> stops(WidgetTester tester) {
  final all = <SemanticsData>[];
  void visit(SemanticsNode node) {
    if (!node.isMergedIntoParent && !node.isInvisible) {
      all.add(node.getSemanticsData());
    }
    node.visitChildren((n) {
      visit(n);
      return true;
    });
  }

  for (final view in tester.binding.renderViews) {
    visit(view.owner!.semanticsOwner!.rootSemanticsNode!);
  }
  return all;
}

bool canTap(SemanticsData d) =>
    d.hasAction(SemanticsAction.tap) || d.hasAction(SemanticsAction.longPress);

/// What a screen reader says at a stop.
String saidAt(SemanticsData d) => [
  d.label,
  d.value,
  d.tooltip,
  d.hint,
].where((s) => s.isNotEmpty).join(' | ').replaceAll('\n', ' / ');

/// Controls that sound the same as another on the same screen, so that nobody
/// can tell by ear which is which.
Iterable<String> twins(WidgetTester tester) {
  final count = <String, int>{};
  for (final d in stops(tester)) {
    if (!canTap(d) || saidAt(d).isEmpty) continue;
    count.update(saidAt(d), (n) => n + 1, ifAbsent: () => 1);
  }
  return [
    for (final MapEntry(key: said, value: n) in count.entries)
      if (n > 1) '$n controls sound the same: “$said”',
  ];
}

/// What closes a sheet or a dialog with a tap beside it. It comes with Flutter,
/// and with TalkBack you go back instead.
const _besideIt = {'Dismiss', 'Scrim', 'Close sheet'};

/// Things to tap that don't say they are a button, a switch, a field and so on.
Iterable<String> withoutRole(WidgetTester tester) => [
  for (final d in stops(tester))
    if (canTap(d) &&
        !_besideIt.contains(d.label) &&
        // Flutter leaves the role out on purpose in a menu, where each line is
        // something to choose.
        !tester
            .widgetList(find.byType(MenuItemButton))
            .any(
              (m) => ((m as MenuItemButton).child as Text?)?.data == d.label,
            ) &&
        d.role == ui.SemanticsRole.none &&
        !d.flagsCollection.isButton &&
        !d.flagsCollection.isLink &&
        !d.flagsCollection.isTextField &&
        !d.flagsCollection.isSlider &&
        d.flagsCollection.isChecked == ui.CheckedState.none &&
        d.flagsCollection.isToggled == ui.Tristate.none &&
        d.flagsCollection.isSelected == ui.Tristate.none)
      'doesn’t say that it can be tapped: “${saidAt(d)}”',
];

Iterable<(Element, RenderParagraph)> _paragraphs() sync* {
  final all = find.byType(RichText).hitTestable().evaluate();
  for (final e in all) {
    yield (e, e.renderObject! as RenderParagraph);
  }
}

bool _isIcon(Element e) => e.findAncestorWidgetOfExactType<Icon>() != null;

/// Text that ends in "…" or that misses lines.
Iterable<String> cutText(
  WidgetTester tester, {
  required bool mayCutNames,
}) sync* {
  for (final (e, p) in _paragraphs()) {
    if (_isIcon(e)) continue;
    final text = p.text.toPlainText();
    if (p.didExceedMaxLines && !mayCutNames) yield 'cut off: “$text”';
    // As in a dialog without room, where the last lines are just not there. The
    // days of Flutter's calendar have little room, but none of them is cut.
    if (e.findAncestorWidgetOfExactType<CalendarDatePicker>() != null) continue;
    if (p.textSize.height > p.size.height + 1) yield 'too low: “$text”';
  }
}

/// Text that is too close to the colour behind it, by the rules of WCAG AA:
/// 4.5 to 1, and 3 to 1 for large text and for icons.
///
/// Flutter's own guideline only looks at text that a screen reader reads on its
/// own, and passes over whatever is merged into a row or a tile. That is most
/// of this app, so this looks at every piece of text that shows.
Future<List<String>> paleText(WidgetTester tester) async {
  final view = tester.binding.renderViews.single;
  final layer = view.debugLayer! as OffsetLayer;
  final (width, height) = (view.size.width.ceil(), view.size.height.ceil());
  final pixels = (await tester.binding.runAsync(() async {
    final image = await layer.toImage(Offset.zero & view.size);
    final bytes = await image.toByteData();
    image.dispose();
    return bytes;
  }))!;
  final found = <String>[];
  // What floats over the page, which is lower down in full.
  final over = [
    for (final type in _floating)
      for (final e in find.byType(type).evaluate()) _rectOf(e),
  ];
  for (final (e, p) in _paragraphs()) {
    if (_isDisabled(e)) continue;
    final text = p.text.toPlainText();
    if (text.trim().isEmpty) continue;
    final transform = p.getTransformTo(null);
    var rect = _rectOf(e)
        .intersect(Offset.zero & Size(width.toDouble(), height.toDouble()));
    // What has scrolled out of its list lies under the bars.
    if (Scrollable.maybeOf(e) case final list?) {
      rect = rect.intersect(_rectOf(list.context as Element));
    }
    if (rect.width < 2 || rect.height < 4) continue;
    // The next look, further down, has it in full.
    if (over.any((r) => r.overlaps(rect)) && !_isFloating(e)) {
      continue;
    }
    final behind = _colours(pixels, rect, width);
    final scale = transform.getMaxScaleOnAxis();
    p.text.visitChildren((span) {
      if (span is! TextSpan || (span.text ?? '').trim().isEmpty) return true;
      final style = span.style ?? p.text.style!;
      final ink = style.color ?? p.text.style!.color!;
      final size =
          p.textScaler.scale(style.fontSize ?? p.text.style!.fontSize!) * scale;
      final isBold = (style.fontWeight?.value ?? 400) >= 700;
      final large = size >= 24 || isBold && size >= 18.66;
      final needed = _isIcon(e) || large ? 3.0 : 4.5;
      for (final MapEntry(key: back, value: share) in behind.entries) {
        // Little of it may be the letters themselves or something beside them.
        if (share < .2) continue;
        final seen = Color.alphaBlend(ink, back);
        final c = contrast(seen, back);
        if (c >= needed - .01) continue;
        // Not what is behind the letters, but the letters.
        if (behind.keys.any((b) => _same(Color.alphaBlend(ink, b), back))) {
          continue;
        }
        found.add(
          'too pale, ${c.toStringAsFixed(2)} of $needed: '
          '${_isIcon(e) ? 'an icon in “${_near(e)}”' : '“$text”'}'
          ' (${_hex(ink)} on ${_hex(back)})',
        );
      }
      return true;
    });
  }
  return found;
}

const _floating = [AddButton, SnackBar];

bool _isFloating(Element e) =>
    e.findAncestorWidgetOfExactType<AddButton>() != null ||
    e.findAncestorWidgetOfExactType<SnackBar>() != null;

/// Painting and [Color.alphaBlend] don't always round alike.
bool _same(Color a, Color b) =>
    (a.r - b.r).abs() < .01 &&
    (a.g - b.g).abs() < .01 &&
    (a.b - b.b).abs() < .01;

String _hex(Color c) => c.toARGB32().toRadixString(16);

String _near(Element icon) =>
    icon
        .findAncestorRenderObjectOfType<RenderSemanticsGestureHandler>()
        ?.debugSemantics
        ?.label ??
    '?';

/// How much of [rect] has each colour, from 0 to 1.
Map<Color, double> _colours(ByteData pixels, Rect rect, int width) {
  final count = <int, int>{};
  var all = 0;
  for (var y = rect.top.floor(); y < rect.bottom.floor(); y++) {
    for (var x = rect.left.floor(); x < rect.right.floor(); x++) {
      final at = (y * width + x) * 4;
      if (at + 4 > pixels.lengthInBytes) continue;
      final rgba = pixels.getUint32(at);
      count.update(rgba, (n) => n + 1, ifAbsent: () => 1);
      all++;
    }
  }
  return {
    for (final MapEntry(key: rgba, value: n) in count.entries)
      if (n / all >= .05) Color((rgba & 0xFF) << 24 | rgba >> 8): n / all,
  };
}

/// WCAG asks nothing of a control that can't be used just now.
bool _isDisabled(Element e) {
  // A day on a calendar that you can't pick, as it is still to come.
  if (e.findAncestorWidgetOfExactType<CalendarDatePicker>() != null &&
      e.findAncestorWidgetOfExactType<ExcludeSemantics>() != null) {
    return true;
  }
  var disabled = false;
  e.visitAncestorElements((a) {
    disabled = switch (a.widget) {
      final ButtonStyleButton b => !b.enabled,
      final IconButton b => b.onPressed == null,
      final RawChip c => !c.isEnabled,
      final InputDecorator d => !d.decoration.enabled,
      _ => false,
    };
    return !disabled;
  });
  return disabled;
}

/// A screen or dialog, and how to get there from Today.
typedef Place = (String name, Future<void> Function(World w) open);

/// Looks at every place on every one of the [settings], each with one start of
/// the app. A place is left again before the next.
void sweep(
  List<Place> places, {
  Contents contents = Contents.filled,
  Iterable<Setting> on = settings,
  Future<void> Function(World)? before,
}) {
  for (final setting in on) {
    testWidgets('are easy to use on a $setting', (tester) async {
      final semantics = tester.ensureSemantics();
      final w = await World.open(
        tester,
        setting: setting,
        contents: contents,
        before: before,
      );
      final inspector = Inspector(
        tester,
        mayCutNames: contents == Contents.longNames,
      );
      for (final (name, open) in places) {
        await open(w);
        await inspector.look(name);
        await w.home();
      }
      semantics.dispose();
      // Or a list of places that never opened would pass.
      expect(inspector.views, greaterThanOrEqualTo(places.length));
      inspector.expectNone();
    });
  }
}

/// A place that has a path of its own.
Place page(String path, {Object? extra}) =>
    (path, (w) => w.go(path, extra: extra));
