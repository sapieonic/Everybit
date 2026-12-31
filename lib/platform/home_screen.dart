import 'dart:ui';

import 'package:home_widget/home_widget.dart';

import '../data/home_screen_store.dart';
import '../data/repository.dart';
import '../domain/home_screen.dart';
import 'background.dart';
import 'evening_reminders.dart';
import 'reminder_background.dart' show followInBackground;

/// The widget on the phone's home screen. The rest of the app sees only this,
/// so an iPhone version needs no change elsewhere.
abstract interface class HomeScreen {
  /// Lets the widget log while the app is closed. Called each time the app
  /// starts.
  Future<void> start();

  /// Shows what [content] returns. Without a widget on the home screen it asks
  /// for nothing, and removes what an earlier widget left behind.
  Future<void> show(
    Future<HomeScreenContent> Function() content, {
    HomeScreenNote? note,
  });

  /// Shows only a message, for when the data can't be read.
  Future<void> say(HomeScreenNote note);

  /// Taps that open the app, starting with the one that launched it.
  Stream<HomeScreenTarget> get opens;
}

/// Drawn by `EverybitWidget.kt`.
///
/// Android draws the widget without starting the app, so it must find
/// everything in the phone's plain settings storage (SharedPreferences). That
/// is private to Everybit and never leaves the phone, but it is not locked like
/// the database. So it holds only what [HomeScreenContent] allows, for one day,
/// and only while there is a widget. Android's side deletes it when you remove
/// the last widget, and [_inUse] does so again in case a save was under way.
class AndroidHomeScreen implements HomeScreen {
  const AndroidHomeScreen();

  // The same names as in WidgetState.kt.
  static const _content = 'content';
  static const _note = 'note';
  static const _widget = 'com.sapieonic.everybit.EverybitWidget';

  @override
  Future<void> start() =>
      HomeWidget.registerInteractivityCallback(homeScreenTapped);

  @override
  Future<void> show(
    Future<HomeScreenContent> Function() content, {
    HomeScreenNote? note,
  }) async {
    if (!await _inUse()) return;
    await HomeWidget.saveWidgetData(_content, (await content()).encode());
    if (note != null) await _save(note);
    await _redraw();
  }

  @override
  Future<void> say(HomeScreenNote note) async {
    if (!await _inUse()) return;
    await _save(note);
    await _redraw();
  }

  @override
  Stream<HomeScreenTarget> get opens =>
      HomeWidget.launches(HomeScreenTarget.parse);

  static Future<bool> _inUse() async {
    if ((await HomeWidget.getInstalledWidgets()).isNotEmpty) return true;
    for (final name in [_content, _note]) {
      if (await HomeWidget.getWidgetData<String>(name) != null) {
        await HomeWidget.saveWidgetData<String>(name, null);
      }
    }
    return false;
  }

  static Future<void> _save(HomeScreenNote note) => HomeWidget.saveWidgetData(
    _note,
    note.encode(until: DateTime.now().add(note.stays)),
  );

  static Future<void> _redraw() =>
      HomeWidget.updateWidget(qualifiedAndroidName: _widget);
}

Future<void> _last = Future.value();

/// Android runs this for a tap on the widget, in an isolate of its own, whether
/// or not the app is open. One tap at a time, in order.
@pragma('vm:entry-point')
Future<void> homeScreenTapped(Uri? uri) =>
    _last = _last.then((_) => answerHomeScreen(uri, const AndroidHomeScreen()));

/// Does what the widget asked for, then shows the new numbers and what
/// happened. Never throws: whatever goes wrong is said on the widget. What you
/// log here also counts for the evening reminder.
///
/// The saved data can be out of reach. On a phone that has just restarted,
/// Android passes nothing on until you unlock it once, but its key storage can
/// fail at other times too. Then nothing is saved.
Future<void> answerHomeScreen(
  Uri? uri,
  HomeScreen screen, {
  EveningReminders evening = const PhoneEveningReminders(),
  OpenData open = withSavedData,
  DateTime Function() now = DateTime.now,
}) async {
  final request = HomeScreenRequest.parse(uri);
  if (request == null) return;
  // Once this is set, the change is safe, even if showing it fails.
  HomeScreenNote? done;
  try {
    DartPluginRegistrant.ensureInitialized();
    final opened = await open((db) async {
      final store = HomeScreenStore(Repository(db, now: now));
      done = await store.handle(request);
      try {
        await screen.show(() => store.content(now()), note: done);
      } finally {
        if (done != null) await followInBackground(db, evening, now: now);
      }
      return true;
    });
    if (opened == null) {
      await screen.say(
        const HomeScreenNote.problem('Open Everybit once to get started.'),
      );
    }
  } catch (_) {
    try {
      await screen.say(
        done ??
            HomeScreenNote.problem(switch (request) {
              LogUsual() => 'Not saved. Open Everybit and try again.',
              UndoEntry() => 'Not removed. Open Everybit to remove it.',
              RefreshNumbers() =>
                'Your numbers can’t be read right now. Try opening Everybit.',
            }),
      );
    } catch (_) {
      // The widget itself notices that no answer came, and says so.
    }
  }
}
