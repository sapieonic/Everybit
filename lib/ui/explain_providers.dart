import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/explain_store.dart';
import '../domain/explain.dart';
import '../domain/explain_question.dart';
import '../domain/explain_reply.dart';
import '../domain/links.dart';
import '../domain/statements.dart';
import '../platform/phone_ai.dart';
import 'providers.dart';

final phoneAiProvider = Provider<PhoneAi>((ref) => GeminiNano());
final explainStoreProvider = Provider(
  (ref) => ExplainStore(
    ref.watch(repositoryProvider).db,
    now: ref.watch(nowProvider),
  ),
);
final explanationsProvider = StreamProvider.autoDispose<List<Explanation>>(
  (ref) => ref.watch(explainStoreProvider).watchAll(),
);

/// What Explain shows for the current question.
sealed class ExplainState {
  const ExplainState();
}

/// Nothing asked yet.
class ExplainIdle extends ExplainState {
  const ExplainIdle();
}

/// The saved data could not be read.
class ExplainUnread extends ExplainState {
  const ExplainUnread(this.question);
  final String question;
}

/// Everything that the app answers by itself.
class ExplainReplied extends ExplainState {
  const ExplainReplied(
    this.question,
    this.reply, {
    this.saved,
    this.isTyped = true,
  });
  final String question;
  final Reply reply;

  /// Null when this answer isn't kept.
  final Explanation? saved;

  /// False after a tap on an Explain button.
  final bool isTyped;
}

/// Counts of doses.
class ExplainDoses extends ExplainState {
  const ExplainDoses(this.question, this.facts);
  final String question;
  final List<ExplainFact> facts;
}

/// An earlier answer.
class ExplainOpened extends ExplainState {
  const ExplainOpened(this.saved);
  final Explanation saved;
}

/// Topics to choose from, with what the AI on the phone is doing about it.
class ExplainChoose extends ExplainState {
  const ExplainChoose(
    this.question,
    this.unclear,
    this.ai, {
    this.problem,
    this.progress,
  });
  final String question;
  final Unclear unclear;
  final Helper ai;
  final PhoneAiProblem? problem;

  /// Null when the download was started somewhere else.
  final DownloadProgress? progress;
}

/// How far the AI on the phone is with choosing a topic.
enum Helper {
  /// Not asked, stopped, or failed.
  none,

  /// Replied, but not with topics from the list. It would say the same again.
  unsure,
  working,
  needsDownload,
  downloading,

  /// Downloaded a moment ago. It still waits for a tap.
  ready,
}

final explainProvider = NotifierProvider.autoDispose<Explain, ExplainState>(
  Explain.new,
);

/// Answers one question at a time. Runs only when a screen asks it to, after a
/// tap, and stops when that screen closes.
class Explain extends Notifier<ExplainState> {
  /// Longer than this, and tapping a topic is quicker.
  static const patience = Duration(seconds: 30);

  /// Raised for every new question, so that an answer that comes too late is
  /// thrown away.
  var _turn = 0;
  StreamSubscription<DownloadProgress>? _download;

  @override
  ExplainState build() {
    final ai = ref.watch(phoneAiProvider);
    ref.onDispose(() {
      _turn++;
      unawaited(_download?.cancel());
      unawaited(ai.cancel());
    });
    return const ExplainIdle();
  }

  /// Answers a question you typed. False when your data could not be read.
  /// A week begins on [firstWeekday], 0 for Sunday to 6 for Saturday.
  Future<bool> askTyped(
    String question, {
    ClockFormat clock = clock24,
    int firstWeekday = DateTime.sunday % 7,
  }) async {
    final turn = _start();
    // Help can't wait for the database.
    if (sortQuestion(question) == QuestionKind.emergency) {
      state = ExplainReplied(question, const Pointed(QuestionKind.emergency));
      return true;
    }
    final store = ref.read(explainStoreProvider);
    final today = ref.read(todayProvider);
    try {
      final reply = replyTo(
        question,
        await store.read(today),
        clock: clock,
        firstWeekday: firstWeekday,
      );
      if (reply is AboutDoses) {
        final facts = await store.doses(
          question,
          today,
          firstWeekday: firstWeekday,
          clock: clock,
        );
        if (turn == _turn) state = ExplainDoses(question, facts);
      } else if (reply is AboutNaps) {
        final topic = await store.naps(question, reply, today, clock: clock);
        if (turn == _turn) _show(question, Said(topic));
      } else if (turn == _turn) {
        if (reply is Unclear) {
          state = ExplainChoose(question, reply, Helper.none);
          unawaited(askAi());
        } else {
          _show(question, reply);
        }
      }
      return true;
    } catch (_) {
      if (turn == _turn) state = ExplainUnread(question);
      return false;
    }
  }

