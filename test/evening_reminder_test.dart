import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/evening_store.dart';
import 'package:everybit/data/evening_sync.dart';
import 'package:everybit/data/insights_store.dart';
import 'package:everybit/data/medicine_store.dart';
import 'package:everybit/data/reminder_sync.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/evening_reminder.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/home_screen.dart';
import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/quick_items.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/evening_reminders.dart';
import 'package:everybit/platform/home_screen.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_evening_phone.dart';
import 'helpers.dart';

class _NoScreen implements HomeScreen {
  bool broken = false;
  final notes = <HomeScreenNote>[];
  @override
  Future<void> start() async {}
  @override
  Future<void> show(
    Future<HomeScreenContent> Function() content, {
    HomeScreenNote? note,
  }) async {
    if (broken) throw StateError('broken');
    if (note != null) notes.add(note);
  }

  @override
  Future<void> say(HomeScreenNote note) async => notes.add(note);
  @override
  Stream<HomeScreenTarget> get opens => const Stream.empty();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Repository repo;
  late EveningStore store;
  late FakeEveningPhone phone;
  late DateTime now;
  late Tracker waterT, coffee, meals, mood;
  // A Saturday.
  final today = LocalDay(2026, 12, 26);
  DateTime wall() => Moment.fromLocal(now).wall;

  setUp(() async {
    now = DateTime(2026, 12, 26, 12);
    repo = memoryRepo(now: () => now);
    await repo.addStarters();
    [waterT, coffee, meals, mood] = await repo.trackers();
    store = EveningStore(repo.db);
    phone = FakeEveningPhone(wall);
  });
  tearDown(() => repo.db.close());

  Future<void> sync({bool all = false, bool careful = false}) =>
      syncEvenings(store, phone, now: () => now, all: all, careful: careful);

  Future<void> choose(EveningChoice c) =>
      InsightsStore(repo.db).setPreference(EveningChoice.key, c.encode());

  Future<void> turnOn({
    Set<Tracker> about = const {},
    ClockTime at = const ClockTime(21, 0),
  }) async {
    await choose(
      EveningChoice(on: true, at: at, trackers: {for (final t in about) t.id}),
    );
    await sync();
  }

  Future<(Entry, Undoable)> log(Tracker t, {DateTime? at}) => repo.addEntry(
    t,
    at: Moment.fromLocal(at ?? now),
    number: t == meals ? null : 1,
    words: t == meals ? 'Poha' : null,
  );

  /// Time passes with the app closed, and reminders come.
  void waitUntil(DateTime to) {
    phone.passTo(Moment.fromLocal(to).wall);
    now = to;
  }

  /// The days that those that came were about.
  List<String> cameFor() => [
    for (final (at, r) in phone.came) r.dayShownAt(at).toString().substring(5),
  ];
  List<int> screen() => [for (final r in phone.screen.keys) r.id];

  group('what you chose', () {
    test('is off at 21:00 at first, and is read back as saved', () {
      for (final bad in [null, '', '[]', '{}', '{"on":true,"at":"25:00"}']) {
        final c = EveningChoice.decode(bad);
        expect((c.on, '${c.at}'), (false, '21:00'));
        expect(c.trackers, isEmpty);
      }
      final c = EveningChoice.decode(
        const EveningChoice(
          on: true,
          at: ClockTime(1, 5),
          trackers: {'a', 'b'},
        ).encode(),
      );
      expect((c.on, '${c.at}'), (true, '01:05'));
      expect(c.trackers, {'a', 'b'});
    });

    test('with nothing picked any entry counts, else each one picked', () {
      final all = [waterT, coffee, meals, mood];
      const any = EveningChoice(on: true);
      expect(any.isDone({}, all), isFalse);
      expect(any.isDone({coffee.id}, all), isTrue);
      final two = any.copyWith(trackers: {mood.id, meals.id});
      expect(two.isDone({coffee.id, mood.id}, all), isFalse);
      expect(two.isDone({meals.id, mood.id}, all), isTrue);
    });
  });

