import 'package:everybit/app.dart';
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/score.dart';
import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/evening_providers.dart';
import 'package:everybit/ui/medicine_providers.dart';
import 'package:everybit/ui/providers.dart';
import 'package:everybit/ui/tab_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_evening_phone.dart';
import 'fake_phone.dart';
import 'helpers.dart';
import 'widget_helpers.dart';

/// The whole way to a new phone, through the screens on both.
void main() {
  final now = DateTime(2026, 12, 26, 15, 40);
  final files = MemoryFiles();
  late Repository repo;
  late FakePhone phone;
  late FakeEveningPhone evenings;

  Repository fresh() => widgetRepo(now: () => now);

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    phone = FakePhone(() => now);
    evenings = FakeEveningPhone(() => Moment.fromLocal(now).wall);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          backupFilesProvider.overrideWithValue(files),
          backupServiceProvider.overrideWithValue(
            BackupService(repo, cost: quick),
          ),
          remindersProvider.overrideWithValue(phone),
          eveningRemindersProvider.overrideWithValue(evenings),
          nowProvider.overrideWithValue(() => now),
        ],
        child: const EverybitApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> untilReal(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    expect(f, findsWidgets);
  }

  /// Every row of what you enter yourself.
  Future<List<List<String>>> rows() async => [
    for (final t in const [
      'trackers',
      'usuals',
      'entries',
      'medicines',
      'schedules',
      'doses',
      'preferences',
    ])
      [
        for (final r in await repo.db.customSelect('SELECT * FROM $t').get())
          '${r.data}',
      ]..sort(),
  ];

  testWidgets('a new phone gets everything back and shows it at once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    repo = fresh();
    await repo.addStarters();
    final tea = await repo.createTracker(
      const TrackerDraft(name: 'Tea', type: TrackerType.amount, unit: 'cup'),
    );
    await repo.addUsual(tea, label: 'Morning pot', number: 2);
    for (var d = 0; d < 40; d++) {
      await repo.addEntry(
        tea,
        at: Moment.fromPhoneWall(DateTime.utc(2026, 12, 26 - d, 9)),
        number: 1 + d % 3,
        note: 'Note $d',
      );
    }
    final store = MedicineStore(repo.db, now: () => now);
    final (iron, _) = await store.create(
      MedicineDraft(
        name: 'Iron',
        dose: '1 tablet',
        times: [ClockTime.parse('09:00')],
        remind: true,
      ),
    );
    await store.answer(
      iron.id,
      LocalDay(2026, 12, 26),
      const ClockTime(9, 0),
      DoseStatus.taken,
    );
    final preferences = InsightsStore(repo.db);
    await preferences.setPreference(
      ScoreRules.key,
      ScoreRules.initial.withOn(true).encode(),
    );
    await preferences.setPreference(
      EveningChoice.key,
      EveningChoice(on: true, trackers: {tea.id}).encode(),
    );
    await start(tester);
    await tap(tester, find.text('Data'));
    await tap(tester, button('Back up'));
    for (final f in ['Password', 'Password again']) {
      await tester.enterText(find.widgetWithText(TextField, f), 'long enough');
    }
    await tester.tap(button('Continue'));
    await untilReal(tester, find.text('Backup saved'));
    final before = await rows();

    repo = fresh();
    await repo.addStarters();
    await start(tester);
    expect(find.text('Tea'), findsNothing);
    expect(evenings.alarms, isEmpty);
    await tap(tester, find.text('Data'));
    await tap(tester, find.text('Restore a backup'));
    await tester.enterText(find.byType(TextField), 'long enough');
    await tester.tap(button('Open'));
    await untilReal(tester, find.text('Replace it all?'));
    expect(find.textContaining('5 trackers and 40 entries'), findsOneWidget);
    expect(find.textContaining('0 now, 1 in the backup'), findsOneWidget);
    await tap(tester, button('Replace'));
    expect(find.text('Restored 40 entries and 1 medicine'), findsOneWidget);
    expect(await rows(), before);
    // Its reminders are set on this phone.
    expect(phone.alarms, isNotEmpty);
    expect(evenings.alarms, isNotEmpty);

    await tap(tester, find.text('Today'));
    expect(find.text('thing logged today'), findsOneWidget);
    expect(find.text('1 of 1 taken today'), findsOneWidget);
    await tap(tester, find.byType(AddButton));
    expect(find.text('Morning pot'), findsOneWidget);
    await tap(tester, find.text('Close'));
    await tap(tester, find.text('Trends'));
    await tester.scrollUntilVisible(
      find.text('Your own score'),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(find.text('Set up a score'), findsNothing);
  });
}
