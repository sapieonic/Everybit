import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/explain_store.dart';
import '../domain/explain.dart';
import '../domain/explain_check.dart';
import '../domain/explain_question.dart';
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

/// The question is not for an AI.
class ExplainPointed extends ExplainState {
  const ExplainPointed(this.question, this.kind);
  final String question;
  final QuestionKind kind;
}

/// Nothing was recorded that could answer the question.
class ExplainNoFacts extends ExplainState {
  const ExplainNoFacts(this.question);
  final String question;
}

/// The other states all have a [topic], whose facts are always shown.
sealed class ExplainAsked extends ExplainState {
  const ExplainAsked(this.topic);
  final ExplainTopic topic;
}

class ExplainWorking extends ExplainAsked {
  const ExplainWorking(super.topic);
}

class ExplainAnswered extends ExplainAsked {
  const ExplainAnswered(super.topic, this.saved, {this.leftOut = 0});
  final Explanation saved;

  /// Facts that did not fit.
  final int leftOut;
}

/// The AI's words did not pass the check, twice.
class ExplainRefused extends ExplainAsked {
  const ExplainRefused(super.topic, this.why);
  final AnswerProblem why;
}

class ExplainFailed extends ExplainAsked {
  const ExplainFailed(super.topic, this.why);
  final PhoneAiProblem why;
}

/// The phone can do it, once its AI is downloaded.
class ExplainNeedsDownload extends ExplainAsked {
  const ExplainNeedsDownload(super.topic, {this.problem});

  /// Why the last try failed.
  final PhoneAiProblem? problem;
}

class ExplainDownloading extends ExplainAsked {
  const ExplainDownloading(super.topic, {this.progress});

  /// Null when the download was started somewhere else.
  final DownloadProgress? progress;
}

/// Downloaded a moment ago. The AI still waits for a tap.
class ExplainReady extends ExplainAsked {
  const ExplainReady(super.topic);
}

final explainProvider = NotifierProvider.autoDispose<Explain, ExplainState>(
  Explain.new,
);

/// Answers one question at a time. Runs only when a screen asks it to, after a
/// tap, and stops when that screen closes.
class Explain extends Notifier<ExplainState> {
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

  /// Asks a question you typed, and finds the facts for it.
  Future<void> askTyped(String question) async {
    final turn = _start();
    final kind = sortQuestion(question);
    if (kind != QuestionKind.ok) {
      state = ExplainPointed(question, kind);
      return;
    }
    if (isGeneralQuestion(question)) {
      return _answer(ExplainTopic(question: question, facts: const []), turn);
    }
    final facts = await ref
        .read(explainStoreProvider)
        .factsFor(question, ref.read(todayProvider));
    if (turn != _turn) return;
    if (facts.isEmpty) {
      state = ExplainNoFacts(question);
      return;
    }
    await _answer(ExplainTopic(question: question, facts: facts), turn);
  }

  /// Asks about facts that another screen worked out, or tries again.
  Future<void> ask(ExplainTopic topic) async {
    final turn = _start();
    final kind = sortQuestion(topic.question);
    if (kind != QuestionKind.ok) {
      state = ExplainPointed(topic.question, kind);
    } else if (topic.facts.isEmpty && !isGeneralQuestion(topic.question)) {
      state = ExplainNoFacts(topic.question);
    } else {
      await _answer(topic, turn);
    }
  }

  /// Shows an earlier answer again.
  void open(Explanation x) {
    _start();
    state = ExplainAnswered(
      ExplainTopic(question: x.question, facts: decodeFacts(x.facts)),
      x,
    );
  }

  Future<void> cancel() async {
    final now = state;
    if (now is! ExplainWorking) return;
    _start();
    state = ExplainFailed(now.topic, PhoneAiProblem.cancelled);
  }

  /// Back to an empty screen, when the answer shown was deleted.
  void clear() {
    _start();
    state = const ExplainIdle();
  }

  int _start() {
    unawaited(_download?.cancel());
    _download = null;
    if (state is ExplainWorking) unawaited(ref.read(phoneAiProvider).cancel());
    return ++_turn;
  }

  Future<void> _answer(ExplainTopic topic, int turn) async {
    state = ExplainWorking(topic);
    final result = await _try(topic, turn);
    if (turn == _turn) state = result;
  }

  Future<ExplainState> _try(ExplainTopic topic, int turn) async {
    final ai = ref.read(phoneAiProvider);
    final store = ref.read(explainStoreProvider);
    try {
      switch (await ai.status()) {
        case PhoneAiStatus.available:
          break;
        case PhoneAiStatus.downloadable:
          return ExplainNeedsDownload(topic);
        case PhoneAiStatus.downloading:
          return ExplainDownloading(topic);
        case PhoneAiStatus.unsupported:
          return ExplainFailed(topic, PhoneAiProblem.unsupported);
      }
      var budget = promptBudget;
      AnswerProblem? last;
      var attempt = 0;
      // Turned away once, the AI gets one more try.
      while (attempt < 2) {
        if (turn != _turn) return ExplainFailed(topic, .cancelled);
        final prompt = buildPrompt(topic, budget: budget, last: last);
        final String answer;
        try {
          answer = tidyAnswer(await ai.generate(prompt.text, attempt: attempt));
        } on PhoneAiException catch (e) {
          // Some scripts take far more room than English does.
          if (e.problem == .tooLong && prompt.facts.length > 1) {
            budget = budget ~/ 2;
            continue;
          }
          if (e.problem == .cutOff) {
            last = .shape;
            attempt++;
            continue;
          }
          rethrow;
        }
        if (turn != _turn) return ExplainFailed(topic, .cancelled);
        last = checkAnswer(
          answer,
          question: topic.question,
          facts: prompt.facts,
        );
        if (last == null) {
          final saved = await store.add(
            question: topic.question,
            answer: answer,
            facts: prompt.facts,
          );
          return ExplainAnswered(
            ExplainTopic(question: topic.question, facts: prompt.facts),
            saved,
            leftOut: topic.facts.length - prompt.facts.length,
          );
        }
        attempt++;
      }
      return ExplainRefused(topic, last!);
    } on PhoneAiException catch (e) {
      return ExplainFailed(topic, e.problem);
    } catch (_) {
      return ExplainFailed(topic, PhoneAiProblem.failed);
    }
  }

  /// Asks Android to download its AI, and then waits for a tap.
  void download() {
    final now = state;
    if (now is! ExplainAsked) return;
    final topic = now.topic;
    final turn = _start();
    state = ExplainDownloading(topic, progress: (done: 0, total: null));
    void done(ExplainState result) {
      if (turn == _turn) state = result;
    }

    _download = ref
        .read(phoneAiProvider)
        .download()
        .listen(
          (p) => done(ExplainDownloading(topic, progress: p)),
          onError: (Object e) => done(
            ExplainNeedsDownload(
              topic,
              problem: e is PhoneAiException ? e.problem : .failed,
            ),
          ),
          onDone: () => done(ExplainReady(topic)),
          cancelOnError: true,
        );
  }
}
