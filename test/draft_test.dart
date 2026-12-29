import 'package:everybit/app.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/draft_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_phone.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// A form with something in it, when Android closes the app.
void main() {
  late Repository repo;
  var now = DateTime(2026, 12, 26, 13, 5);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWithValue(() => now),
          remindersProvider.overrideWithValue(
            FakePhone(() => Moment.fromLocal(now).wall),
          ),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    now = DateTime(2026, 12, 26, 13, 5);
    repo = widgetRepo(now: () => now);
    await repo.addStarters();
    await open(tester);
  }

  void app(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);

  Future<void> leave(WidgetTester tester) async {
    app(tester, const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    // The screen stands still, but the database doesn't.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> close(WidgetTester tester) async {
    // Nothing is drawn while the app is hidden, unless forced.
    tester.binding.scheduleForcedFrame();
    await tester.pumpWidget(const SizedBox());
    expect(find.byType(EverybitApp), findsNothing);
  }

  Future<void> comeBack(WidgetTester tester) async {
    app(tester, const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await tester.pumpAndSettle();
  }

  /// Leaves the app, and starts it again after Android has closed it.
  Future<void> closedByAndroid(
    WidgetTester tester, {
    Duration after = const Duration(hours: 2),
  }) async {
    await leave(tester);
    await close(tester);
    now = now.add(after);
    await comeBack(tester);
    await open(tester);
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String path) async {
    tester.element(find.byType(Scaffold).first).push(path);
    await tester.pumpAndSettle();
  }

  Finder offer(String of) => find.text('Unfinished: $of');
  String shown(WidgetTester tester, String label) =>
      tester.widget<TextField>(field(label)).controller!.text;
  Future<List<String>> kept() async => [
    for (final s in await repo.db.select(repo.db.settings).get())
      if (s.key.startsWith('draft')) '${s.key} ${s.value}',
  ];

  testWidgets('a meal comes back with its text and its time', (tester) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dal rice and curd');
    await tester.enterText(field('Note'), 'at home');
    await tester.enterText(field('Tags'), 'late');
    await tap(tester, find.text('Keep as a usual'));
    await tester.enterText(field('Name for the usual'), 'Lunch');
    await closedByAndroid(tester);

    await tap(tester, offer('Meals'));
    expect(find.textContaining('closed before you saved this'), findsOneWidget);
    expect(shown(tester, 'What was it?'), 'Dal rice and curd');
    expect(shown(tester, 'Name for the usual'), 'Lunch');
    // Not "Now", which would be two hours late.
    expect(find.text('13:05'), findsOneWidget);
    await tap(tester, button('Save'));
    final e = (await repo.entriesOn(today)).single;
    expect(
      (e.words, e.note, '${e.tags}'),
      ('Dal rice and curd', 'at home', '[late]'),
    );
    expect(e.at.toLocal(), DateTime(2026, 12, 26, 13, 5));
    expect((await repo.usuals()).single.label, 'Lunch');
    expect(offer('Meals'), findsNothing);
    expect(await kept(), isEmpty);
  });

  testWidgets('opening the tracker again does the same, and you can start '
      'over', (tester) async {
    await start(tester);
    await tap(tester, find.text('Water'));
    await tester.enterText(field('Amount'), '400');
    await closedByAndroid(tester);
    await tap(tester, find.text('Water'));
    expect(shown(tester, 'Amount'), '400');
    await tap(tester, find.text('Start over'));
    expect(shown(tester, 'Amount'), '250');
    expect(find.text('Now'), findsOneWidget);
    expect(find.text('Start over'), findsNothing);
    // Nothing is left to ask about.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(offer('Water'), findsNothing);
  });

  testWidgets('one you leave on purpose is gone', (tester) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dosa');
    // Away and back, with the form still there.
    await leave(tester);
    expect(await kept(), hasLength(1));
    await comeBack(tester);
    expect(shown(tester, 'What was it?'), 'Dosa');
    expect(await kept(), isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Leave'));
    await closedByAndroid(tester);
    expect(offer('Meals'), findsNothing);
  });

  testWidgets('one you saved, or left, just before leaving the app is no '
      'draft', (tester) async {
    await start(tester);
    // The form is still sliding away when the app goes.
    Future<void> leaveAtOnce(Finder last) async {
      await tester.tap(last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await closedByAndroid(tester);
      expect(offer('Meals'), findsNothing);
      expect(await kept(), isEmpty);
    }

    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dosa');
    await leaveAtOnce(button('Save'));
    expect(await repo.entriesOn(today), hasLength(1));

    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Idli');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await leaveAtOnce(find.text('Leave'));
  });

  testWidgets('a form you didn’t change is not kept', (tester) async {
    await start(tester);
    await tap(tester, find.text('Water'));
    await closedByAndroid(tester);
    expect(offer('Water'), findsNothing);
  });

  testWidgets('the offer can be thrown away, and undone', (tester) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dosa');
    await closedByAndroid(tester);
    await tap(tester, find.byTooltip('Throw away'));
    expect(offer('Meals'), findsNothing);
    await tap(tester, find.text('Undo'));
    await tap(tester, offer('Meals'));
    expect(shown(tester, 'What was it?'), 'Dosa');
  });

  testWidgets('after a day it is gone for good', (tester) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dosa');
    await closedByAndroid(tester, after: const Duration(hours: 25));
    expect(offer('Meals'), findsNothing);
    expect(await kept(), isEmpty);
  });

  testWidgets('an amount says which unit it was typed for', (tester) async {
    await start(tester);
    await tap(tester, find.text('Coffee'));
    await tester.enterText(field('Amount'), '3');
    await leave(tester);
    await close(tester);
    final coffee = (await repo.trackers()).singleWhere(
      (t) => t.name == 'Coffee',
    );
    await repo.updateTracker(
      coffee,
      const TrackerDraft(name: 'Coffee', type: TrackerType.amount, unit: 'ml'),
    );
    await comeBack(tester);
    await open(tester);
    await tap(tester, offer('Coffee'));
    expect(shown(tester, 'Amount'), '3');
    expect(
      find.text('You typed this when the unit was cup. Now it is ml.'),
      findsOneWidget,
    );
  });

  testWidgets('changes to an entry come back', (tester) async {
    await start(tester);
    final (e, _) = await repo.addEntry(
      (await repo.trackers()).first,
      at: Moment.fromLocal(now),
      number: 250,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('Water, 250 ml'));
    await tester.enterText(field('Note'), 'cold');
    await closedByAndroid(tester);
    await tap(tester, offer('Water'));
    expect(shown(tester, 'Note'), 'cold');
    await tap(tester, button('Save'));
    final saved = (await repo.entriesOn(today)).single;
    expect(
      (saved.id, saved.number, saved.note, saved.at),
      (e.id, 250, 'cold', e.at),
    );
  });

  group('one whose tracker you deleted', () {
    /// Leaves a meal unfinished, and deletes Meals from the Trackers tab.
    Future<Tracker> deleted(WidgetTester tester, {required bool used}) async {
      await start(tester);
      final meals = (await repo.trackers()).singleWhere(
        (t) => t.name == 'Meals',
      );
      if (used) {
        await repo.addEntry(
          meals,
          at: Moment.fromPhoneWall(now),
          words: 'Poha',
        );
        await tester.pumpAndSettle();
      }
      await tester.pumpAndSettle();
      await go(tester, '/log/${meals.id}');
      await tester.enterText(field('What was it?'), 'Dosa');
      await closedByAndroid(tester);
      expect(offer('Meals'), findsOneWidget);
      await go(tester, '/tracker/${meals.id}');
      await tap(tester, find.text('Delete tracker'));
      await tap(tester, find.text('Today'));
      return meals;
    }

    for (final used in [true, false]) {
      testWidgets('is offered again only when it is back, '
          '${used ? 'with' : 'without'} entries', (tester) async {
        await deleted(tester, used: used);
        expect(offer('Meals'), findsNothing);
        await tap(tester, find.text('Undo'));
        await tap(tester, offer('Meals'));
        expect(shown(tester, 'What was it?'), 'Dosa');
      });
    }

    testWidgets('fills in no form, and is not lost by opening one', (
      tester,
    ) async {
      final meals = await deleted(tester, used: true);
      Future<void> openAndLeave() async {
        await go(tester, '/log/${meals.id}');
        expect(shown(tester, 'What was it?'), isEmpty);
        expect(find.text('Start over'), findsNothing);
      }

      await openAndLeave();
      // Something else typed there, and the app left with it.
      await tester.enterText(field('What was it?'), 'Idli');
      await leave(tester);
      await comeBack(tester);
      expect(shown(tester, 'What was it?'), 'Idli');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Leave'));

      await repo.bringBackTracker(await repo.tracker(meals.id) as Tracker);
      await tester.pumpAndSettle();
      await tap(tester, offer('Meals'));
      expect(shown(tester, 'What was it?'), 'Dosa');
    });

    testWidgets('is gone after its day all the same', (tester) async {
      final meals = await deleted(tester, used: true);
      await closedByAndroid(tester, after: const Duration(hours: 23));
      expect(await kept(), isEmpty);
      await repo.bringBackTracker(await repo.tracker(meals.id) as Tracker);
      await tester.pumpAndSettle();
      expect(offer('Meals'), findsNothing);
    });

    testWidgets('leaves changes to one of its entries', (tester) async {
      await start(tester);
      final meals = (await repo.trackers()).singleWhere(
        (t) => t.name == 'Meals',
      );
      final (e, _) = await repo.addEntry(
        meals,
        at: Moment.fromPhoneWall(now),
        words: 'Poha',
      );
      await go(tester, '/entry/${e.id}');
      await tester.enterText(field('What was it?'), 'Dosa');
      await closedByAndroid(tester);
      await repo.deleteTracker(meals);
      await tester.pumpAndSettle();
      await tap(tester, offer('Meals'));
      expect(shown(tester, 'What was it?'), 'Dosa');
    });
  });

  testWidgets('one whose tracker has gone opens nothing broken', (
    tester,
  ) async {
    await start(tester);
    await tap(tester, find.text('Meals'));
    await tester.enterText(field('What was it?'), 'Dosa');
    await leave(tester);
    await close(tester);
    final meals = (await repo.trackers()).singleWhere((t) => t.name == 'Meals');
    await repo.deleteTracker(meals);
    await comeBack(tester);
    await open(tester);
    expect(offer('Meals'), findsNothing);
    await go(tester, '/log/${meals.id}');
    expect(find.text('This entry is no longer here.'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(offer('Meals'), findsNothing);
  });

  testWidgets('a new medicine comes back', (tester) async {
    await start(tester);
    await go(tester, '/medicine');
    await tester.enterText(field('Name'), 'Iron');
    await tester.enterText(field('Dose'), '1 tablet');
    await tap(tester, find.text('Add a time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.widgetWithText(FilterChip, 'Sun'));
    await tap(tester, find.byType(Switch));
    await closedByAndroid(tester);
    await tap(tester, offer('Iron'));
    await tap(tester, button('Save medicine'));
    final store = MedicineStore(repo.db, now: () => now);
    final m = (await store.medicines()).single;
    expect((m.name, m.dose, m.remind), ('Iron', '1 tablet', false));
    final s = (await store.schedules()).single;
    expect(
      (s.times.single, '${s.weekdays}'),
      (ClockTime(13, 0), '{1, 2, 3, 4, 5, 6}'),
    );
    expect(offer('Iron'), findsNothing);
  });

  testWidgets('every way to take a medicine comes back', (tester) async {
    await start(tester);
    final store = MedicineStore(repo.db, now: () => now);
    await go(tester, '/medicine');
    await tester.enterText(field('Name'), 'Iron');
    await tester.enterText(field('Dose'), '1 tablet');
    await tap(tester, find.text('Add a time'));
    await tap(tester, find.text('OK'));
    // The clock opens on this hour, which has just passed.
    await tap(tester, find.textContaining('I already took the'));
    await tap(tester, find.text('Every other day'));
    await tap(tester, find.text('From today'));
    await tap(tester, find.text('Add a last day'));
    await tap(tester, find.text('OK'));
    final last = today.addDays(6);
    await closedByAndroid(tester);
    await tap(tester, offer('Iron'));
    await tap(tester, button('Save medicine'));
    final m = (await store.medicines()).single;
    final taken = (await store.doses(today, today)).single;
    expect((taken.medicineId, '${taken.due}'), (m.id, '13:00'));
    final rule = (await store.schedules()).singleWhere(
      (s) => s.lastDay == last,
    );
    expect((rule.everyDays, rule.countFrom), (2, today));

    await go(tester, '/medicine');
    await tester.enterText(field('Name'), 'Paracetamol');
    await tester.enterText(field('Dose'), '500 mg');
    await tap(tester, find.text('Only when needed'));
    await closedByAndroid(tester);
    await tap(tester, offer('Paracetamol'));
    expect(find.text('Add a time'), findsNothing);
    await tap(tester, find.text('Start over'));
    expect(shown(tester, 'Name'), '');
    expect(find.text('Add a time'), findsOneWidget);
    expect(find.text('Every other day'), findsOneWidget);
  });

  testWidgets('one whose medicine has gone says so, once', (tester) async {
    await start(tester);
    final store = MedicineStore(repo.db, now: () => now);
    final (m, _) = await store.create(
      const MedicineDraft(name: 'Iron', dose: '1', times: [ClockTime(9, 0)]),
    );
    await go(tester, '/medicine/${m.id}');
    await tester.enterText(field('Dose'), '2');
    await leave(tester);
    await close(tester);
    await store.delete(m);
    await comeBack(tester);
    await open(tester);
    await tap(tester, offer('Iron'));
    expect(find.text('This medicine is no longer here.'), findsOneWidget);
    expect(offer('Iron'), findsNothing);
    expect(await kept(), isEmpty);
  });

  testWidgets('changes to a medicine come back, and starting over shows what '
      'is saved', (tester) async {
    await start(tester);
    final store = MedicineStore(repo.db, now: () => now);
    final (m, _) = await store.create(
      MedicineDraft(
        name: 'Iron',
        dose: '1 tablet',
        times: [ClockTime(8, 0)],
        weekdays: MedicineDraft.everyDay,
        remind: false,
      ),
    );
    await go(tester, '/medicine/${m.id}');
    await tester.enterText(field('Dose'), '2 tablets');
    await closedByAndroid(tester);
    await tap(tester, offer('Iron'));
    expect(shown(tester, 'Dose'), '2 tablets');
    await tap(tester, find.text('Start over'));
    expect(shown(tester, 'Dose'), '1 tablet');
  });

  test(
    'is never in a backup, and one that can’t be read is no draft',
    () async {
      final repo = memoryRepo();
      addTearDown(repo.db.close);
      final store = DraftStore(repo.db);
      await store.keep((path: '/log/x', title: 'Meals', fields: {'a': 'Dosa'}));
      final service = BackupService(repo, cost: quick);
      final file = await service.export(
        'long enough',
        at: DateTime(2026, 12, 26),
      );
      final contents = await service.open(file, 'long enough');
      expect('${contents.preferences}', isNot(contains('Dosa')));
      await repo.db.customUpdate(
        "UPDATE settings SET value = 'x' WHERE key LIKE 'draft %'",
      );
      expect(await store.watch().first, isEmpty);
      expect(await store.take('/log/x'), isNull);
    },
  );
}
