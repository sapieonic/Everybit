import 'dart:convert';
import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';

// Zones as the C library reads them, written out in full so that a machine
// without a list of time zones knows them too. The sign is the other way round:
// India is five and a half hours ahead.
const inIndia = 'IST-5:30';
const inBerlin = 'CET-1CEST,M3.5.0,M10.5.0/3';
const inNewYork = 'EST5EDT,M3.2.0,M11.1.0';

/// Puts this machine in [zone] until the test is over, as a flight does with a
/// phone. The app reads its zone through [DateTime], which nothing in Dart can
/// change, so this asks the C library to.
void flyTo(String zone) {
  final before = _zone();
  _setZone(zone);
  addTearDown(() => _setZone(before));
}

final _c = DynamicLibrary.process();
typedef _Text = Pointer<Uint8>;

final _malloc = _c.lookupFunction<_Text Function(Size), _Text Function(int)>(
  'malloc',
);
final _free = _c.lookupFunction<Void Function(_Text), void Function(_Text)>(
  'free',
);

T _withText<T>(String s, T Function(_Text) use) {
  final bytes = [...utf8.encode(s), 0];
  final text = _malloc(bytes.length);
  try {
    text.asTypedList(bytes.length).setAll(0, bytes);
    return use(text);
  } finally {
    _free(text);
  }
}

String? _zone() => _withText('TZ', (name) {
  final value = _c.lookupFunction<_Text Function(_Text), _Text Function(_Text)>(
    'getenv',
  )(name);
  if (value == nullptr) return null;
  var length = 0;
  while (value[length] != 0) {
    length++;
  }
  return utf8.decode(value.asTypedList(length));
});

void _setZone(String? zone) {
  _withText('TZ', (name) {
    if (zone == null) {
      _c.lookupFunction<Int32 Function(_Text), int Function(_Text)>('unsetenv')(
        name,
      );
      return;
    }
    _withText(
      zone,
      (value) =>
          _c.lookupFunction<
            Int32 Function(_Text, _Text, Int32),
            int Function(_Text, _Text, int)
          >('setenv')(name, value, 1),
    );
  });
  _c.lookupFunction<Void Function(), void Function()>('tzset')();
}
