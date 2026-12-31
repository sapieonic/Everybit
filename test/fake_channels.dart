import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The other end of the channels that code started by Android itself uses:
/// the app's folder, the key storage, notifications and the widget. Each
/// refuses a call that its real one would not know.
class FakeChannels {
  FakeChannels(this.folder) {
    _on('plugins.flutter.io/path_provider', _folder);
    _on('plugins.it_nomads.com/flutter_secure_storage', _keys);
    _on('dexterous.com/flutter/local_notifications', _notify);
    _on('flutter_timezone', (_) => {'identifier': 'Asia/Kolkata'});
    _on('com.sapieonic.everybit/reminders', _own);
    _on('home_widget', _widget);
  }

  final Directory folder;

  /// Every call, as "method", in order.
  final calls = <String>[];

  /// Methods that fail.
  final broken = <String>{};

  /// Keys by storage, then by name. Android keeps each storage in a file.
  final keys = <String, Map<String, String>>{};

  /// What is set for later, on the screen, and stored for the widget.
  final pending = <int, Map<Object?, Object?>>{};
  final cancelled = <Map<Object?, Object?>>[];
  final widget = <String, String>{};
  bool hasWidget = true;
  Object? registered;

  static final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final _names = <MethodChannel>[];

  void _on(String name, Object? Function(MethodCall call) answer) {
    final channel = MethodChannel(name);
    _names.add(channel);
    _messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (broken.contains(call.method)) {
        throw PlatformException(code: 'broken', message: call.method);
      }
      return answer(call);
    });
  }

  void close() {
    for (final c in _names) {
      _messenger.setMockMethodCallHandler(c, null);
    }
  }

  Never _unknown(MethodCall call) => throw MissingPluginException(call.method);

  Object? _folder(MethodCall call) =>
      call.method == 'getApplicationSupportDirectory'
      ? folder.path
      : _unknown(call);

  Object? _keys(MethodCall call) {
    final args = call.arguments as Map;
    final options = args['options'] as Map;
    // Else one read error would wipe the only key to your entries.
    expect(options['resetOnError'], 'false');
    final storage = options['storageNamespace'] as String;
    final name = args['key'] as String;
    switch (call.method) {
      case 'read':
        return keys[storage]?[name];
      case 'write':
        (keys[storage] ??= {})[name] = args['value'] as String;
        return null;
    }
    _unknown(call);
  }

  Object? _notify(MethodCall call) {
    final a = call.arguments;
    switch (call.method) {
      case 'zonedSchedule':
        pending[(a as Map)['id'] as int] = a;
        return null;
      case 'cancel':
        cancelled.add(a as Map);
        pending.remove(a['id']);
        return null;
      case 'pendingNotificationRequests':
        return [
          for (final p in pending.values)
            {
              for (final k in ['id', 'title', 'body', 'payload']) k: p[k],
            },
        ];
      case 'getActiveNotifications' || 'getNotificationChannels':
        return const <Object?>[];
      case 'initialize' ||
          'areNotificationsEnabled' ||
          'canScheduleExactNotifications':
        return true;
    }
    _unknown(call);
  }

  Object? _own(MethodCall call) => switch (call.method) {
    'setFor' => <Object?, Object?>{},
    'hours24' => true,
    'lockScreenWords' || 'done' => null,
    _ => _unknown(call),
  };

  Object? _widget(MethodCall call) {
    final a = call.arguments;
    switch (call.method) {
      case 'getInstalledWidgets':
        return [if (hasWidget) <String, Object?>{}];
      case 'saveWidgetData':
        final id = (a as Map)['id'] as String;
        final data = a['data'] as String?;
        data == null ? widget.remove(id) : widget[id] = data;
        return true;
      case 'getWidgetData':
        return widget[(a as Map)['id']];
      case 'updateWidget':
        return true;
      case 'registerBackgroundCallback':
        registered = a;
        return true;
    }
    _unknown(call);
  }
}
