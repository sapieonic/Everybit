import 'dart:ui';

import 'package:everybit/data/database.dart';
import 'package:everybit/data/open_database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/main.dart';
import 'package:flutter_test/flutter_test.dart';

import 'widget_helpers.dart';

void main() {
  /// The usual test window is too low to show a tracker on an empty Today.
  void usePhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Future<Repository> working() async {
    final repo = widgetRepo();
    await repo.addStarters();
    return repo;
  }

  testWidgets('data that can’t be opened is never replaced without asking', (
    tester,
  ) async {
    final asked = <bool>[];
    Future<Repository> open({bool fresh = false}) async {
      asked.add(fresh);
      return fresh ? working() : throw StateError('no key');
    }

    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    usePhone(tester);
    await tester.pumpWidget(Launcher(open: open));
    await tester.pumpAndSettle();
    const problem = 'Everybit can’t open your saved data';
    expect(find.text(problem), findsOneWidget);
    await tap('Try again');
    expect(find.text(problem), findsOneWidget);
    await tap('Start with an empty app');
    expect(find.textContaining('your medicine reminders stop'), findsOneWidget);
    expect(find.textContaining('entries and medicines'), findsOneWidget);
    await tap('Cancel');
    expect(asked, [false, false]);
    await tap('Start with an empty app');
    await tap('Start empty');
    expect(asked, [false, false, true]);
    expect(find.text('Water'), findsOneWidget);
  });

  testWidgets('trying again opens the app when the problem has passed', (
    tester,
  ) async {
    usePhone(tester);
    var tries = 0;
    await tester.pumpWidget(
      Launcher(
        open: ({bool fresh = false}) async =>
            tries++ == 0 ? throw StateError('busy') : working(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Water'), findsOneWidget);
  });

  testWidgets('an app that is too old never offers to start empty', (
    tester,
  ) async {
    await tester.pumpWidget(
      Launcher(
        open: ({bool fresh = false}) async =>
            throw CannotOpenData(const NewerData()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This version of Everybit is too old'), findsOneWidget);
    expect(find.text('Start with an empty app'), findsNothing);
  });
}