  test('says which day it is about, and names nothing', () {
    for (final (due, title) in [
      (const ClockTime(21, 0), 'Anything to log for Friday?'),
      // Still Friday evening, though Saturday by the calendar.
      (const ClockTime(1, 0), 'Anything to log for Friday?'),
    ]) {
      final weekly = EveningReminder(due: due, weekday: 5);
      final once = EveningReminder(due: due, day: LocalDay(2027, 1, 1));
      for (final r in [weekly, once]) {
        expect(r.title, title);
        expect('${r.title} ${r.text}'.toLowerCase(), isNot(contains('today')));
        expect(EveningReminder.parse(r.slot), r);
        expect(Reminder.parse(r.slot), isNull);
      }
    }
    expect(EveningReminder.parse('{"medicine":"a","due":"09:00"}'), isNull);
  });

  test('nothing is set until you turn it on, and nothing after', () async {
    await sync();
    expect(phone.alarms, isEmpty);
    await turnOn();
    expect(phone.alarms, hasLength(7));
    expect(phone.alarms.values.every((a) => a.reminder.repeats), isTrue);
    final changes = phone.changes;
    await sync();
    expect(phone.changes, changes);
    waitUntil(DateTime(2026, 12, 26, 22));
    expect(phone.screen, hasLength(1));
    await choose(const EveningChoice());
    await sync();
    expect(phone.alarms, isEmpty);
    expect(phone.screen, isEmpty);
  });

  test('keeps coming for months without opening the app, once a day', () async {
    await turnOn();
    waitUntil(DateTime(2027, 6, 1, 12));
    final days = [
      for (
        var d = today;
        d.compareTo(LocalDay(2027, 6, 1)) < 0;
        d = d.addDays(1)
      )
        d.toString().substring(5),
    ];
    expect(cameFor(), days);
  });

  test('after logging, only this one day is left out for weeks', () async {
    await turnOn();
    await log(coffee);
    await sync();
    expect(phone.alarms, hasLength(6 + weeksAhead));
    waitUntil(DateTime(2027, 2, 21, 12));
    expect(cameFor().first, '12-27');
    expect(cameFor(), hasLength(8 * 7));
    // The next time the app runs, that weekday repeats again.
    await sync();
    expect(phone.alarms, hasLength(7));
  });

  test('a morning coffee doesn’t silence one about mood', () async {
    await turnOn(about: {mood, meals});
    await log(coffee);
    await log(mood);
    await sync();
    waitUntil(DateTime(2026, 12, 26, 21, 30));
    expect(cameFor(), ['12-26']);
    // And what is on the screen goes once you log.
    await log(meals);
    await sync();
    expect(phone.screen, isEmpty);
    waitUntil(DateTime(2026, 12, 27, 21, 30));
    expect(cameFor(), ['12-26', '12-27']);
  });

  test('follows an entry that is undone, moved, deleted and back', () async {
    await turnOn();
    Future<bool> comes() async {
      await sync();
      return phone.alarms.values.any((a) => a.next == today.wallAt(21, 0));
    }

    expect(await comes(), isTrue);
    final (_, undo) = await log(mood);
    expect(await comes(), isFalse);
    await undo.undo();
    expect(await comes(), isTrue);

    final (e, _) = await log(mood);
    expect(await comes(), isFalse);
    final moved = await repo.editEntry(
      e,
      mood,
      at: Moment.fromLocal(DateTime(2026, 12, 25, 12)),
      number: 2,
      words: null,
      note: null,
      tags: const [],
    );
    expect(await comes(), isTrue);
    await moved.undo();
    expect(await comes(), isFalse);
    await repo.deleteEntry((await repo.entry(e.id))!);
    expect(await comes(), isTrue);
    final deleted = await repo.db.select(repo.db.deletedEntries).getSingle();
    await repo.bringBackEntry(deleted);
    expect(await comes(), isFalse);
  });

