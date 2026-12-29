import 'package:everybit/app.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/day_hero.dart';
import 'package:everybit/ui/medicines_screen.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tracker_icon.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_phone.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

void main() {
  late Repository repo;
  late MedicineStore store;
  late FakePhone phone;
  var now = DateTime(2026, 12, 26, 15, 40);
  final today = LocalDay(2026, 12, 26);

  setUpAll(loadFont);

  Future<Medicine> add(
    String name,
    List<String> times, {
    DateTime? on,
    bool remind = true,
  }) async {
    final then = now;
    now = on ?? DateTime(2026, 12, 20, 5);
    final (m, _) = await store.create(
      MedicineDraft(
        name: name,
        dose: '1 tablet',
        times: [for (final t in times) ClockTime.parse(t)],
        remind: remind,
      ),
    );
    now = then;
    return m;
  }

  Future<void> start(
    WidgetTester tester, {
    Future<void> Function()? before,
    Size size = const Size(360, 780),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size * 3;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    now = DateTime(2026, 12, 26, 15, 40);
    repo = widgetRepo(now: () => now);
    store = MedicineStore(repo.db, now: () => now);
    phone = FakePhone(() => Moment.fromLocal(now).wall);
    await before?.call();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          nowProvider.overrideWithValue(() => now),
          remindersProvider.overrideWithValue(phone),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The way in from Today.
  final onToday = find.descendant(
    of: find.byType(MedicinesTile),
    matching: find.byType(TrackerIcon),
  );

  Future<void> tap(WidgetTester tester, Finder f) async {
    // A message about the last thing may cover the end of the list.
    if (find
        .descendant(of: find.byType(SnackBar), matching: f)
        .evaluate()
        .isEmpty) {
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
          .clearSnackBars();
      await tester.pumpAndSettle();
    }
    if (f.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        f,
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
    }
    await Scrollable.ensureVisible(tester.element(f), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  /// Types a time into the picker that is open.
  Future<void> pickTime(WidgetTester tester, String hour, String minute) async {
    await tap(tester, find.byIcon(Icons.keyboard_outlined));
    final inputs = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(inputs.first, hour);
    await tester.enterText(inputs.last, minute);
    await tap(tester, find.text('OK'));
  }

  void comeBack(WidgetTester tester) {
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
  }

  testWidgets('a first medicine, from Trackers to its reminder', (
    tester,
  ) async {
    await start(tester);
    phone.allowed = false;
    expect(onToday, findsNothing);
    await tap(tester, find.text('Trackers'));
    await tap(tester, find.text('Medicines'));
    expect(find.text('Keep track of your medicines'), findsOneWidget);
    expect(
      find.text(
        'Everybit keeps a record and reminds you. It never suggests a dose.',
      ),
      findsOneWidget,
    );
    await tap(tester, button('Add a medicine'));
    await tester.enterText(field('Name'), 'Iron');
    await tester.enterText(field('Dose'), '1 tablet');
    await tap(tester, button('Save medicine'));
    expect(find.text('Add at least one time.'), findsOneWidget);
    // A failed save is no reason to ask for anything.
    expect(phone.asked, 0);
    await tap(tester, find.text('Add a time'));
    await pickTime(tester, '21', '00');
    await tap(tester, find.text('Add a time'));
    await pickTime(tester, '01', '30');
    expect(find.textContaining('counts towards the evening before'), findsOne);
    await tap(tester, button('Save medicine'));

    expect(phone.asked, 1);
    expect(find.text('Iron added'), findsOneWidget);
    expect(find.text('0 of 2 taken today'), findsOneWidget);
    expect(find.text('1 tablet, 21:00'), findsOneWidget);
    expect(find.text('Reminder is on'), findsNWidgets(2));
    expect(find.text('No doses were due yet'), findsOneWidget);
    expect(phone.alarms.values.map((a) => a.reminder.due).toSet(), {
      const ClockTime(21, 0),
      const ClockTime(1, 30),
    });

    await tap(tester, find.text('Undo'));
    expect(find.text('Keep track of your medicines'), findsOneWidget);
    expect(phone.alarms, isEmpty);
  });

  testWidgets('a refusal is shown, and asked about only once', (tester) async {
    await start(tester);
    phone
      ..allowed = false
      ..saysYes = false;
    Future<void> make(String name) async {
      await tap(tester, button('Add a medicine'));
      await tester.enterText(field('Name'), name);
      await tester.enterText(field('Dose'), '1 tablet');
      await tap(tester, find.text('Add a time'));
      await pickTime(tester, '21', '00');
    }

    await tap(tester, find.text('Trackers'));
    await tap(tester, find.text('Medicines'));
    await make('Quiet');
    await tap(tester, find.text('Remind me'));
    await tap(tester, button('Save medicine'));
    expect(phone.asked, 0);
    expect(find.text('Your phone blocks reminders'), findsNothing);
    await make('Iron');
    await tap(tester, button('Save medicine'));
    expect(phone.asked, 1);
    expect(find.text('Your phone blocks reminders'), findsOneWidget);
    expect(find.text('Your phone blocks the reminder'), findsOneWidget);
    await tap(tester, find.text('Open settings'));
    expect(phone.settings, 1);
    // Allowed there. Coming back is enough.
    phone.allowed = true;
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('Your phone blocks reminders'), findsNothing);
    expect(find.text('Reminder is on'), findsOneWidget);
    // Editing one whose reminder was already on asks nothing.
    phone.allowed = false;
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    await tap(tester, button('Save medicine'));
    expect(phone.asked, 1);
  });

  testWidgets('Today says so when the phone blocks reminders, and medicines '
      'alone are worth a backup', (tester) async {
    await start(
      tester,
      before: () async {
        await add('Iron', ['21:00'], on: DateTime(2026, 12, 20, 9));
        phone.allowed = false;
      },
    );
    expect(find.textContaining('Your phone blocks reminders'), findsOneWidget);
    expect(find.text('Time to back up'), findsNothing);
    phone.allowed = true;
    now = now.add(const Duration(days: 2));
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Your phone blocks reminders'), findsNothing);
    expect(find.text('Time to back up'), findsOneWidget);
  });

  testWidgets('late or failing reminders are not kept quiet about', (
    tester,
  ) async {
    await start(tester, before: () => add('Iron', ['21:00']));
    await tap(tester, onToday);
    expect(find.text('Reminders may come late'), findsNothing);
    phone.exact = false;
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('Reminders may come late'), findsOneWidget);
    expect(
      readReminder(phone.alarms.values.first.payload, id: 1).exact,
      isFalse,
    );
    await tap(tester, find.text('Open settings'));
    expect(phone.exactSettings, 1);

    phone.broken = true;
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('Reminders could not be set'), findsOneWidget);
    phone
      ..broken = false
      ..exact = true;
    await tap(tester, find.text('Try again'));
    expect(find.text('Reminders could not be set'), findsNothing);
  });

  testWidgets('taken and skipped, from Today, with Undo', (tester) async {
    late Medicine vitamin;
    await start(
      tester,
      before: () async {
        vitamin = await add('Vitamin D', ['09:00']);
        await add('Iron', ['21:00'], remind: false);
      },
    );
    expect(find.text('0 of 2 taken today'), findsOneWidget);
    await tap(tester, onToday);
    expect(find.text('Not marked yet'), findsOneWidget);
    expect(find.text('No reminder'), findsOneWidget);
    expect(find.text('0 of 13 doses taken'), findsOneWidget);
    expect(find.text('13 not marked'), findsOneWidget);

    await tap(tester, button('Taken').first);
    expect(find.text('Vitamin D taken at 15:40'), findsOneWidget);
    expect(find.text('Taken at 15:40'), findsOneWidget);
    expect(find.text('1 of 2 taken today'), findsOneWidget);
    expect(find.text('1 of 13 doses taken'), findsOneWidget);
    expect(find.text('7%'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(find.text('0 of 2 taken today'), findsOneWidget);

    await tap(tester, find.text('Skip').last);
    expect(find.text('Iron skipped'), findsOneWidget);
    expect(find.text('Skipped'), findsOneWidget);
    expect(find.text('1 skipped, 13 not marked'), findsOneWidget);

    await store.answer(
      vitamin.id,
      today,
      const ClockTime(9, 0),
      DoseStatus.taken,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('1 of 2 taken today'), findsOneWidget);
  });

  testWidgets('a dose that is due can be marked on Today itself', (
    tester,
  ) async {
    final taken = find.descendant(
      of: find.byType(MedicinesTile),
      matching: find.widgetWithText(FilledButton, 'Taken'),
    );
    await start(
      tester,
      before: () async {
        await add('Vitamin D', ['09:00']);
        await add('Iron', ['17:00', '21:00']);
      },
    );
    expect(find.text('Vitamin D was due at 09:00'), findsOneWidget);
    // Before the button had a chance to go away.
    await tester.tap(taken);
    await tester.tap(taken);
    await tester.pumpAndSettle();
    expect(
      find.text('Vitamin D, due at 09:00, taken at 15:40'),
      findsOneWidget,
    );
    expect(find.text('1 of 3 taken today'), findsOneWidget);
    // The next one is more than an hour away.
    expect(find.text('Next is Iron at 17:00'), findsOneWidget);
    expect(taken, findsNothing);
    await tap(tester, find.text('Undo'));
    expect(find.text('0 of 3 taken today'), findsOneWidget);
  });

  testWidgets('an older day has no button on Today, as a tap can’t mean now', (
    tester,
  ) async {
    final buttons = find.descendant(
      of: find.byType(MedicinesTile),
      matching: find.byType(FilledButton),
    );
    await start(tester, before: () => add('Iron', ['09:00']));
    expect(buttons, findsOneWidget);
    await tester.tap(find.byTooltip('Previous day'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 taken'), findsOneWidget);
    expect(buttons, findsNothing);
  });

  testWidgets('the arc on Today shows the next dose and says when it is', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final dose = find.descendant(
      of: find.byType(DayHero),
      matching: find.byIcon(Glyph.pill.icon),
    );
    final said = find.bySemanticsLabel(RegExp(r'Next dose at 21:00$'));
    late Medicine iron;
    await start(
      tester,
      before: () async => iron = await add('Iron', ['21:00']),
    );
    expect(dose, findsOneWidget);
    expect(said, findsOneWidget);
    await store.answer(
      iron.id,
      today,
      const ClockTime(21, 0),
      DoseStatus.skipped,
    );
    await tester.pumpAndSettle();
    expect(dose, findsNothing);
    expect(said, findsNothing);
    semantics.dispose();
  });

  testWidgets('with two doses open, Today never guesses which one you took', (
    tester,
  ) async {
    final buttons = find.descendant(
      of: find.byType(MedicinesTile),
      matching: find.byType(FilledButton),
    );
    await start(tester, before: () => add('Iron', ['08:00', '16:30']));
    // One is late and the other due within the hour.
    expect(find.text('Iron was due at 08:00'), findsOneWidget);
    expect(buttons, findsNothing);
    now = DateTime(2026, 12, 26, 16, 32);
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('2 doses not marked yet'), findsOneWidget);
    expect(buttons, findsNothing);
    // Medicines shows both, each with its own button.
    await tap(tester, onToday);
    expect(button('Taken'), findsNWidgets(2));
  });

  testWidgets('an answer can get another time, change and be cleared', (
    tester,
  ) async {
    await start(tester, before: () => add('Iron', ['09:00']));
    await tap(tester, onToday);
    await tap(tester, button('Taken'));
    await tap(tester, find.text('Change'));
    await tap(tester, find.text('Change the time'));
    await tap(tester, find.byTooltip('Change the time'));
    await pickTime(tester, '16', '30');
    expect(find.text('That time hasn’t happened yet.'), findsOneWidget);
    expect(tester.widget<FilledButton>(button('Save')).onPressed, null);
    await tap(tester, find.byTooltip('Change the time'));
    await pickTime(tester, '09', '04');
    await tap(tester, button('Save'));
    expect(find.text('Taken at 09:04'), findsOneWidget);
    await tap(tester, find.text('Change'));
    await tap(tester, find.text('Mark as skipped'));
    expect(find.text('Skipped'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(find.text('Taken at 09:04'), findsOneWidget);
    await tap(tester, find.text('Change'));
    await tap(tester, find.text('Clear the mark'));
    expect(find.text('Not marked yet'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(find.text('Taken at 09:04'), findsOneWidget);
  });

  testWidgets('an earlier day asks when, as a tap there is not “now”', (
    tester,
  ) async {
    await start(tester, before: () => add('Iron', ['21:00']));
    await tap(tester, onToday);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('Next day'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      null,
    );
    await tap(tester, find.byTooltip('Previous day'));
    expect(find.text('Yesterday, Fri 25 Dec'), findsOneWidget);
    expect(find.text('0 of 1 taken'), findsOneWidget);
    expect(find.text('Not marked'), findsOneWidget);
    await tap(tester, button('Taken'));
    expect(find.text('When did you take it?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(find.text('Not marked'), findsOneWidget);
    await tap(tester, button('Taken'));
    await tap(tester, button('Save'));
    expect(find.text('Taken at 21:00'), findsOneWidget);
    final d = (await store.doses(today.addDays(-1), today)).single;
    expect(d.at.toLocal(), DateTime(2026, 12, 25, 21));
    await tap(tester, find.text('Back to today'));
    expect(find.text('0 of 1 taken today'), findsOneWidget);
  });

  testWidgets('stopping, and new times that wait for tomorrow', (tester) async {
    await start(tester, before: () => add('Iron', ['09:00', '21:00']));
    await tap(tester, onToday);
    await tap(tester, button('Taken').first);
    expect(find.text('1 tablet, every day at 09:00 and 21:00'), findsOne);
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    await tap(tester, find.text('09:00'));
    await pickTime(tester, '10', '15');
    await tap(tester, find.text('Stop this medicine'));
    expect(find.text('Save or cancel your changes first.'), findsOneWidget);
    for (final day in ['Sat', 'Sun']) {
      await tap(tester, find.text(day));
    }
    await tap(tester, button('Save medicine'));
    expect(
      find.text(
        'Iron saved. Today’s doses stay as they are, and the change starts '
        'tomorrow.',
      ),
      findsOneWidget,
    );
    expect(find.text('Taken at 15:40'), findsOneWidget);
    expect(find.text('1 tablet, 21:00'), findsOneWidget);
    expect(
      find.textContaining('Monday to Friday at 10:15 and 21:00'),
      findsOne,
    );

    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    await tap(tester, find.text('Stop this medicine'));
    expect(find.text('Iron stopped. Its history is kept.'), findsOneWidget);
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.text('1 of 1 taken today'), findsOneWidget);
    expect(phone.alarms, isEmpty);
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    await tap(tester, find.text('Start again'));
    expect(
      find.text(
        'Iron started again, from tomorrow. Today’s doses stay as they are.',
      ),
      findsOneWidget,
    );
    expect(find.text('Taken at 15:40'), findsOneWidget);
    expect(phone.alarms, isNotEmpty);
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    await tap(tester, find.text('Stop this medicine'));
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
  });

  testWidgets('a new dose, with earlier days as they were', (tester) async {
    await start(tester, before: () => add('Iron', ['09:00', '21:00']));
    await tap(tester, onToday);
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    expect(find.text('Earlier days keep the dose they had.'), findsOneWidget);
    await tester.enterText(field('Dose'), '2 tablets');
    await tap(tester, button('Save medicine'));
    // The one at 09:00 is due already, and gets the new dose too.
    expect(
      find.text('Iron saved. The new dose counts for all of today.'),
      findsOneWidget,
    );
    expect(find.text('2 tablets, 09:00'), findsOneWidget);
    expect(find.text('2 tablets, 21:00'), findsOneWidget);
    await tap(tester, find.byTooltip('Previous day'));
    expect(find.text('1 tablet, 09:00'), findsOneWidget);
    expect(find.text('1 tablet, 21:00'), findsOneWidget);
  });

  testWidgets('Back asks before typed text is lost', (tester) async {
    await start(tester, before: () => add('Iron', ['09:00']));
    await tap(tester, onToday);
    await tap(tester, find.widgetWithText(ListTile, 'Iron'));
    await tester.enterText(field('Name'), 'Iron plus');
    await tap(tester, find.text('Cancel'));
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tap(tester, find.text('Stay'));
    expect(find.text('Iron plus'), findsOneWidget);
  });

  Future<void> openMedicines(WidgetTester tester) async {
    await tap(tester, find.text('Trackers'));
    await tap(tester, find.text('Medicines'));
  }

  Future<void> edit(WidgetTester tester, String name) =>
      tap(tester, find.widgetWithText(ListTile, name));

  /// Fills in a new medicine, without saving it.
  Future<void> fillIn(
    WidgetTester tester,
    String name, {
    String dose = '1 tablet',
    String? hour,
  }) async {
    await tap(tester, button('Add a medicine'));
    await tester.enterText(field('Name'), name);
    await tester.enterText(field('Dose'), dose);
    if (hour == null) return;
    await tap(tester, find.text('Add a time'));
    await pickTime(tester, hour, '00');
  }

  group('a medicine for when needed', () {
    testWidgets('is added without a time, and logged with one tap', (
      tester,
    ) async {
      await start(tester);
      await openMedicines(tester);
      await fillIn(tester, 'Paracetamol', dose: '500 mg');
      await tap(tester, find.text('Only when needed'));
      expect(find.text('Remind me'), findsNothing);
      expect(find.text('Add a last day'), findsNothing);
      await tap(tester, button('Save medicine'));
      expect(phone.asked, 0);
      expect(find.text('Paracetamol added'), findsOneWidget);
      expect(find.text('500 mg, when needed'), findsOneWidget);
      expect(find.text('None logged yet'), findsOneWidget);
      expect(find.text('Nothing due today'), findsOneWidget);

      // A shaky double tap is one dose.
      await tester.ensureVisible(button('Log one now'));
      await tester.tap(button('Log one now'));
      await tester.tap(button('Log one now'));
      await tester.pumpAndSettle();
      expect(await store.doses(today, today), hasLength(1));
      expect(find.text('Paracetamol taken at 15:40'), findsOneWidget);
      expect(find.text('Taken at 15:40'), findsOneWidget);
      expect(find.text('Last taken today at 15:40'), findsOneWidget);
      // It was never due.
      expect(find.text('Nothing due today'), findsOneWidget);
      expect(find.text('No doses were due yet'), findsOneWidget);

      // A second one in the same minute is asked about.
      now = now.add(const Duration(seconds: 5));
      await tap(tester, button('Log one now'));
      expect(find.text('You already logged one at 15:40.'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      expect(await store.doses(today, today), hasLength(1));
      now = now.add(const Duration(seconds: 5));
      await tap(tester, button('Log one now'));
      await tap(tester, button('Log another'));
      expect(find.text('Taken at 15:40'), findsNWidgets(2));
      await tap(tester, find.text('Undo'));
      expect(await store.doses(today, today), hasLength(1));
      expect(phone.alarms, isEmpty);
    });

    testWidgets('at another time, corrected, removed and undone', (
      tester,
    ) async {
      await start(
        tester,
        before: () async => store.create(
          const MedicineDraft(
            name: 'Paracetamol',
            dose: '500 mg',
            times: [],
            whenNeeded: true,
          ),
        ),
      );
      await tap(tester, onToday);
      await tap(tester, find.text('Another time'));
      await tap(tester, find.byTooltip('Change the time'));
      await pickTime(tester, '09', '15');
      await tap(tester, button('Save'));
      expect(find.text('Taken at 09:15'), findsOneWidget);
      await tap(tester, find.text('Change'));
      await tap(tester, find.text('Change the time'));
      await tap(tester, find.byTooltip('Change the time'));
      await pickTime(tester, '10', '30');
      await tap(tester, button('Save'));
      expect(find.text('Taken at 10:30'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      expect(find.text('Taken at 09:15'), findsOneWidget);
      await tap(tester, find.text('Change'));
      await tap(tester, find.text('Remove this dose'));
      expect(find.text('Taken at 09:15'), findsNothing);
      expect(find.text('None logged yet'), findsOneWidget);
      await tap(tester, find.text('Undo'));
      expect(find.text('Taken at 09:15'), findsOneWidget);

      // The day before, from before it was in here.
      await tap(tester, find.byTooltip('Previous day'));
      expect(find.text('Log one now'), findsNothing);
      await tap(tester, find.text('Log one'));
      await tap(tester, button('Save'));
      expect(find.text('Taken at 15:40'), findsOneWidget);
      expect(find.text('Nothing was due'), findsOneWidget);
    });
  });

  testWidgets('a course and every other day are chosen in the form', (
    tester,
  ) async {
    await start(tester);
    await openMedicines(tester);
    await fillIn(tester, 'Amoxicillin', hour: '18');
    await tap(tester, find.text('Every other day'));
    expect(
      find.text('That is Sat 26 Dec, Mon 28 Dec, Wed 30 Dec and so on.'),
      findsOneWidget,
    );
    await tap(tester, find.text('From tomorrow'));
    expect(
      find.text('That is Sun 27 Dec, Tue 29 Dec, Thu 31 Dec and so on.'),
      findsOneWidget,
    );
    await tap(tester, find.text('Add a last day'));
    // It opens on a day of next month.
    await tap(tester, find.byTooltip('Previous month'));
    await tap(tester, find.text('31'));
    await tap(tester, find.text('OK'));
    expect(find.text('Last day Thu 31 Dec'), findsOneWidget);
    expect(find.text('That makes 3 doses in all.'), findsOneWidget);
    await tap(tester, button('Save medicine'));
    expect(
      find.text('Amoxicillin added. It starts tomorrow at 18:00.'),
      findsOneWidget,
    );
    expect(
      find.text(
        '1 tablet, every other day at 18:00, next tomorrow, until Thu 31 Dec',
      ),
      findsOneWidget,
    );
    expect(phone.alarms, hasLength(3));

    // A new time leaves the days and the last day as they are.
    await edit(tester, 'Amoxicillin');
    await tap(tester, find.text('18:00'));
    await pickTime(tester, '19', '00');
    await tap(tester, button('Save medicine'));
    expect(
      find.text(
        '1 tablet, every other day at 19:00, next tomorrow, until Thu 31 Dec',
      ),
      findsOneWidget,
    );

    now = DateTime(2027, 1, 1, 9);
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('Finished'), findsOneWidget);
    expect(find.text('Stopped'), findsNothing);
    expect(phone.alarms, isEmpty);
    await edit(tester, 'Amoxicillin');
    expect(find.text('Stop this medicine'), findsNothing);
    await tap(tester, find.text('Start again'));
    expect(find.text('Finished'), findsNothing);
    expect(find.textContaining('until'), findsNothing);
    expect(phone.alarms, isNotEmpty);
  });

  testWidgets('a dose that was mistyped is put right, if you say so', (
    tester,
  ) async {
    await start(tester, before: () => add('Prednisolone', ['09:00']));
    await tap(tester, onToday);
    await tap(tester, button('Taken'));
    await edit(tester, 'Prednisolone');
    await tester.enterText(field('Dose'), '5 mg');
    await tap(tester, button('Save medicine'));
    expect(find.text('Was 1 tablet wrong from the start?'), findsOneWidget);
    expect(
      find.text('You marked a dose while it said 1 tablet.'),
      findsOneWidget,
    );
    // Cancel goes back to the form, with nothing saved.
    await tap(tester, find.widgetWithText(TextButton, 'Cancel').last);
    expect(find.text('5 mg'), findsOneWidget);
    expect((await store.medicines()).single.dose, '1 tablet');

    await tap(tester, button('Save medicine'));
    await tap(tester, find.text('Yes, it was always 5 mg'));
    expect(
      find.text('Prednisolone saved. Earlier days now say 5 mg too.'),
      findsOneWidget,
    );
    expect(find.text('5 mg, 09:00'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(find.text('1 tablet, 09:00'), findsOneWidget);

    await edit(tester, 'Prednisolone');
    await tester.enterText(field('Dose'), '5 mg');
    await tap(tester, button('Save medicine'));
    await tap(tester, find.text('No, it changes now'));
    expect(find.text('1 tablet, 09:00'), findsOneWidget);
    expect(find.textContaining('the change starts tomorrow'), findsOneWidget);
  });

  testWidgets('a change to a stopped medicine says nothing about today', (
    tester,
  ) async {
    await start(tester, before: () => add('Iron', ['09:00', '21:00']));
    await tap(tester, onToday);
    await edit(tester, 'Iron');
    await tap(tester, find.text('Stop this medicine'));
    await edit(tester, 'Iron');
    await tester.enterText(field('Dose'), '3 tablets');
    await tap(tester, button('Save medicine'));
    expect(
      find.text('Iron saved. It counts when you start it again.'),
      findsOneWidget,
    );
    expect(find.text('1 tablet, 09:00'), findsOneWidget);
  });

  testWidgets('one added by mistake can be deleted, until you mark a dose', (
    tester,
  ) async {
    await start(tester, before: () => add('Vitmain D', ['09:00', '21:00']));
    await tap(tester, onToday);
    expect(find.text('0 of 13 doses taken'), findsOneWidget);
    await edit(tester, 'Vitmain D');
    await tap(tester, find.text('Delete'));
    expect(find.text('Keep track of your medicines'), findsOneWidget);
    expect(phone.alarms, isEmpty);
    await tap(tester, find.text('Undo'));
    expect(find.text('0 of 13 doses taken'), findsOneWidget);
    expect(phone.alarms, isNotEmpty);
    await tap(tester, button('Taken').first);
    await edit(tester, 'Vitmain D');
    expect(find.text('Delete'), findsNothing);
    expect(find.textContaining('can only be stopped'), findsOneWidget);
  });

  testWidgets('one for the morning, added later in the day, says when it '
      'starts', (tester) async {
    await start(tester);
    await openMedicines(tester);
    await fillIn(tester, 'Vitamin D', hour: '08');
    await tap(tester, button('Save medicine'));
    expect(
      find.text('Vitamin D added. It starts tomorrow at 08:00.'),
      findsOneWidget,
    );
    expect(
      find.text('1 tablet, every day at 08:00, from tomorrow'),
      findsOneWidget,
    );
    await tap(tester, find.text('Undo'));
    expect(await store.medicines(), isEmpty);

    // Taken before it was added.
    await fillIn(tester, 'Vitamin D', hour: '08');
    await tap(tester, find.text('I already took the 08:00 dose today'));
    await tap(tester, button('Save medicine'));
    expect(
      find.text('Vitamin D added. The next one is tomorrow at 08:00.'),
      findsOneWidget,
    );
    expect(find.text('1 of 1 taken today'), findsOneWidget);
    expect(find.text('Taken at 08:00'), findsOneWidget);
    await tap(tester, find.text('Undo'));
    expect(await store.medicines(), isEmpty);
  });

  testWidgets('what is wrong stays at its field', (tester) async {
    await start(tester);
    await openMedicines(tester);
    await tap(tester, button('Add a medicine'));
    Future<void> wrong(String message) async {
      await tap(tester, button('Save medicine'));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text(message), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    }

    await wrong('Give the medicine a name.');
    await tester.enterText(field('Name'), 'Iron');
    await tester.pumpAndSettle();
    expect(find.text('Give the medicine a name.'), findsNothing);
    await wrong('Write how much you take, such as 1 tablet.');
    await tester.enterText(field('Dose'), '1 tablet');
    await wrong('Add at least one time.');
    await tap(tester, find.text('Add a time'));
    await pickTime(tester, '08', '00');
    expect(find.text('Add at least one time.'), findsNothing);
    await tap(tester, find.text('Add a last day'));
    // It opens on a day of next month.
    await tap(tester, find.byTooltip('Previous month'));
    await tap(tester, find.text('26'));
    await tap(tester, find.text('OK'));
    await wrong('No dose comes before the end of that day.');
    await tap(tester, find.byTooltip('Remove the last day'));
    for (final d in shortDays) {
      await tap(tester, find.widgetWithText(FilterChip, d));
    }
    await wrong('Choose at least one day.');
    expect(await store.medicines(), isEmpty);
  });

  testWidgets('the keyboard stays away once you pick a time', (tester) async {
    await start(tester);
    await openMedicines(tester);
    await tap(tester, button('Add a medicine'));
    await tester.enterText(field('Name'), 'Iron');
    // Closed with the phone's own button. The field still has the cursor.
    tester.testTextInput.hide();
    await tap(tester, find.text('Add a time'));
    await tap(tester, find.text('OK'));
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('the form says that a new name is for earlier days too', (
    tester,
  ) async {
    const line =
        'A new name shows on earlier days too. For another medicine, add a '
        'new one.';
    await start(tester, before: () => add('Iron', ['09:00']));
    await tap(tester, onToday);
    await edit(tester, 'Iron');
    expect(find.text(line), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    await tap(tester, button('Add a medicine'));
    expect(find.text(line), findsNothing);
  });

  testWidgets('a tapped reminder opens Medicines on today', (tester) async {
    await start(tester, before: () => add('Iron', ['09:00']));
    await tap(tester, onToday);
    await tap(tester, find.byTooltip('Previous day'));
    phone.tapped.add(null);
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 taken today'), findsOneWidget);
    await tap(tester, find.byTooltip('Back'));
    // It was already open, so there was only one to go back from.
    expect(find.text('things logged today'), findsOneWidget);
    phone.tapped.add(null);
    await tester.pumpAndSettle();
    expect(button('Add a medicine'), findsOneWidget);
  });

  testWidgets('a reminder shows today, and loses nothing half typed', (
    tester,
  ) async {
    await start(tester, before: () => add('Iron', ['09:00']));
    await tap(tester, onToday);
    // Any other day is in the calendar.
    await tap(tester, find.text('Today, Sat 26 Dec'));
    await tap(tester, find.text('21'));
    await tap(tester, find.text('OK'));
    expect(find.text('Mon 21 Dec'), findsOneWidget);
    await tap(tester, find.text('Mon 21 Dec'));
    phone.tapped.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('0 of 1 taken today'), findsOneWidget);

    await tap(tester, button('Add a medicine'));
    await tester.enterText(field('Name'), 'Zinc');
    await tester.pumpAndSettle();
    phone.tapped.add(null);
    await tester.pumpAndSettle();
    expect(find.text('0 of 1 taken today'), findsOneWidget);
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('Zinc'), findsOneWidget);
  });

  testWidgets('a reminder that starts the app opens Medicines', (tester) async {
    await start(
      tester,
      before: () async {
        phone.startedByTap = true;
        await add('Iron', ['09:00']);
      },
    );
    expect(button('Add a medicine'), findsOneWidget);
    await tap(tester, find.byTooltip('Back'));
    expect(find.text('things logged today'), findsOneWidget);
  });

  testWidgets('screens and reminders follow the clock, 04:00 included', (
    tester,
  ) async {
    late Medicine m;
    await start(
      tester,
      before: () async => m = await add('Iron', ['15:41', '21:00']),
    );
    await tap(tester, onToday);
    expect(find.text('Reminder is on'), findsNWidgets(2));
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Not marked yet'), findsOneWidget);
    // Taken early, so tonight's reminder is left out.
    await store.answer(m.id, today, const ClockTime(21, 0), DoseStatus.taken);
    await tester.pumpAndSettle();
    expect(phone.alarms.length, greaterThan(14));

    final night = DateTime(2026, 12, 27, 4, 0, 2);
    final wait = night.difference(now);
    phone.passTo(Moment.fromLocal(night).wall);
    now = night;
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(find.text('Today, Sun 27 Dec'), findsOneWidget);
    expect(find.text('0 of 2 taken today'), findsOneWidget);
    expect(phone.alarms, hasLength(14));
    expect(phone.screen, isEmpty);
  });

  testWidgets('screens and reminders follow a restore', (tester) async {
    await start(tester, before: () => add('Iron', ['09:00', '21:00']));
    await tap(tester, onToday);
    final other = memoryRepo(now: () => now);
    await MedicineStore(other.db, now: () => now).create(
      const MedicineDraft(
        name: 'Zinc',
        dose: '2 drops',
        times: [ClockTime(20, 0)],
      ),
    );
    await tester.runAsync(() async {
      final file = await BackupService(
        other,
        cost: quick,
      ).export('pw', at: now);
      final service = BackupService(repo, cost: quick);
      await service.restore(await service.open(file, 'pw'));
      await other.db.close();
    });
    await tester.pumpAndSettle();
    expect(find.text('Iron'), findsNothing);
    expect(find.text('2 drops, 20:00'), findsOneWidget);
    expect(phone.alarms.values.map((a) => a.name).toSet(), {'Zinc'});
  });

  for (final brightness in Brightness.values) {
    testWidgets('nothing overflows with large text, ${brightness.name}', (
      tester,
    ) async {
      await start(
        tester,
        size: const Size(320, 568),
        textScale: 2,
        brightness: brightness,
        before: () async {
          phone
            ..allowed = false
            ..saysYes = false;
          final m = await add('Vitamin D with calcium, morning', [
            '01:00',
            '09:00',
            '21:00',
          ]);
          await add('Iron', ['22:00']);
          await store.answer(
            m.id,
            today,
            const ClockTime(9, 0),
            DoseStatus.taken,
          );
          await store.answer(
            m.id,
            today,
            const ClockTime(21, 0),
            DoseStatus.skipped,
          );
        },
      );
      Future<void> scroll() async {
        final list = find.byType(Scrollable).hitTestable().first;
        for (var i = 0; i < 12; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pumpAndSettle();
        }
      }

      await tap(tester, onToday);
      await tester.scrollUntilVisible(
        find.text('Taken at 15:40'),
        200,
        scrollable: find.byType(Scrollable).hitTestable().first,
      );
      await tap(tester, find.text('Change').first);
      await tap(tester, find.text('Change the time'));
      await tap(tester, find.text('Cancel'));
      await scroll();
      await tap(tester, find.widgetWithText(ListTile, 'Iron'));
      await scroll();
      expect(find.text('Stop this medicine'), findsOneWidget);
    });

    testWidgets('nor do the ways to take a medicine, ${brightness.name}', (
      tester,
    ) async {
      await start(
        tester,
        size: const Size(320, 568),
        textScale: 2,
        brightness: brightness,
        before: () async {
          final (m, _) = await store.create(
            const MedicineDraft(
              name: 'Paracetamol',
              dose: '500 mg',
              times: [],
              whenNeeded: true,
            ),
          );
          await store.logNeeded(m.id);
          await store.create(
            MedicineDraft(
              name: 'Prednisolone',
              dose: '1 tablet',
              times: const [ClockTime(8, 0), ClockTime(18, 0)],
              everyOther: today,
              lastDay: LocalDay(2027, 1, 9),
              taken: {const ClockTime(8, 0)},
            ),
          );
        },
      );
      await tap(tester, onToday);
      await tap(tester, find.text('Another time'));
      await tap(tester, find.text('Cancel'));
      await tap(tester, button('Log one now'));
      await tap(tester, find.text('Cancel'));
      await edit(tester, 'Paracetamol');
      await tap(tester, find.text('Only when needed'));
      await tap(tester, button('Save medicine'));
      expect(find.text('Add at least one time.'), findsOneWidget);
      await tap(tester, find.text('Cancel'));
      await tap(tester, find.text('Leave'));
      await edit(tester, 'Prednisolone');
      expect(find.text('Last day Sat 9 Jan 2027'), findsOneWidget);
      await tester.enterText(field('Dose'), '5 mg');
      await tap(tester, button('Save medicine'));
      await tap(tester, find.text('Yes, it was always 5 mg'));
      expect(find.textContaining('now say 5 mg too'), findsOneWidget);
    });
  }
}
