import 'package:everybit/domain/medicine.dart';
import 'package:everybit/domain/reminder_plan.dart';
import 'package:everybit/platform/reminders.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the app hands to the notification plugin's Android side, and reads
/// back from it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const own = MethodChannel('com.sapieonic.everybit/reminders');
  final android =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const friday = Reminder(
    medicineId: 'a',
    due: ClockTime(9, 0),
    name: 'Iron',
    dose: '1 tablet',
    weekday: 5,
  );
  final calls = <String, Map<Object?, Object?>>{};

  setUp(() {
    calls.clear();
    android.setMockMethodCallHandler(plugin, (call) async {
      if (call.arguments case final Map<Object?, Object?> a) {
        calls[call.method] = a;
      }
      return switch (call.method) {
        'initialize' => true,
        'pendingNotificationRequests' => [
          {
            'id': 7,
            'title': 'Iron',
            'body': 'whatever',
            'payload': writeReminder(friday, zone: 'Asia/Kolkata', exact: true),
          },
        ],
        _ => null,
      };
    });
  });
  tearDown(() {
    android
      ..setMockMethodCallHandler(plugin, null)
      ..setMockMethodCallHandler(own, null);
  });

  test('one set for later and one shown now are the same to Android', () async {
    final phone = PhoneReminders();
    await phone.schedule(
      7,
      friday,
      first: DateTime.utc(2027, 1, 1, 9),
      zone: 'Asia/Kolkata',
      exact: true,
    );
    await phone.show(
      7,
      friday,
      stays: const Duration(hours: 6),
      zone: 'Asia/Kolkata',
      exact: true,
    );
    final later = calls['zonedSchedule']!, soon = calls['show']!;
    for (final key in ['id', 'title', 'body', 'payload']) {
      expect(soon[key], later[key]);
    }
    expect(soon['body'], 'Due Friday at 09:00. 1 tablet');
    expect(later['scheduledDateTime'], startsWith('2027-01-01T09:00:00'));
    expect(later['timeZoneName'], 'Asia/Kolkata');

    final a = {...later['platformSpecifics']! as Map<Object?, Object?>};
    final b = {...soon['platformSpecifics']! as Map<Object?, Object?>};
    expect(a.remove('timeoutAfter'), const Duration(hours: 19).inMilliseconds);
    expect(b.remove('timeoutAfter'), const Duration(hours: 6).inMilliseconds);
    // The way to set it off is the one other thing that only a later one has.
    a.remove('scheduleMode');
    b.remove('scheduleMode');
    expect(b, a);
    expect(b['tag'], friday.slot);
    // So that whichever comes second makes no sound.
    expect(b['onlyAlertOnce'], isTrue);
  });

  test('reads back what a reminder on the screen says', () async {
    final phone = PhoneReminders();
    await phone.show(
      7,
      friday,
      stays: const Duration(hours: 6),
      zone: 'Asia/Kolkata',
      exact: true,
    );
    final shown = calls['show']!;
    final tag = (shown['platformSpecifics']! as Map<Object?, Object?>)['tag'];
    android.setMockMethodCallHandler(plugin, (call) async {
      if (call.method != 'getActiveNotifications') return true;
      return [
        {'id': 7, 'tag': tag, 'title': shown['title'], 'body': shown['body']},
        // From another version of the app, and not a reminder at all.
        {'id': 8, 'tag': tag, 'title': 'Iron', 'body': 'Something else'},
        {'id': 9, 'tag': null, 'title': 'Iron', 'body': null},
      ];
    });
    expect(await phone.shown(), [
      (id: 7, reminder: friday),
      (id: 8, reminder: friday.worded(name: '', dose: '')),
    ]);
  });

  test('a 12 hour clock is asked for, set and read back', () async {
    final phone = PhoneReminders();
    // Behind a button on a reminder, nothing answers.
    expect(await phone.hours24(), isNull);
    final asked = <String>[];
    android.setMockMethodCallHandler(own, (call) async {
      asked.add(call.method);
      return call.method == 'hours24' ? false : null;
    });
    expect(await phone.hours24(), isFalse);

    final evening = friday.worded(hours24: false);
    await phone.show(
      7,
      evening,
      stays: const Duration(hours: 6),
      zone: 'Asia/Kolkata',
      exact: true,
    );
    // And what a locked screen says is added.
    expect(asked, ['hours24', 'lockScreenWords']);
    final shown = calls['show']!;
    expect(shown['body'], 'Due Friday at 9:00 AM. 1 tablet');
    expect(
      readReminder(shown['payload'] as String?, id: 7, name: 'Iron').reminder,
      evening,
    );
    android.setMockMethodCallHandler(plugin, (call) async {
      if (call.method != 'getActiveNotifications') return true;
      return [
        {
          'id': 7,
          'tag': evening.slot,
          'title': shown['title'],
          'body': shown['body'],
        },
      ];
    });
    expect(await phone.shown(), [(id: 7, reminder: evening)]);
  });

  test('a tap says which reminder it was, first the one that started the '
      'app', () async {
    final phone = PhoneReminders();
    final payload = writeReminder(friday, zone: 'Asia/Kolkata', exact: true);
    android.setMockMethodCallHandler(plugin, (call) async {
      if (call.method != 'getNotificationAppLaunchDetails') return true;
      return {
        'notificationLaunchedApp': true,
        'notificationResponse': {
          'notificationId': 7,
          'notificationResponseType': 0,
          'payload': payload,
        },
      };
    });
    final taps = <Reminder?>[];
    final listening = phone.taps.listen(taps.add);
    await pumpEventQueue();
    expect(taps.map((r) => r?.slot), [friday.slot]);
    for (final p in [payload, 'nonsense']) {
      await android.handlePlatformMessage(
        plugin.name,
        plugin.codec.encodeMethodCall(
          MethodCall('didReceiveNotificationResponse', {
            'notificationId': 7,
            'notificationResponseType': 0,
            'payload': p,
          }),
        ),
        (_) {},
      );
    }
    await pumpEventQueue();
    expect(taps.map((r) => r?.slot), [friday.slot, friday.slot, null]);
    await listening.cancel();
  });

  test('reads when each comes next, or knows that it can’t', () async {
    final phone = PhoneReminders();
    // Behind a button on a reminder, nothing answers.
    final blind = (await phone.scheduled()).single;
    expect((blind.reminder, blind.setFor), (friday, null));
    expect(blind.isOverdue(DateTime.utc(2099)), isFalse);

    for (final wall in ['2027-01-01T09:00:00', '2027-01-01T09:00:00.000']) {
      android.setMockMethodCallHandler(own, (call) async {
        expect(call.method, 'setFor');
        return {7: wall, 8: 'nonsense'};
      });
      final r = (await phone.scheduled()).single;
      expect(r.setFor, DateTime.utc(2027, 1, 1, 9));
      expect(r.isOverdue(DateTime.utc(2027, 1, 1, 8, 59)), isFalse);
      expect(r.isOverdue(DateTime.utc(2027, 1, 1, 9)), isTrue);
    }
  });
}
