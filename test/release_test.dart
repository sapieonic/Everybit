import 'dart:io';

import 'package:everybit/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// What the Android project promises, read from its files.
void main() {
  const main = 'android/app/src/main';
  String read(String path) => File(path).readAsStringSync();

  // For the food that you ask about. What goes online is in
  // goes_online_test.dart.
  test('a release can go online, and Android backs nothing up', () {
    expect(
      read('android/app/src/release/AndroidManifest.xml'),
      contains(
        '<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" '
        'tools:node="remove"/>',
      ),
    );
    final app = read('$main/AndroidManifest.xml');
    expect(app, contains('android:name="android.permission.INTERNET"/>'));
    expect(app, contains('android:usesCleartextTraffic="false"'));
    expect(app, contains('android:allowBackup="false"'));
  });

  for (final brightness in Brightness.values) {
    test('the widget has the colours of the app, ${brightness.name}', () {
      final night = brightness == Brightness.dark ? '-night' : '';
      final xml = read('$main/res/values$night/colors.xml');
      Color named(String name) => Color(
        int.parse(
          'FF${RegExp('name="$name">#(\\w{6})<').firstMatch(xml)![1]}',
          radix: 16,
        ),
      );
      final theme = everybitTheme(brightness);
      final p = theme.extension<Palette>()!;
      final scheme = theme.colorScheme;
      expect(
        {
          for (final n in [
            'launch_background', 'widget_page', 'widget_ink', 'widget_soft', //
            'widget_tint', 'widget_soft_on_tint', 'widget_main',
            'widget_on_main',
          ])
            n: named(n),
        },
        {
          'launch_background': scheme.surface,
          'widget_page': p.card,
          'widget_ink': scheme.onSurface,
          'widget_soft': p.soft,
          'widget_tint': p.tint,
          'widget_soft_on_tint': p.softOnTint,
          'widget_main': scheme.primary,
          'widget_on_main': scheme.onPrimary,
        },
      );
    });
  }
}
