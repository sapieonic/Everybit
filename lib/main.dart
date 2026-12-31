import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/open_database.dart';
import 'data/repository.dart';
import 'platform/background.dart';
import 'platform/home_screen.dart';
import 'platform/key_store.dart';
import 'ui/home_screen_link.dart';
import 'ui/health_privacy.dart';
import 'ui/providers.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const homeScreen = AndroidHomeScreen();
  homeScreen.start().ignore();
  runApp(const Launcher(homeScreen: homeScreen));
}

/// Started by HealthPrivacyActivity instead of [main], when Android's permission
/// screens ask what Everybit does with health data.
@pragma('vm:entry-point')
void healthPrivacyMain() => runApp(const HealthPrivacyApp());

/// Opens the database, then shows the app. If the saved data can't be
/// unlocked, it says so instead of starting empty.
class Launcher extends StatefulWidget {
  const Launcher({super.key, this.open = openOnPhone, this.homeScreen});

  /// Opens the saved data, or starts an empty app when [fresh]. Tests replace
  /// it.
  final Future<Repository> Function({bool fresh}) open;

  /// The widget on the phone's home screen.
  final HomeScreen? homeScreen;

  static Future<Repository> openOnPhone({bool fresh = false}) async {
    final folder = await getApplicationSupportDirectory();
    final open = fresh ? startFresh : openEverybit;
    final repo = Repository(await open(folder, PhoneKeyStore()));
    await repo.addStarters();
    // If tidying up fails, as with a full phone, your entries are still fine.
    await repo.clearOutTrackers().onError((_, _) {});
    refreshAfterBackgroundSaves(repo.db);
    return repo;
  }

  @override
  State<Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<Launcher> {
  late Future<Repository> _opening = widget.open();

  void _retry() => _try(widget.open());

  void _startFresh() => _try(widget.open(fresh: true));

  void _try(Future<Repository> opening) => setState(() {
    // The builder below shows a failure, even one that comes before it listens.
    _opening = opening..ignore();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _opening,
    builder: (context, opened) {
      if (opened.hasData && opened.connectionState == ConnectionState.done) {
        return ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(opened.data!),
            homeScreenProvider.overrideWithValue(widget.homeScreen),
          ],
          child: const EverybitApp(),
        );
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: everybitTheme(Brightness.light),
        darkTheme: everybitTheme(Brightness.dark),
        home: opened.connectionState == ConnectionState.done
            ? switch (opened.error) {
                CannotOpenData(needsNewerApp: true) => const TooOldScreen(),
                _ => CannotOpenScreen(
                  onRetry: _retry,
                  onStartFresh: _startFresh,
                ),
              }
            : const Scaffold(),
      );
    },
  );
}

/// An older version of the app was installed over a newer one. There is nothing
/// to repair and no reason to start empty.
class TooOldScreen extends StatelessWidget {
  const TooOldScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 48, 20, 20),
        children: [
          Text(
            'This version of Everybit is too old',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          const Text(
            'Your data was saved by a newer version, and it is still here. '
            'Install the newer version again to open it. Don’t uninstall '
            'Everybit first, because that deletes your data.',
          ),
        ],
      ),
    ),
  );
}

class CannotOpenScreen extends StatelessWidget {
  const CannotOpenScreen({
    super.key,
    required this.onRetry,
    required this.onStartFresh,
  });
  final VoidCallback onRetry;
  final VoidCallback onStartFresh;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 48, 20, 20),
        children: [
          Text(
            'Everybit can’t open your saved data',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          const Text(
            'Nothing has been deleted. Check that your phone has free space, '
            'then try again. Restarting the phone can help too.\n\n'
            'If it still fails, you can start with an empty app and restore '
            'your last backup from the Data tab. The old file stays on this '
            'phone.',
          ),
          const SizedBox(height: 24),
          FilledButton(onPressed: onRetry, child: const Text('Try again')),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () => _confirm(context),
            child: const Text('Start with an empty app'),
          ),
        ],
      ),
    ),
  );

  Future<void> _confirm(BuildContext context) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        // Or large text on a small phone cuts off what you would lose.
        scrollable: true,
        title: const Text('Start with an empty app?'),
        content: const Text(
          'Your entries and medicines will not show in the app any more, and '
          'your reminders stop. Only a backup brings them back.\n\n'
          'You can’t go back to the old data later, so restart the phone and '
          'try again first.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Start empty'),
          ),
        ],
      ),
    );
    if (sure == true) onStartFresh();
  }
}
