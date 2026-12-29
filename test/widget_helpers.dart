import 'dart:io';

import 'package:drift/drift.dart' show DatabaseConnection, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:everybit/data/database.dart';
import 'package:everybit/data/repository.dart';
import 'package:everybit/domain/day.dart';
import 'package:everybit/domain/health.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The app's own font. Without it, every letter is a square in tests, and
/// nothing can be said about what fits.
Future<void> loadFont() =>
    (FontLoader('Lexend')..addFont(
          File('assets/fonts/Lexend.ttf')
              .readAsBytes()
              .then((b) => ByteData.sublistView(b)),
        ))
        .load();

/// An empty database for a test with widgets. Those run on a clock that stands
/// still, and would wait for its streams to close.
Repository widgetRepo({DateTime Function()? now}) {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  return Repository(
    EverybitDatabase(
      DatabaseConnection(
        NativeDatabase.memory(),
        closeStreamsSynchronously: true,
      ),
    ),
    now: now,
  );
}

/// What the Fitbit measured on [day].
Future<void> saveNumbers(
  Repository repo,
  LocalDay day,
  Map<DayMetric, double> numbers,
) => repo.db.batch(
  (b) => b.insertAll(repo.db.healthDays, [
    for (final MapEntry(key: metric, :value) in numbers.entries)
      HealthDay(day: day, metric: metric, value: value),
  ]),
);

Finder button(String text) => find.widgetWithText(FilledButton, text);
Finder field(String label) => find.widgetWithText(TextField, label);

/// Whether some of this text is missing, with "…" in its place.
bool isCut(WidgetTester tester, String text) => tester
    .renderObject<RenderParagraph>(
      find.descendant(of: find.text(text), matching: find.byType(RichText)),
    )
    .didExceedMaxLines;

/// How well two colours can be told apart, from 1 to 21.
double contrast(Color a, Color b) {
  final l = [a.computeLuminance() + .05, b.computeLuminance() + .05]..sort();
  return l.last / l.first;
}