  test('an entry for an earlier day doesn’t silence today', () async {
    await turnOn();
    // 03:59 still counts towards the day before.
    await log(mood, at: DateTime(2026, 12, 26, 3, 59));
    await sync();
    waitUntil(DateTime(2026, 12, 26, 21));
    expect(cameFor(), ['12-26']);
  });

  test('deleting what you logged late brings no reminder then', () async {
    await turnOn();
    final (_, undo) = await log(mood);
    await sync();
    waitUntil(DateTime(2026, 12, 26, 21, 30));
    await undo.undo();
    await sync();
    expect(phone.came, isEmpty);
    expect(phone.alarms, hasLength(7));
  });

  test('one you swiped away stays away', () async {
    await turnOn();
    waitUntil(DateTime(2026, 12, 26, 21, 30));
    phone.screen.clear();
    await sync(all: true);
    waitUntil(DateTime(2026, 12, 27, 3, 59));
    await sync();
    expect(cameFor(), ['12-26']);
    expect(phone.screen, isEmpty);
  });

  test('leaves the screen when its day is over', () async {
    for (final at in [const ClockTime(21, 0), const ClockTime(3, 50)]) {
      await turnOn(at: at);
      waitUntil(DateTime(2026, 12, 27, 3, 59));
      expect(phone.screen, hasLength(1), reason: '$at');
      expect(phone.screen.keys.single.title, contains('Saturday'));
      waitUntil(DateTime(2026, 12, 27, 4));
      expect(phone.screen, isEmpty, reason: '$at');
      now = DateTime(2026, 12, 26, 12);
      phone = FakeEveningPhone(wall);
    }
  });

  group('a phone that was off', () {
    test('until later that evening shows it once', () async {
      await turnOn();
      now = DateTime(2026, 12, 26, 23);
      await sync(all: true);
      expect(cameFor(), ['12-26']);
      phone.passTo(wall());
      expect(cameFor(), ['12-26']);
      waitUntil(DateTime(2026, 12, 27, 4));
      expect(phone.screen, isEmpty);
    });

    test('until the next morning says nothing about the evening', () async {
      await turnOn();
      now = DateTime(2026, 12, 27, 9);
      await sync(all: true);
      phone.passTo(wall());
      expect(phone.came, isEmpty);
      waitUntil(DateTime(2026, 12, 27, 21));
      expect(cameFor(), ['12-27']);
    });

    for (final first in ['Android', 'the app']) {
      test('for weeks still shows that evening’s once, when $first comes '
          'first', () async {
        await turnOn();
        now = DateTime(2027, 1, 9, 23);
        if (first == 'the app') await sync(all: true);
        phone.passTo(wall());
        await sync(all: true);
        expect(cameFor(), ['01-09']);
        expect(screen(), hasLength(1));
        waitUntil(DateTime(2027, 1, 10, 4));
        expect(phone.screen, isEmpty);
      });
    }

    test('clears one of yesterday that Android still showed', () async {
      await turnOn();
      waitUntil(DateTime(2026, 12, 26, 21));
      phone.screen.updateAll((_, _) => DateTime.utc(2099));
      now = DateTime(2026, 12, 27, 9);
      await sync();
      expect(phone.screen, isEmpty);
      expect(phone.alarms, hasLength(7));
    });
  });

  test('a new time moves it, also one on the screen', () async {
    await turnOn();
    waitUntil(DateTime(2026, 12, 26, 21));
    await turnOn(at: const ClockTime(22, 0));
    expect(phone.screen, isEmpty);
    expect(phone.alarms, hasLength(7));
    waitUntil(DateTime(2026, 12, 27, 23));
    expect(
      [for (final (at, _) in phone.came) '$at'.substring(5, 16)],
      ['12-26 21:00', '12-26 22:00', '12-27 22:00'],
    );
  });

  test('another time zone or exactness sets them all again', () async {
    await turnOn();
    for (final change in [
      () => phone.zone = 'Europe/Lisbon',
      () => phone.exact = false,
    ]) {
      final before = phone.changes;
      change();
      await sync();
      expect(phone.changes, before + 7);
      await sync();
      expect(phone.changes, before + 7);
    }
  });

