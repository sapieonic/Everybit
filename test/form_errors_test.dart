import 'package:everybit/domain/tracker_type.dart';
import 'package:everybit/ui/form_errors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late FormErrors errors;
  late ScaffoldMessengerState messenger;
  setUp(() => errors = FormErrors());
  tearDown(() => errors.dispose());

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: errors,
            builder: (context, _) {
              messenger = ScaffoldMessenger.of(context);
              return SingleChildScrollView(
                child: Column(
                  children: [
                    TextField(
                      key: errors.keyOf(InputField.name),
                      focusNode: errors.focusOf(InputField.name),
                      onChanged: (_) => errors.clear(InputField.name),
                      decoration: InputDecoration(
                        errorText: errors[InputField.name],
                      ),
                    ),
                    const SizedBox(height: 2000),
                    KeyedSubtree(
                      key: errors.keyOf(InputField.times),
                      child: ErrorLine(errors[InputField.times]),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> fail(WidgetTester tester, InputField? field) async {
    final result = await errors.trySaving<int>(
      messenger,
      () async => throw InvalidValue('Not good', field: field),
    );
    expect(result, isNull);
    await tester.pumpAndSettle();
  }

  testWidgets('stays at its field until you change it', (tester) async {
    await start(tester);
    await fail(tester, InputField.name);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Not good'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(errors.focusOf(InputField.name).hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'Iron');
    await tester.pump();
    expect(find.text('Not good'), findsNothing);
  });

  testWidgets('scrolls to one that is out of sight', (tester) async {
    await start(tester);
    await fail(tester, InputField.times);
    expect(find.text('Not good').hitTestable(), findsOneWidget);
  });

  testWidgets('without a field on the screen it is a message', (tester) async {
    await start(tester);
    for (final field in [null, InputField.goal]) {
      await fail(tester, field);
      expect(find.widgetWithText(SnackBar, 'Not good'), findsOneWidget);
    }
  });

  testWidgets('saving again clears it', (tester) async {
    await start(tester);
    await fail(tester, InputField.name);
    expect(await errors.trySaving(messenger, () async => 1), 1);
    await tester.pump();
    expect(find.text('Not good'), findsNothing);
  });
}
