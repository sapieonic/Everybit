import 'package:material_ui/material_ui.dart';

import 'health_words.dart';
import 'theme.dart';

/// Says what is read from Health Connect and what happens to it. Android also
/// links here from its own permission screens.
class HealthPrivacyScreen extends StatelessWidget {
  const HealthPrivacyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget part(String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(title, style: text.titleMedium)),
          const SizedBox(height: 4),
          Text(body, style: text.bodyMedium),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Your health data')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            part(
              'It stays on this phone',
              'Everybit has no internet permission, no account and no ads. '
                  'What it reads is kept in a locked database on this phone, '
                  'and is never sent anywhere. Only what the home screen '
                  'widget shows, today’s sleep and steps, is also kept '
                  'unlocked in the app’s private storage.',
            ),
            part(
              'Everybit only reads',
              'It never changes, adds or deletes anything in Health Connect.',
            ),
            part(
              'What it is for',
              'To show your days, nights and trends next to what you log '
                  'yourself. Nothing else.',
            ),
            Semantics(
              header: true,
              child: Text('What it can read', style: text.titleMedium),
            ),
            const SizedBox(height: 4),
            Text('Only the kinds you allow:', style: text.bodyMedium),
            const SizedBox(height: 8),
            for (final kinds in kindGroups.values)
              for (final k in kinds)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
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
                    style: text.bodyMedium,
                  ),
                ),
            const SizedBox(height: 12),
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
