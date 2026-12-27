import 'package:everybit/ui/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('a number stays with its word, and nothing else is glued', () {
    String shown(String line) => keepWhole(line).replaceAll('\u00a0', '_');
    expect(shown('Mood 5, slept 8 h 38 min'), 'Mood 5, slept 8_h_38_min');
    expect(shown('7 of 8'), '7_of_8');
    expect(shown('Water, 250 ml'), 'Water, 250_ml');
    expect(shown('Last Mon–Thu: 1.67 L'), 'Last Mon–Thu: 1.67_L');
    expect(shown('Lots of tea'), 'Lots of tea');
  });

  testWidgets('one column goes by the room there is for text', (tester) async {
    Future<bool> one(double width, double scale) async {
      late bool result;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: Size(width, 800),
            textScaler: TextScaler.linear(scale),
          ),
          child: Builder(
            builder: (context) {
              result = oneColumn(context);
              return const SizedBox();
            },
          ),
        ),
      );
      return result;
    }

    expect(await one(320, 1), isFalse);
    expect(await one(360, 1.15), isFalse);
    expect(await one(360, 1.3), isTrue);
    expect(await one(390, 1.3), isFalse);
    expect(await one(412, 1.5), isTrue);
  });
}