  /// Shows what the app says about the numbers on another screen.
  void explain(ExplainTopic topic) {
    _start();
    _show(topic.question, Said(topic), isTyped: false);
  }

  /// Answers about a topic you tapped.
  void choose(Subject topic) {
    final now = state;
    if (now is! ExplainChoose) return;
    _start();
    final said = now.unclear.about([topic]);
    _show(now.question, Said(said.topic, caveat: said.caveat));
  }

  /// Shows an earlier answer again.
  void open(Explanation x) {
    _start();
    state = ExplainOpened(x);
  }

  void cancel() {
    final now = state;
    if (now is! ExplainChoose) return;
    _start();
    state = ExplainChoose(now.question, now.unclear, Helper.none);
  }

  /// Back to an empty screen, when the answer shown was deleted.
  void clear() {
    _start();
    state = const ExplainIdle();
  }

  int _start() {
    unawaited(_download?.cancel());
    _download = null;
    final now = state;
    if (now is ExplainChoose && now.ai == Helper.working) {
      unawaited(ref.read(phoneAiProvider).cancel());
    }
    return ++_turn;
  }

  /// Shows a reply at once, and then keeps it if it has numbers.
  void _show(String question, Reply reply, {bool isTyped = true}) {
    final turn = _turn;
    state = ExplainReplied(question, reply, isTyped: isTyped);
    // Kept without its caveat, an answer would seem to say more than it does.
    if (reply is! Said || reply.caveat != null) return;
    if (reply.topic.statements.isEmpty) return;
    ref
        .read(explainStoreProvider)
        .add(reply.topic, ref.read(todayProvider), byAi: reply.chosenByAi)
        .then((saved) {
          if (turn != _turn) return;
          state = ExplainReplied(
            question,
            reply,
            saved: saved,
            isTyped: isTyped,
          );
        })
        // It is on screen, and can be asked again.
        .ignore();
  }

  /// Lets the AI on the phone choose from the topics. Whatever it replies, all
  /// it can do is choose: every sentence comes from the app.
  Future<void> askAi() async {
    final now = state;
    if (now is! ExplainChoose || now.unclear.forAi.isEmpty) return;
    final turn = _start();
    final (question, unclear) = (now.question, now.unclear);
    void show(Helper ai, [PhoneAiProblem? problem]) {
      if (turn == _turn) {
        state = ExplainChoose(question, unclear, ai, problem: problem);
      }
    }

    show(Helper.working);
    final ai = ref.read(phoneAiProvider);
    try {
      switch (await ai.status().timeout(patience)) {
        case PhoneAiStatus.available:
          break;
        case PhoneAiStatus.downloadable:
          return show(Helper.needsDownload);
        case PhoneAiStatus.downloading:
          return show(Helper.downloading);
        case PhoneAiStatus.unsupported:
          return show(Helper.none, PhoneAiProblem.unsupported);
      }
      if (turn != _turn) return;
      final reply = await ai
          .generate(topicPrompt(question, unclear.forAi))
          .timeout(patience);
      if (turn != _turn) return;
      final chosen = readTopics(reply, unclear.forAi);
      if (chosen.isEmpty) return show(Helper.unsure);
      _show(question, unclear.about(chosen));
    } on PhoneAiException catch (e) {
      show(Helper.none, e.problem);
    } catch (_) {
      if (turn == _turn) unawaited(ai.cancel());
      show(Helper.none, PhoneAiProblem.failed);
    }
  }

  /// Asks Android to download its AI, and then waits for a tap.
  void download() {
    final now = state;
    if (now is! ExplainChoose) return;
    final turn = _start();
    void show(Helper ai, {PhoneAiProblem? problem, DownloadProgress? at}) {
      if (turn != _turn) return;
      state = ExplainChoose(
        now.question,
        now.unclear,
        ai,
        problem: problem,
        progress: at,
      );
    }

    show(Helper.downloading, at: (done: 0, total: null));
    _download = ref
        .read(phoneAiProvider)
        .download()
        .listen(
          (p) => show(Helper.downloading, at: p),
          onError: (Object e) => show(
            Helper.needsDownload,
            problem: e is PhoneAiException ? e.problem : PhoneAiProblem.failed,
          ),
          onDone: () => show(Helper.ready),
          cancelOnError: true,
        );
  }
}
