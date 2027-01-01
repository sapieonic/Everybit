import 'package:everybit/backup/backup_service.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/health_store.dart';
import 'package:everybit/data/open_database.dart';
import 'package:everybit/domain/health.dart';
import 'package:everybit/domain/health_connection.dart';

import 'package:everybit/main.dart';
import 'package:everybit/ui/health_privacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers.dart';
import 'usability_helpers.dart';
import 'widget_helpers.dart';

// Data, its dialogs, what the phone allows and the screens for when the app
// can't open, looked at on every kind of phone. What is looked for is in
// `Inspector`.
void main() {
  setUpAll(loadFont);

  group('Data and what it leads to', () {
    sweep([
      page('/data'),
      page('/connect'),
      page('/health-privacy'),
      page('/evening'),
      (
        'a password for a backup, too short',
        (w) async {
          await w.go('/data');
          await w.tapText('Back up');
          await w.tester.enterText(field('Password'), 'short');
          await w.tap(button('Continue'));
        },
      ),
      (
        'the question before a restore',
        (w) async {
          w.files.saved = await w.tester.runAsync(
            () => BackupService(
              w.repo,
              cost: quick,
            ).export('long enough', at: World.at(20, 12)),
          );
          await w.go('/data');
          await w.tapText('Restore a backup');
          await w.tester.enterText(field('Password'), 'long enough');
          await w.tester.tap(button('Open'));
          await w.settleReal(find.text('Replace it all?'));
        },
      ),
    ]);
  });

  group('Data with Fitbit connected', () {
    SourceRecord walk(String app, int hour) => SourceRecord(
      app: app,
      id: '$app $hour',
      kind: HealthKind.steps,
      start: DateTime(2026, 12, 26, hour),
      end: DateTime(2026, 12, 26, hour, 40),
      number: 1200,
    );
    sweep(
      [
        page('/data'),
        (
          'another app to read from',
          (w) async {
            await w.go('/data');
            await w.tapText('Use another app’s data');
          },
        ),
      ],
      contents: Contents.empty,
      before: (w) async {
        w.source
          ..granted = {...HealthKind.values}
          ..put(walk(googleHealthApp, 9))
          ..put(walk('com.google.android.apps.fitness', 11));
        w.source.granted.remove(HealthKind.weight);
        await HealthStore(w.repo.db).saveAccess(
          supported: w.source.supported,
          granted: w.source.granted,
          history: HistoryAccess.off,
        );
      },
    );
  });

  // Whoever comes here is worried about their data, on a phone that may well be
  // full or old.
  for (final setting in settings) {
    testWidgets('what you see when the app can’t open is easy to use on a '
        '$setting', (tester) async {
      final semantics = tester.ensureSemantics();
      useSetting(tester, setting);
      final inspector = Inspector(tester);
      Future<void> open(Object error) async {
        await tester.pumpWidget(
          Launcher(
            key: UniqueKey(),
            open: ({bool fresh = false}) async => throw error,
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(Exception('disk full'));
      expect(find.byType(CannotOpenScreen), findsOneWidget);
      await inspector.look('the app can’t open');
      final fresh = find.text('Start with an empty app');
      await tester.ensureVisible(fresh);
      await tester.tap(fresh);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await inspector.look('the question before an empty app');

      await open(CannotOpenData(const NewerData()));
      expect(find.byType(TooOldScreen), findsOneWidget);
      await inspector.look('the app is too old');

      await tester.pumpWidget(const HealthPrivacyApp());
      await tester.pumpAndSettle();
      await inspector.look('about health data, from the settings of the phone');
      semantics.dispose();
      inspector.expectNone();
    });
  }
}
