import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'usability_helpers.dart';
import 'widget_helpers.dart';

// One wrong tap must never cost you anything: whatever takes something away
// asks first or can be undone, and Undo brings back all of it.
void main() {
  setUpAll(loadFont);

  /// Everything saved, one line for each row. Without the stamp of when a row
  /// was last touched, which Undo may well move on.
  Future<List<String>> saved(World w) async => [
    for (final table in w.repo.db.allTables)
      for (final row in await w.repo.db.select(table).get())
        '${table.actualTableName}: $row'.replaceAll(
          RegExp(r'updatedAt: [^,)]*'),
          '',
        ),
  ]..sort();

  Finder saying(String label) => find.bySemanticsLabel(RegExp(label));

  final actions = <String, Future<void> Function(World)>{
    'deleting an entry': (w) async {
      final all = await w.repo.entriesOn(World.today);
      await w.go('/entry/${all.firstWhere((e) => e.note != null).id}');
      await w.tap(find.byTooltip('Delete entry'));
    },
    'deleting a tracker': (w) async {
      await w.go('/trackers');
      await w.tap(find.byTooltip('Edit or delete Coffee'));
      await w.tapText('Delete');
    },
    'deleting a tracker from its form': (w) async {
      await w.go('/tracker/meals');
      await w.tapText('Delete tracker');
    },
    'removing a usual': (w) async {
      await w.go('/tracker/meals');
      await w.tap(find.byTooltip('Remove Breakfast'));
    },
    'throwing away an unfinished form': (w) =>
        w.tap(find.byTooltip('Throw away').first),
    'deleting an answer': (w) async {
      await w.go('/explain');
      await w.tap(find.byTooltip('Delete this answer').first);
    },
    'deleting a medicine': (w) async {
      final all = await w.medicines.medicines();
      final m = all.firstWhere((m) => m.name == 'Antibiotic');
      await w.go('/medicine/${m.id}');
      await w.tapText('Delete');
    },
    'removing a dose taken when needed': (w) async {
      await w.go('/medicines');
      await w.tap(saying('^Change Ibuprofen'));
      await w.tapText('Remove this dose');
    },
    'clearing the mark of a dose': (w) async {
      await w.go('/medicines');
      await w.tap(saying('^Change Iron'));
      await w.tapText('Clear the mark');
    },
  };
  for (final MapEntry(key: name, value: act) in actions.entries) {
    testWidgets('$name can be undone', (tester) async {
      final semantics = tester.ensureSemantics();
      final w = await World.open(tester);
      final before = await saved(w);
      await act(w);
      expect(await saved(w), isNot(before), reason: 'nothing was taken away');
      final undo = find.widgetWithText(SnackBarAction, 'Undo');
      expect(undo.hitTestable(), findsOneWidget);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(await saved(w), before);
      semantics.dispose();
    });
  }

  testWidgets('deleting for good asks first, and can still be undone', (
    tester,
  ) async {
    final w = await World.open(tester);
    final before = await saved(w);
    Future<void> ask() async {
      await w.go('/trackers');
      await w.tap(find.byTooltip('Edit or bring back Smoke'));
      await w.tapText('Delete for good');
      expect(find.text('Delete Smoke for good?'), findsOneWidget);
    }

    await ask();
    await w.tapText('Cancel');
    expect(await saved(w), before);

    // Neither does a tap beside the question count as yes.
    await ask();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(await saved(w), before);

    await ask();
    await w.tapText('Delete for good');
    expect(await saved(w), isNot(before));
    await tester.tap(find.widgetWithText(SnackBarAction, 'Undo'));
    await tester.pumpAndSettle();
    expect(await saved(w), before);
  });
}