  test('“all” sets every alarm again, as after a forced stop', () async {
    await turnOn();
    final before = phone.changes;
    await sync(all: true);
    expect(phone.changes, before + 7);
    expect(phone.alarms, hasLength(7));
  });

  test('one that the clock jumped over comes, and again next week', () async {
    await turnOn();
    now = DateTime(2026, 12, 26, 22);
    await sync();
    expect(cameFor(), ['12-26']);
    // Android must not bring the old one too.
    expect(phone.alarms.values.every((a) => a.next.isAfter(wall())), isTrue);
    waitUntil(DateTime(2027, 1, 3, 12));
    expect(cameFor().where((d) => d == '01-02'), hasLength(1));
    expect(cameFor(), hasLength(8));
  });

  test('one that Android showed late still leaves at 04:00', () async {
    await turnOn();
    waitUntil(DateTime(2026, 12, 26, 23));
    final [r] = [...phone.screen.keys];
    phone.screen[r] = DateTime.utc(2026, 12, 27, 6);
    await sync(all: true);
    expect(phone.screen[r], DateTime.utc(2026, 12, 27, 4));
    expect(phone.came, hasLength(1));
  });

  group('while it is being set', () {
    test('its moment can come', () async {
      now = DateTime(2026, 12, 26, 20, 59, 59);
      phone.beforeSet = () async => now = DateTime(2026, 12, 26, 21, 0, 1);
      await turnOn();
      expect(cameFor(), ['12-26']);
    });

    test('its day can end', () async {
      await turnOn();
      // The phone was off at 21:00, so this would show it now.
      now = DateTime(2026, 12, 27, 3, 59, 59);
      var reads = 0;
      final stays = <Duration>[];
      phone.onShow = stays.add;
      await syncEvenings(
        store,
        phone,
        now: () => ++reads > 1 ? now = DateTime(2026, 12, 27, 4, 0, 1) : now,
      );
      expect(stays, isEmpty);
      expect(phone.screen, isEmpty);
    });

    test('you can log with the widget', () async {
      phone.beforeSet = () async {
        await log(coffee);
        await sync();
      };
      await turnOn();
      waitUntil(DateTime(2026, 12, 27, 3));
      expect(phone.came, isEmpty);
    });

    test('the widget can clear one that is shown again', () async {
      await turnOn();
      waitUntil(DateTime(2026, 12, 26, 22));
      phone.beforeShow = () async {
        await log(coffee);
        await sync();
      };
      await sync(all: true);
      expect(phone.screen, isEmpty);
    });
  });

  test('without its dates, one that is overdue is left alone', () async {
    await turnOn();
    now = DateTime(2026, 12, 26, 22);
    phone
      ..knowsDates = false
      ..zone = 'Europe/Lisbon';
    await sync(careful: true);
    // Only the app can tell that it is missing.
    phone.knowsDates = true;
    await sync();
    expect(cameFor(), ['12-26']);
  });

  test('one that can’t be read is cleared', () async {
    await turnOn();
    final a = phone.alarms.values.first;
    phone.alarms[eveningNumbers + 99999] = (
      reminder: a.reminder,
      payload: 'x',
      next: a.next,
    );
    await sync();
    expect(phone.alarms, hasLength(7));
  });

