import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'data/open_database.dart';
import 'data/repository.dart';
import 'platform/key_store.dart';
import 'ui/providers.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Launcher());
}

/// Opens the database, then shows the app. If the saved data can't be
/// unlocked, it says so instead of starting empty.
class Launcher extends StatefulWidget {
  const Launcher({super.key});

  @override
  State<Launcher> createState() => _LauncherState();
}

class _LauncherState extends State<Launcher> {
  late Future<Repository> _opening = _open();

  static Future<Repository> _open() async {
    final repo = Repository(
      await openEverybit(
        await getApplicationSupportDirectory(),
        PhoneKeyStore(),
      ),
    );
    await repo.addStarters();
    return repo;
  }

  void _retry() => setState(() => _opening = _open());

  Future<void> _startFresh() async {
    await setAsideDatabase(
      await getApplicationSupportDirectory(),
      DateTime.now(),
    );
    if (mounted) _retry();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _opening,
    builder: (context, opened) {
      if (opened.hasData && opened.connectionState == ConnectionState.done) {
        return ProviderScope(
          overrides: [repositoryProvider.overrideWithValue(opened.data!)],
          child: const EverybitApp(),
        );
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: everybitTheme(Brightness.light),
        darkTheme: everybitTheme(Brightness.dark),
        home: opened.connectionState == ConnectionState.done
            ? CannotOpenScreen(onRetry: _retry, onStartFresh: _startFresh)
            : const Scaffold(),
      );
    },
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
            'Nothing has been deleted. Try again first, or restart your '
            'phone.\n\nIf it still fails, you can start with an empty app and '
            'restore your last backup from the Data tab. The old file stays '
            'on this phone.',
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
        title: const Text('Start with an empty app?'),
        content: const Text(
          'Your current entries will not show in the app any more. Only a '
          'backup brings them back.',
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
