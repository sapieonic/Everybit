import 'package:material_ui/material_ui.dart';

import 'common.dart';
import 'health_words.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// Says what is read from Health Connect and what happens to it. Android also
/// links here from its own permission screens.
class HealthPrivacyScreen extends StatelessWidget {
  const HealthPrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget part(String title, String body) => PlainCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(title, style: text.titleMedium),
          ),
          const SizedBox(height: 4),
          Text(body),
        ],
      ),
    );
    const gap = SizedBox(height: TileGrid.gap);
    return Scaffold(
      appBar: AppBar(title: const FittedTitle('Your health data')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(sides, 4, sides, 24),
          children: [
            part(
              'It stays on this phone',
              'What Everybit reads from Health Connect is kept in a locked '
                  'database on this phone, and is never sent anywhere. Only '
                  'what the home screen widget shows, today’s sleep and steps, '
                  'is also kept unlocked in the app’s private storage.\n\n'
                  'There is no account, and there are no ads. Everybit goes '
                  'online for one thing only, and only if this copy was made '
                  'with an AI service: to estimate the calories of food, it '
                  'sends that service the photo and the words you typed for '
                  'it, and nothing else from the app. It asks you before the '
                  'first time.',
            ),
            gap,
            part(
              'Everybit only reads',
              'It never changes, adds or deletes anything in Health Connect.',
            ),
            gap,
            part(
              'What it is for',
              'To show your days, nights and trends next to what you log '
                  'yourself. Nothing else.',
            ),
            const SectionTitle(
              'What it can read',
              detail: 'Only the kinds you allow:',
            ),
            RowsCard(
              rows: [
                for (final kinds in kindGroups.values)
                  for (final k in kinds)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          TrackerIcon.glyph(glyphOfKind(k), size: 40),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: k.label,
                                children: [
                                  TextSpan(
                                    text: '\n${whatIsRead(k)}',
                                    style: text.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
            gap,
            part(
              'You stay in charge',
              'You can switch off any kind in Health Connect at any time. What '
                  'Everybit has already saved stays until you remove the app.',
            ),
          ],
        ),
      ),
    );
  }
}

/// The same page on its own, when Android opens it from a permission screen.
/// It needs no saved data, so it works even when that can't be opened.
class HealthPrivacyApp extends StatelessWidget {
  const HealthPrivacyApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Everybit',
    debugShowCheckedModeBanner: false,
    theme: everybitTheme(Brightness.light),
    darkTheme: everybitTheme(Brightness.dark),
    home: const HealthPrivacyScreen(),
  );
}
