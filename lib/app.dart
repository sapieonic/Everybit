import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'domain/day.dart';
import 'domain/explain.dart';
import 'ui/add_screen.dart';
import 'ui/body_screen.dart';
import 'ui/calories_screen.dart';
import 'ui/common.dart' show OpenScreen, PageWidth;
import 'ui/connect_screen.dart';
import 'ui/data_screen.dart';
import 'ui/entry_screen.dart';
import 'ui/evening_providers.dart';
import 'ui/evening_screen.dart';
import 'ui/explain_screen.dart';
import 'ui/energy_providers.dart';
import 'ui/food_screen.dart';
import 'ui/health_privacy.dart';
import 'ui/health_providers.dart';
import 'ui/home_screen_link.dart';
import 'ui/medicine_form.dart';
import 'ui/medicine_providers.dart';
import 'ui/medicines_screen.dart';
import 'ui/open_doses_screen.dart';
import 'ui/phone_week.dart';
import 'ui/providers.dart';
import 'ui/quick_log.dart';
import 'ui/score_screen.dart';
import 'ui/sleep_screen.dart';
import 'ui/tab_bar.dart';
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
    // A photo of food that no form came back for.
    ref.read(foodCameraProvider).tidy();
    // Fitbit data follows in the background. No screen waits for it.
    ref.read(healthSyncProvider);
    ref.read(forgetOldProvider);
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
    followEvenings(ref, (tracker) {
      if (tracker == null) return openAdd(_router);
      final isFood = tracker.id == ref.read(foodTrackerProvider).value?.id;
      openForm(
        _router,
        isFood ? '/food' : '/log/${tracker.id}',
        shownMomentOf(ref),
      );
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
    _page('/add', (_) => const AddScreen()),
    _page(
      '/log/:tracker',
      (s) => EntryScreen.add(
        trackerId: s.pathParameters['tracker']!,
        at: s.extra as Moment?,
      ),
    ),
    _page(
      '/entry/:id',
      (s) => EntryScreen.edit(entryId: s.pathParameters['id']!),
    ),
    _page(
      '/sleep/:day',
      (s) => SleepScreen(day: LocalDay.parse(s.pathParameters['day']!)),
    ),
    _page('/calories', (_) => const CaloriesScreen()),
    _page('/food', (s) => FoodScreen.add(at: s.extra as Moment?)),
    _page(
      '/meal/:id',
      (s) => FoodScreen.edit(entryId: s.pathParameters['id']!),
    ),
    _page('/body', (_) => const BodyScreen()),
    _page('/score', (_) => const ScoreScreen()),
    _page('/tracker', (_) => const TrackerForm()),
    _page(
      '/tracker/:id',
      (s) => TrackerForm(trackerId: s.pathParameters['id']),
    ),
    _page('/explain', (s) => ExplainScreen(topic: s.extra as ExplainTopic?)),
    _page('/connect', (_) => const ConnectScreen()),
    _page('/health-privacy', (_) => const HealthPrivacyScreen()),
    _page('/evening', (_) => const EveningScreen()),
    _page('/medicines', (_) => const MedicinesScreen()),
    _page('/open-doses', (_) => const OpenDosesScreen()),
    _page('/medicine', (_) => const MedicineForm()),
    _page(
      '/medicine/:id',
      (s) => MedicineForm(medicineId: s.pathParameters['id']),
    ),
  ],
);

GoRoute _page(String path, Widget Function(GoRouterState) screen) => GoRoute(
  path: path,
  builder: (_, s) => PageWidth(child: screen(s)),
);

class _Home extends ConsumerWidget {
  const _Home(this.shell);
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(todayPageProvider);
    final onToday = shell.currentIndex == 0;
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
        body: SafeArea(child: PageWidth(child: shell)),
        // Held by the scaffold, so that messages with Undo sit above the
        // button and never cover it.
        floatingActionButtonLocation: const InTabBar(),
        floatingActionButtonAnimator: FloatingActionButtonAnimator.noAnimation,
        floatingActionButton: AddButton(onPressed: () => context.open('/add')),
        bottomNavigationBar: TabBarWithGap(
          selected: shell.currentIndex,
          onSelected: (i) {
            // Tapping Today again goes on to the week, the month, and back.
            if (i == 0 && onToday) {
              ref.read(todayPageProvider.notifier).showNext();
            }
            shell.goBranch(i, initialLocation: i == shell.currentIndex);
          },
          tabs: const [
            (Icons.today_outlined, Icons.today, 'Today'),
            (Icons.insights_rounded, Icons.insights_rounded, 'Trends'),
            (Icons.checklist_rounded, Icons.checklist_rounded, 'Trackers'),
            (Icons.lock_outline_rounded, Icons.lock_rounded, 'Data'),
          ],
        ),
      ),
    );
  }
}
