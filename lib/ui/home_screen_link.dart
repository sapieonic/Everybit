import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/home_screen_store.dart';
import '../domain/home_screen.dart';
import '../platform/home_screen.dart';
import 'providers.dart';

/// The widget on the phone's home screen. Null where there is none, as in
/// tests. Set in main.dart.
final homeScreenProvider = Provider<HomeScreen?>((ref) => null);

/// Keeps the widget up to date for as long as the app is open. The one place
/// that watches for changes, wherever they come from: a screen, a sync, a
/// restored backup, or a save in the background.
final homeScreenUpdatesProvider = Provider<void>((ref) {
  final screen = ref.watch(homeScreenProvider);
  if (screen == null) return;
  final store = HomeScreenStore(ref.watch(repositoryProvider));
  final now = ref.watch(nowProvider);

  var last = Future<void>.value();
  void show() => last = last.then((_) async {
    try {
      await screen.show(() => store.content(now()));
    } catch (_) {
      // The widget keeps what it had. The next change tries again.
    }
  });

  // A sync makes many changes in a row. Waiting for a pause could take long,
  // so this shows the first ones soon and then the rest.
  Timer? soon;
  final changes = store.changes.listen(
    (_) => soon ??= Timer(const Duration(milliseconds: 300), () {
      soon = null;
      show();
    }),
  );
  ref.onDispose(() {
    changes.cancel();
    soon?.cancel();
  });
  ref.listen(todayProvider, (_, _) => show());
  show();
});

/// Opens Add for the day that Today shows, after a tap outside the app.
void openAdd(GoRouter router) {
  final open = router.routerDelegate.currentConfiguration;
  // An Add that is already open may be for another day or time, or have a
  // calendar over it. So this tap gets a new one. Anything else stays open
  // underneath, with what was typed in it.
  if (open.isNotEmpty && open.last.matchedLocation == '/add') {
    router.pushReplacement('/add');
  } else {
    router.push('/add');
  }
}

/// Opens the form of a tracker, after a tap outside the app. If it is open
/// already with something typed in it, it stays as it is.
void openForm(GoRouter router, String trackerId, Object? shown) {
  final path = '/log/$trackerId';
  final open = router.routerDelegate.currentConfiguration;
  if (open.isEmpty || open.last.matchedLocation != path) {
    router.push(path, extra: shown);
    return;
  }
  // A calendar or question over it closes.
  var typed = false;
  router.routerDelegate.navigatorKey.currentState?.popUntil((r) {
    if (r.settings is! Page) return false;
    typed = r is ModalRoute && r.popDisposition == RoutePopDisposition.doNotPop;
    return true;
  });
  if (!typed) router.pushReplacement(path, extra: shown);
}

/// Opens the right screen after a tap on the widget, and never throws away
/// something half typed.
class HomeScreenLink extends ConsumerStatefulWidget {
  const HomeScreenLink({super.key, required this.router, required this.child});
  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<HomeScreenLink> createState() => _HomeScreenLinkState();
}

class _HomeScreenLinkState extends ConsumerState<HomeScreenLink> {
  StreamSubscription<HomeScreenTarget>? _opens;

  @override
  void initState() {
    super.initState();
    // Not before the first screen is there to open something over.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _opens = ref
          .read(homeScreenProvider)
          ?.opens
          .listen(_open, onError: (_) {});
    });
  }

  @override
  void dispose() {
    _opens?.cancel();
    super.dispose();
  }

  void _open(HomeScreenTarget target) {
    final router = widget.router;
    final navigator = router.routerDelegate.navigatorKey.currentState;
    if (navigator == null) return;
    // The widget is about today, whatever you looked at last.
    ref.read(todayPageProvider.notifier).openDay(ref.read(todayProvider));
    switch (target) {
      case HomeScreenTarget.today:
        // Stops at a form with something typed in it, which stays open.
        navigator.popUntil(
          (r) =>
              r.isFirst ||
              r is ModalRoute &&
                  r.popDisposition == RoutePopDisposition.doNotPop,
        );
        if (!navigator.canPop()) router.go('/today');
      case HomeScreenTarget.add:
        openAdd(router);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(homeScreenUpdatesProvider);
    return widget.child;
  }
}