  group('trackers', () {
    test('a deleted one no longer counts, and does again when back', () async {
      await turnOn(about: {mood, meals});
      await log(meals);
      await log(mood, at: DateTime(2026, 12, 20, 12));
      final done = await repo.deleteTracker(mood);
      expect((await store.read(today)).done, {today});
      await done.undo.undo();
      expect((await store.read(today)).done, isEmpty);
    });

    test('one deleted without entries comes back picked too', () async {
      await turnOn(about: {mood});
      final done = await repo.deleteTracker(mood);
      expect(done.kept, isFalse);
      // Nothing picked is left, so anything counts.
      expect((await store.read(today)).done, isEmpty);
      final (_, undo) = await log(coffee);
      expect((await store.read(today)).done, {today});
      await done.undo.undo();
      expect((await store.read(today)).done, isEmpty);
      expect([for (final t in await store.openOn(today)) t.name], ['Mood']);
      await undo.undo();
    });

    test('what is open on a day is what you picked and didn’t log', () async {
      expect(await store.openOn(today), isEmpty);
      await turnOn(about: {mood, meals});
      Future<List<String>> open() async => [
        for (final t in await store.openOn(today)) t.name,
      ];
      expect(await open(), ['Meals', 'Mood']);
      await log(meals);
      expect(await open(), ['Mood']);
      await log(mood);
      expect(await open(), isEmpty);
    });
  });

  test('medicines and Fitbit data don’t count', () async {
    await turnOn();
    final medicines = MedicineStore(repo.db, now: () => now);
    final (m, _) = await medicines.create(
      const MedicineDraft(name: 'Iron', dose: '1', times: [ClockTime(9, 0)]),
    );
    await medicines.answer(
      m.id,
      today,
      const ClockTime(9, 0),
      DoseStatus.taken,
    );
    await repo.db
        .into(repo.db.healthDays)
        .insert(
          HealthDay(day: today, metric: DayMetric.values.first, value: 1),
        );
    expect((await store.read(today)).done, isEmpty);
  });

  test('a backup brings the choice along, and says that it reminds', () async {
    await choose(
      EveningChoice(on: true, at: const ClockTime(20, 15), trackers: {mood.id}),
    );
    final service = BackupService(repo, cost: quick);
    final file = await service.export('pw', at: now);
    final other = memoryRepo(now: () => now);
    addTearDown(other.db.close);
    final target = BackupService(other, cost: quick);
    final backup = await target.open(file, 'pw');
    expect(backup.reminds, isTrue);
    await target.restore(backup);
    final c = await EveningStore(other.db).choice();
    expect((c.on, '${c.at}'), (true, '20:15'));
    expect(c.trackers, {mood.id});
    expect(
      [for (final t in await EveningStore(other.db).openOn(today)) t.name],
      ['Mood'],
    );
    // One without it turns it off, like everything else it replaces.
    await choose(const EveningChoice());
    final off = await service.open(await service.export('pw', at: now), 'pw');
    expect(off.reminds, isFalse);
  });

  group('the widget', () {
    late _NoScreen home;
    setUp(() => home = _NoScreen());
    Future<void> send(String link) => answerHomeScreen(
      Uri.parse(link),
      home,
      evening: phone,
      open: <T>(work) => work(repo.db),
      now: () => now,
    );
    Future<String> tap() async {
      final item = quickItems(await repo.trackers(), await repo.usuals()).first;
      return 'everybit://widget/log?code=${tapCode(item)}'
          '&at=${now.millisecondsSinceEpoch}';
    }

    test('silences it when you log there, and Undo brings it back', () async {
      await turnOn();
      phone.knowsDates = false;
      now = DateTime(2026, 12, 26, 20);
      await send(await tap());
      waitUntil(DateTime(2026, 12, 26, 20, 30));
      expect(
        phone.alarms.values.any((a) => a.next == today.wallAt(21, 0)),
        false,
      );
      final entry = (await repo.entriesOn(today)).single;
      await send('everybit://widget/undo?entry=${entry.id}');
      expect(await repo.entriesOn(today), isEmpty);
      waitUntil(DateTime(2026, 12, 26, 21));
      expect(cameFor(), ['12-26']);
      // And one on the screen goes.
      await send(await tap());
      expect(phone.screen, isEmpty);
    });

    test('still says it was saved when the reminder can’t be set', () async {
      await turnOn();
      phone.broken = true;
      await send(await tap());
      expect(home.notes.single.text, contains('added'));
      expect(await repo.entriesOn(today), hasLength(1));
    });

    test('silences it also when the widget can’t be drawn', () async {
      await turnOn();
      home.broken = true;
      await send(await tap());
      expect(phone.alarms, hasLength(6 + weeksAhead));
    });
  });

