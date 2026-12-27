import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/health_sync.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';
import 'package:everybit/platform/health_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:health/health.dart';

import 'health_helpers.dart';

/// The test machine would otherwise offer the data types of an iPhone.
class _OnAndroid extends Health {
  @override
  bool isDataTypeAvailable(HealthDataType dataType) =>
      dataTypeKeysAndroid.contains(dataType);
}

/// Checks what is sent to and made of the package's own messages, which are
/// copied from its Android code. Whether Health Connect really answers like
/// this can only be seen on a phone.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_health');
  final messenger = binding.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late Object? Function(MethodCall) reply;
  late PhoneHealthSource source;

  final night = DateTime.utc(2026, 12, 25, 22);
  DateTime t(int minutes) => night.add(Duration(minutes: minutes));

  setUp(() {
    calls.clear();
    source = PhoneHealthSource(health: _OnAndroid(), now: () => t(24 * 60));
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return reply(call);
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Map<String, Object?> point(
    String id,
    DateTime from,
    DateTime to, [
    Map<String, Object?> more = const {'value': 0},
  ]) => {
    'uuid': id,
    'date_from': from.millisecondsSinceEpoch,
    'date_to': to.millisecondsSinceEpoch,
    'source_id': '',
    'source_name': googleHealthApp,
    'recording_method': 2,
    ...more,
  };
  Map<String, Object?> page(List<Map<String, Object?>> data) => {
    'data': data,
    'nextPageToken': null,
  };
  Object? typeOf(MethodCall c) => (c.arguments as Map)['dataTypeKey'];
  Matcher trouble(HealthTrouble t) => throwsA(
    isA<HealthSourceException>().having((e) => e.trouble, 'trouble', t),
  );

  test('the samples of a heart rate record become one record', () async {
    reply = (_) => page([
      // Cut off at the start, so it belongs to an earlier read.
      point('early', t(-1), t(-1), {'value': 50}),
      for (var s = 0; s < 120; s++)
        point(
          'a',
          night.add(Duration(seconds: s)),
          night.add(Duration(seconds: s)),
          {'value': s < 60 ? 60 : 70},
        ),
      point('late', t(60), t(60), {'value': 50}),
    ]);
    final all = await source
        .read(HealthKind.heartRate, night, t(60))
        .expand((p) => p)
        .toList();
    final r = all.single;
    expect((r.id, r.app, r.kind), ('a', googleHealthApp, HealthKind.heartRate));
    expect(r.start, night);
    expect(r.end, night.add(const Duration(seconds: 119)));
    expect(HeartDetail.decode(r.detail!).samples, [
      (second: 0, bpm: 60),
      (second: 60, bpm: 70),
    ]);
    // Asked for a day more, so that no record comes back cut in two.
    final args = calls.single.arguments as Map;
    expect(args['startTime'], t(-24 * 60).millisecondsSinceEpoch);
    expect(args['endTime'], t(25 * 60).millisecondsSinceEpoch);
  });

  test('a night is put back together from its stages', () async {
    final parts = {
      'SLEEP_SESSION': [point('n', t(0), t(480)), point('nap', t(900), t(930))],
      'SLEEP_LIGHT': [point('n', t(10), t(200)), point('n', t(260), t(480))],
      'SLEEP_DEEP': [point('n', t(200), t(260))],
      'SLEEP_AWAKE_IN_BED': [point('n', t(0), t(10))],
    };
    reply = (c) => page(parts[typeOf(c)] ?? []);
    final all = await source
        .read(HealthKind.sleep, night, t(1000))
        .expand((p) => p)
        .toList();
    expect([for (final r in all) r.id], ['n', 'nap']);
    expect((all.first.start, all.first.end), (t(0), t(480)));
    expect(SleepDetail.decode(all.first.detail!).stages, [
      (stage: SleepStage.awake, from: 0, to: 600),
      (stage: SleepStage.light, from: 600, to: 12000),
      (stage: SleepStage.deep, from: 12000, to: 15600),
      (stage: SleepStage.light, from: 15600, to: 28800),
    ]);
    expect(SleepDetail.decode(all.last.detail!).stages, isEmpty);
  });

  test('a workout and a single number', () async {
    reply = (c) => page([
      typeOf(c) == 'WORKOUT'
          ? point('w', t(0), t(30), {
              'workoutActivityType': 'WALKING',
              'totalEnergyBurned': 120,
              'totalEnergyBurnedUnit': 'KILOCALORIE',
              'totalDistance': 2100,
              'totalDistanceUnit': 'METER',
            })
          : point('kg', t(5), t(5), {'value': 70.5}),
    ]);
    final w = await source.read(HealthKind.exercise, t(0), t(60)).single;
    final d = ExerciseDetail.decode(w.single.detail!);
    expect((d.type, d.metres, d.calories), ('WALKING', 2100, 120));
    expect(w.single.end, t(30));
    final kg = await source.read(HealthKind.weight, t(0), t(60)).single;
    expect((kg.single.number, kg.single.detail), (70.5, null));
  });

  test(
    'a changed night is read again, because it comes without stages',
    () async {
      reply = (c) => switch (c.method) {
        'getChanges' => {
          'changes': [
            {
              'type': 'upsert',
              'dataTypeKey': 'SLEEP_SESSION',
              'dataPoint': point('n', t(0), t(480)),
            },
            {
              'type': 'upsert',
              'dataTypeKey': 'SLEEP_SESSION',
              'dataPoint': point('vanished', t(2), t(9)),
            },
            {'type': 'delete', 'recordId': 'gone'},
          ],
          'nextChangesToken': 'next',
          'hasMore': true,
          'changesTokenExpired': false,
        },
        _ => page([
          if (typeOf(c) == 'SLEEP_SESSION') point('n', t(0), t(480)),
          if (typeOf(c) == 'SLEEP_SESSION') point('unchanged', t(1), t(3)),
          if (typeOf(c) == 'SLEEP_REM') point('n', t(0), t(480)),
        ]),
      };
      final c = await source.changes(HealthKind.sleep, 'token');
      expect(c.records.single.id, 'n');
      expect(SleepDetail.decode(c.records.single.detail!).stages, hasLength(1));
      expect(c.deleted, {'gone'});
      expect((c.bookmark, c.hasMore, c.expired), ('next', true, false));
    },
  );

  test('a record deleted and written again is read again', () async {
    // The page doesn't tell which came last.
    for (final exists in [true, false]) {
      reply = (c) => c.method == 'getChanges'
          ? {
              'changes': [
                {
                  'type': 'upsert',
                  'dataTypeKey': 'WEIGHT',
                  'dataPoint': point('kg', t(5), t(5), {'value': 70}),
                },
                {'type': 'delete', 'recordId': 'kg'},
              ],
              'nextChangesToken': 'next',
              'hasMore': false,
              'changesTokenExpired': false,
            }
          : page([
              if (exists) point('kg', t(5), t(5), {'value': 71}),
            ]);
      final c = await source.changes(HealthKind.weight, 'token');
      expect([for (final r in c.records) r.number], [if (exists) 71]);
      expect(c.deleted, {if (!exists) 'kg'});
    }
  });

  group('off screen, "there is nothing" is not believed', () {
    void go(List<AppLifecycleState> states) =>
        states.forEach(binding.handleAppLifecycleStateChanged);
    const leave = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    const back = [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ];
    final nothing = {
      'changes': const <Object?>[],
      'nextChangesToken': 'next',
      'hasMore': false,
      'changesTokenExpired': false,
    };
    Object? empty(MethodCall c) =>
        c.method == 'getChanges' ? nothing : page([]);
    setUp(() => go([AppLifecycleState.resumed]));
    tearDown(() => go([AppLifecycleState.resumed]));

    Future<void> expectDenied() async {
      await expectLater(
        source.read(HealthKind.steps, t(0), t(1)).toList(),
        trouble(HealthTrouble.denied),
      );
      go([...back]);
      await expectLater(
        source.changes(HealthKind.steps, 'token'),
        trouble(HealthTrouble.denied),
      );
    }

    test('when it left during the read', () async {
      reply = (c) {
        go(leave);
        return empty(c);
      };
      await expectDenied();
    });

    test('when it left and came back during the read', () async {
      reply = (c) {
        go([...leave, ...back]);
        return empty(c);
      };
      await expectDenied();
    });

    test('when it was off screen all along', () async {
      reply = empty;
      go(leave);
      await expectLater(
        source.changes(HealthKind.steps, 'token'),
        trouble(HealthTrouble.denied),
      );
      expect(calls, isEmpty);
    });

    test('but a dialog on top is no reason to stop', () async {
      reply = (c) {
        go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
        return empty(c);
      };
      expect(await source.read(HealthKind.steps, t(0), t(1)).toList(), [
        isEmpty,
      ]);
      expect(
        (await source.changes(HealthKind.steps, 'token')).bookmark,
        'next',
      );
    });
  });

  test(
    'without older data allowed, no more than 30 days are asked for',
    () async {
      DateTime back(int days) => t(24 * 60).subtract(Duration(days: days));
      Future<List<int>> asked(DateTime from, DateTime to) async {
        reply = (_) => page([]);
        calls.clear();
        await source.read(HealthKind.heartRate, from, to).drain<void>();
        return [
          for (final c in calls)
            DateTime.fromMillisecondsSinceEpoch(
              (c.arguments as Map)['startTime'] as int,
              isUtc: true,
            ).difference(back(0)).inDays,
        ];
      }

      expect(await asked(back(29), back(20)), [-30]);
      expect(await asked(back(60), back(40)), isEmpty);
      reply = (c) => switch (c.method) {
        'getHealthConnectSdkStatus' => 3,
        _ => true,
      };
      await source.access();
      expect(await asked(back(60), back(40)), [-61]);
    },
  );

  test('what is allowed is asked kind by kind', () async {
    reply = (c) => switch (c.method) {
      'getHealthConnectSdkStatus' => 3,
      'isSkinTemperatureAvailable' => false,
      'hasPermissions' =>
        ((c.arguments as Map)['types'] as List).single == 'STEPS',
      'isHealthDataHistoryAvailable' => true,
      'isHealthDataHistoryAuthorized' => false,
      _ => null,
    };
    final a = await source.access();
    expect(a.availability, HealthAvailability.ready);
    expect(a.granted, {HealthKind.steps});
    expect(a.supported, isNot(contains(HealthKind.skinTemperature)));
    expect(a.supported, hasLength(HealthKind.values.length - 1));
    expect(a.history, HistoryAccess.off);
    reply = (_) => 2;
    expect(
      (await source.access()).availability,
      HealthAvailability.needsInstall,
    );
    reply = (_) => 1;
    expect((await source.access()).availability, HealthAvailability.missing);
  });

  test('only reading is ever asked for', () async {
    reply = (_) => true;
    await source.request({...HealthKind.values});
    final call = calls.singleWhere((c) => c.method == 'requestAuthorization');
    final args = call.arguments as Map;
    expect(args['types'], hasLength(HealthKind.values.length));
    expect((args['permissions'] as List).toSet(), {
      HealthDataAccess.READ.index,
    });
  });

  test('troubles are told apart', () async {
    for (final (code, expected) in [
      ('RATE_LIMIT_EXCEEDED', HealthTrouble.tooMany),
      ('PERMISSION_DENIED', HealthTrouble.denied),
      ('SOMETHING_ELSE', HealthTrouble.failed),
    ]) {
      reply = (_) => throw PlatformException(code: code);
      await expectLater(
        source.changes(HealthKind.steps, 'token'),
        trouble(expected),
        reason: code,
      );
      await expectLater(
        source.read(HealthKind.steps, t(0), t(1)).toList(),
        trouble(expected),
        reason: code,
      );
      await expectLater(
        source.bookmark(HealthKind.steps),
        trouble(expected),
        reason: code,
      );
    }
    // A read that is not allowed is no error to the package.
    reply = (_) => {...page([]), 'permissionDenied': true};
    await expectLater(
      source.read(HealthKind.steps, t(0), t(1)).toList(),
      trouble(HealthTrouble.denied),
    );
    // Too much to send at once: the package calls the bookmark expired.
    reply = (_) => {
      'changes': const <Object?>[],
      'nextChangesToken': 'token',
      'hasMore': false,
      'changesTokenExpired': true,
    };
    final c = await source.changes(HealthKind.steps, 'token');
    expect(c.expired, isTrue);
  });

  // Without the history permission, only the end of such a night is shown.
  test(
    'of a night a month ago, the saved temperature isn’t cut short',
    () async {
      final zone = CityZone('Asia/Kolkata');
      var now = zone.at(2026, 12, 25, 9);
      final db = EverybitDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = HealthStore(db, zone: zone);
      // One night, 25 to 26 November, 23:00 to 08:00: first cold, then warm.
      final samples = [
        for (var m = 0; m <= 540; m += 10)
          (
            at: zone.at(2026, 11, 25, 23).add(Duration(minutes: m)),
            v: m < 480 ? 0.0 : 3.0,
          ),
      ];
      messenger.setMockMethodCallHandler(channel, (c) async {
        switch (c.method) {
          case 'getHealthConnectSdkStatus':
            return 3;
          case 'isSkinTemperatureAvailable':
            return true;
          case 'hasPermissions':
            return ((c.arguments as Map)['types'] as List).single ==
                'SKIN_TEMPERATURE';
          case 'isHealthDataHistoryAvailable':
            return true;
          case 'isHealthDataHistoryAuthorized':
            return false;
          case 'getChangesToken':
            return 'x';
          case 'getChanges':
            return {
              'changes': const [],
              'nextChangesToken': 'x',
              'hasMore': false,
              'changesTokenExpired': false,
            };
          case 'getDataPage':
            final a = c.arguments as Map;
            // As HealthDataConverter.inWindow and SeriesLookback do.
            return {
              'data': [
                for (final s in samples)
                  if (s.at.millisecondsSinceEpoch >= (a['startTime'] as int) &&
                      s.at.millisecondsSinceEpoch < (a['endTime'] as int))
                    {
                      'uuid': 'night',
                      'date_from': s.at.millisecondsSinceEpoch,
                      'date_to': s.at.millisecondsSinceEpoch,
                      'source_id': '',
                      'source_name': googleHealthApp,
                      'recording_method': 2,
                      'value': s.v,
                      'temperature_delta': s.v,
                    },
              ],
              'nextPageToken': null,
            };
        }
        return null;
      });
      final source = PhoneHealthSource(health: _OnAndroid(), now: () => now);
      final a = await source.access();
      await store.saveAccess(
        supported: a.supported,
        granted: a.granted,
        history: a.history,
      );
      final sync = HealthSync(source, store, now: () => now);
      final d = LocalDay(2026, 11, 26);
      Future<double?> temp() async =>
          (await store.days(d, d))[d]?[DayMetric.skinTemperature];
      expect(await sync.run(), isNull);
      final before = await temp();
      expect(before, closeTo(21 / 55, 0.01));
      now = zone.at(2026, 12, 26, 7, 30);
      expect(await sync.run(), isNull);
      expect(await temp(), before);
    },
  );
}
