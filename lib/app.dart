import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'domain/day.dart';
import 'domain/explain.dart';
import 'ui/add_screen.dart';
import 'ui/connect_screen.dart';
import 'ui/data_screen.dart';
import 'ui/entry_screen.dart';
import 'ui/explain_screen.dart';
import 'ui/health_privacy.dart';
import 'ui/health_providers.dart';
import 'ui/home_screen_link.dart';
import 'ui/medicine_form.dart';
import 'ui/medicine_providers.dart';
import 'ui/medicines_screen.dart';
import 'ui/phone_week.dart';
import 'ui/providers.dart';
import 'ui/score_screen.dart';
import 'ui/sleep_screen.dart';
import 'ui/theme.dart';
import 'ui/today_screen.dart';
import 'ui/tracker_form.dart';
import 'ui/trackers_screen.dart';
import 'ui/trends_screen.dart';

class EverybitApp extends ConsumerStatefulWidget {
  const EverybitApp({super.key});

  @override
  ConsumerState<EverybitApp> createState() => _EverybitAppState();
}

class _EverybitAppState extends ConsumerState<EverybitApp>
    with WidgetsBindingObserver {
  late final GoRouter _router = _buildRouter();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Fitbit data follows in the background. No screen waits for it.
    ref.read(healthSyncProvider);
    followReminders(ref, () {
      if (_router.state.uri.path != '/medicines') {
        _router.push('/medicines');
      } else {
        // A calendar or question over Medicines is about the day shown before.
        _router.routerDelegate.navigatorKey.currentState?.popUntil(
          (r) => r.settings is Page,
        );
      }
    });
  }

  /// The first day of the week goes by the country set on the phone.
  @override
  void didChangeLocales(List<Locale>? locales) => setState(() {});

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'Everybit',
    debugShowCheckedModeBanner: false,
    theme: everybitTheme(Brightness.light),
    darkTheme: everybitTheme(Brightness.dark),
    routerConfig: _router,
    localizationsDelegates: [
      PhoneWeek(WidgetsBinding.instance.platformDispatcher.locale.countryCode),
    ],
    builder: (context, child) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final icons = dark ? Brightness.light : Brightness.dark;
      return AnnotatedRegion(
        // Screens without an app bar would get a grey strip at the top.
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: icons,
          statusBarBrightness: Theme.of(context).brightness,
          systemNavigationBarColor: Theme.of(context).colorScheme.surface,
          systemNavigationBarIconBrightness: icons,
        ),
        child: HomeScreenLink(router: _router, child: child!),
      );
    },
  );
}

GoRouter _buildRouter() => GoRouter(
  initialLocation: '/today',
  routes: [
    StatefulShellRoute.indexedStack(
      builder: (_, _, shell) => _Home(shell),
      branches: [
        for (final (path, screen) in const [
          ('/today', TodayScreen()),
          ('/trends', TrendsScreen()),
          ('/trackers', TrackersScreen()),
          ('/data', DataScreen()),
        ])
          StatefulShellBranch(
            routes: [GoRoute(path: path, builder: (_, _) => screen)],
          ),
      ],
    ),
    GoRoute(path: '/add', builder: (_, _) => const AddScreen()),
    GoRoute(
      path: '/log/:tracker',
      builder: (_, s) => EntryScreen.add(
        trackerId: s.pathParameters['tracker']!,
        at: s.extra as Moment?,
      ),
    ),
    GoRoute(
      path: '/entry/:id',
      builder: (_, s) => EntryScreen.edit(entryId: s.pathParameters['id']!),
    ),
    GoRoute(
      path: '/sleep/:day',
      builder: (_, s) =>
          SleepScreen(day: LocalDay.parse(s.pathParameters['day']!)),
    ),
    GoRoute(path: '/score', builder: (_, _) => const ScoreScreen()),
    GoRoute(path: '/tracker', builder: (_, _) => const TrackerForm()),
    GoRoute(
      path: '/tracker/:id',
      builder: (_, s) => TrackerForm(trackerId: s.pathParameters['id']),
    ),
    GoRoute(
      path: '/explain',
      builder: (_, s) => ExplainScreen(topic: s.extra as ExplainTopic?),
    ),
    GoRoute(path: '/connect', builder: (_, _) => const ConnectScreen()),
    GoRoute(
      path: '/health-privacy',
      builder: (_, _) => const HealthPrivacyScreen(),
    ),
    GoRoute(path: '/medicines', builder: (_, _) => const MedicinesScreen()),
    GoRoute(path: '/medicine', builder: (_, _) => const MedicineForm()),
    GoRoute(
      path: '/medicine/:id',
      builder: (_, s) => MedicineForm(medicineId: s.pathParameters['id']),
    ),
  ],
);

class _Home extends ConsumerWidget {
  const _Home(this.shell);
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(todayPageProvider);
    final onToday = shell.currentIndex == 0;
    // Held by the scaffold, so that messages with Undo sit above the button
    // and never cover it.
    final button = switch (shell.currentIndex) {
      0 => ('Add', '/add'),
      2 => ('New tracker', '/tracker'),
      _ => null,
    };
    return PopScope(
      // Back goes to Today first, then to where you opened the day from or to a
      // single day, and only then leaves the app.
      canPop: onToday && !ref.read(todayPageProvider.notifier).canGoBack,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (onToday) {
          ref.read(todayPageProvider.notifier).goBack();
        } else {
          shell.goBranch(0);
        }
      },
      child: Scaffold(
        body: SafeArea(child: shell),
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
        floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
        floatingActionButton: button == null
            ? null
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => context.push(button.$2),
                    child: Text(button.$1),
                  ),
                ),
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (i) {
            // Tapping Today again goes on to the week, the month, and back.
            if (i == 0 && onToday) {
              ref.read(todayPageProvider.notifier).showNext();
            }
            shell.goBranch(i, initialLocation: i == shell.currentIndex);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.today_outlined),
              selectedIcon: Icon(Icons.today),
              label: 'Today',
            ),
            NavigationDestination(
              icon: Icon(Icons.show_chart),
              label: 'Trends',
            ),
            NavigationDestination(
              icon: Icon(Icons.checklist),
              label: 'Trackers',
            ),
            NavigationDestination(
              icon: Icon(Icons.lock_outline),
              selectedIcon: Icon(Icons.lock),
              label: 'Data',
            ),
          ],
        ),
      ),
    );
  }
}