  test('any mix of use: on days with nothing logged, and no others', () async {
    final random = Random(5);
    for (var run = 0; run < 25; run++) {
      now = DateTime(2026, 12, 26, 12);
      await repo.db.delete(repo.db.entries).go();
      phone = FakeEveningPhone(wall);
      final at = ClockTime(
        [21, 23, 0, 3, 18][random.nextInt(5)],
        random.nextInt(60),
      );
      final about = <Tracker>{
        for (final t in [meals, mood])
          if (random.nextBool()) t,
      };
      await turnOn(about: about, at: at);
      final expected = <String>[];
      for (
        var d = today;
        d.compareTo(today.addDays(40)) < 0;
        d = d.addDays(1)
      ) {
        final due = d.wallAt(at.hour, at.minute);
        final logged = <String>{};
        // Some hours before it comes, you log this and that, or never open it.
        if (random.nextInt(3) > 0) {
          now = DateTime(d.date.year, d.date.month, d.date.day, 13);
          waitUntil(now);
          for (final t in [coffee, meals, mood]) {
            if (random.nextBool()) {
              await log(t);
              logged.add(t.id);
            }
          }
          await sync(careful: random.nextBool());
        }
        final done = about.isEmpty
            ? logged.isNotEmpty
            : about.every((t) => logged.contains(t.id));
        if (!done) expected.add(d.toString().substring(5));
        final after = due.add(const Duration(minutes: 1));
        waitUntil(
          DateTime(
            after.year,
            after.month,
            after.day,
            after.hour,
            after.minute,
          ),
        );
      }
      expect(cameFor(), expected, reason: 'run $run, $at, ${about.length}');
      expect(screen().length, lessThanOrEqualTo(1));
    }
  });

  group('with the real plugin calls', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
    const zone = MethodChannel('flutter_timezone');
    final android =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = <int, Map<Object?, Object?>>{};
    List<Object?> channels = const [];

    setUp(() {
      pending.clear();
      channels = const [];
      android
        ..setMockMethodCallHandler(
          zone,
          (_) async => {'identifier': 'Asia/Kolkata'},
        )
        ..setMockMethodCallHandler(plugin, (call) async {
          final a = call.arguments;
          switch (call.method) {
            case 'zonedSchedule':
              pending[(a as Map)['id'] as int] = a;
            case 'cancel':
              pending.remove((a as Map)['id']);
            case 'pendingNotificationRequests':
              return [
                for (final p in pending.values)
                  {
                    for (final k in ['id', 'title', 'body', 'payload']) k: p[k],
                  },
              ];
            case 'getActiveNotifications':
              return const <Object?>[];
            case 'getNotificationChannels':
              return channels;
            case 'initialize' ||
                'areNotificationsEnabled' ||
                'canScheduleExactNotifications':
              return true;
          }
          return null;
        });
    });
    tearDown(() {
      android
        ..setMockMethodCallHandler(plugin, null)
        ..setMockMethodCallHandler(zone, null);
    });

    test('neither kind removes the other’s reminders', () async {
      final medicines = MedicineStore(repo.db, now: () => now);
      await medicines.create(
        const MedicineDraft(name: 'Iron', dose: '1', times: [ClockTime(9, 0)]),
      );
      await choose(const EveningChoice(on: true));
      for (var i = 0; i < 2; i++) {
        await syncReminders(medicines, PhoneReminders(), now: () => now);
        // Those of the round before are still there.
        expect(pending, hasLength(i == 0 ? 7 : 14));
        await syncEvenings(
          store,
          const PhoneEveningReminders(),
          now: () => now,
        );
      }
      expect(pending, hasLength(14));
      expect(pending.keys.where((id) => id < eveningNumbers), hasLength(7));
      await choose(const EveningChoice());
      await syncEvenings(store, const PhoneEveningReminders(), now: () => now);
      expect(pending.keys.toSet(), {1, 2, 3, 4, 5, 6, 7});
    });

    test('names nothing, on a channel of its own', () async {
      await choose(EveningChoice(on: true, trackers: {mood.id}));
      await syncEvenings(store, const PhoneEveningReminders(), now: () => now);
      for (final p in pending.values) {
        expect('$p', isNot(contains('Mood')));
        expect('$p', isNot(contains(mood.id)));
        final look = p['platformSpecifics']! as Map<Object?, Object?>;
        expect(look['channelId'], 'evening');
        // Public, so LockScreenWords.kt has nothing to add.
        expect(look['visibility'], 1);
        // Not the capsule, nor bundled with a medicine, which would hide both.
        expect(look['icon'], 'ic_evening');
        expect(look['groupKey'], 'evening');
        expect(look['timeoutAfter'], const Duration(hours: 7).inMilliseconds);
      }
    });

    test('turning off one kind in the phone leaves the other', () async {
      channels = [
        {
          'id': 'evening', 'name': 'x', 'importance': 0, //
          'playSound': true, 'enableVibration': true, 'showBadge': true,
          'enableLights': false, 'bypassDnd': false, 'audioAttributesUsage': 5,
          'ledColor': 0,
        },
      ];
      expect((await const PhoneEveningReminders().access()).allowed, isFalse);
      expect((await PhoneReminders().access()).allowed, isTrue);
    });

    test('a tap reaches only the kind it is of', () async {
      const evening = EveningReminder(due: ClockTime(21, 0), weekday: 6);
      final mine = <EveningReminder>[], others = <Reminder?>[];
      final a = const PhoneEveningReminders().taps.listen(mine.add);
      final b = PhoneReminders().taps.listen(others.add);
      await pumpEventQueue();
      for (final payload in [
        writeEvening(evening, zone: 'z', exact: true),
        'nonsense',
      ]) {
        await android.handlePlatformMessage(
          plugin.name,
          plugin.codec.encodeMethodCall(
            MethodCall('didReceiveNotificationResponse', {
              'notificationId': 1,
              'notificationResponseType': 0,
              'payload': payload,
            }),
          ),
          (_) {},
        );
      }
      await pumpEventQueue();
      expect(mine, [evening]);
      expect(others, [null]);
      await a.cancel();
      await b.cancel();
    });
  });

  test('LateEvening.kt uses the names that Dart and the plugin do', () {
    String read(String path) => File(path).readAsStringSync();
    const kotlin = 'android/app/src/main/kotlin/com/sapieonic/everybit';
    final late = read('$kotlin/LateEvening.kt');
    final dart = read('lib/platform/evening_reminders.dart');
    expect(late, contains('CHANNEL = "evening"'));
    expect(dart, contains("_channelId = 'evening'"));
    expect(late, contains('getLong("stays")'));
    expect(dart, contains("'stays': r.restOfDay.inMinutes"));
    final packages = jsonDecode(read('.dart_tool/package_config.json')) as Map;
    final plugin = (packages['packages'] as List).cast<Map>().singleWhere(
      (p) => p['name'] == 'flutter_local_notifications',
    )['rootUri'];
    final details = File.fromUri(
      Uri.parse(
        '$plugin/android/src/main/java/com/dexterous/'
        'flutterlocalnotifications/models/NotificationDetails.java',
      ),
    ).readAsStringSync();
    for (final (type, name) in const [
      ('String', 'channelId'),
      ('String', 'payload'),
      ('String', 'scheduledDateTime'),
      ('String', 'timeZoneName'),
      ('Long', 'timeoutAfter'),
      ('Boolean', 'silent'),
      ('DateTimeComponents', 'matchDateTimeComponents'),
    ]) {
      expect(late, contains('"$name"'));
      expect(details, contains(RegExp('public $type $name\\b')));
    }
    expect(
      read('$kotlin/LockScreenWords.kt'),
      contains('LateEvening.fit(intent)\n        super.onReceive'),
    );
  });
}
