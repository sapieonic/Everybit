import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/database.dart';
import '../data/explain_store.dart';
import '../domain/explain.dart';
import '../domain/explain_check.dart';
import '../domain/explain_question.dart';
import '../domain/explain_words.dart';
import '../domain/links.dart';
import '../domain/meanings.dart';
import '../domain/week_facts.dart';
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

/// The question is not for an AI, and has no numbers either.
class ExplainPointed extends ExplainState {
  const ExplainPointed(this.question, this.kind);
  final String question;
  final QuestionKind kind;
}

/// The question asked what a word means.
class ExplainMeaning extends ExplainState {
  const ExplainMeaning(this.question, this.meaning);
  final String question;
  final Meaning meaning;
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

/// Numbers that the AI is not asked about.
class ExplainPlain extends ExplainAsked {
  const ExplainPlain(
    super.topic,
    this.why, {
    this.title = '',
    this.detail = '',
  });
  final PlainReason why;

  /// For [PlainReason.notCompared]: what is missing.
  final String title, detail;
}

class ExplainWorking extends ExplainAsked {
  const ExplainWorking(super.topic);
}

class ExplainAnswered extends ExplainAsked {
  const ExplainAnswered(
    super.topic,
    this.saved, {
    this.leftOut = 0,
    this.kept = const [],
  });
  final Explanation saved;

  /// Facts that the AI must not see, such as your notes.
  final List<ExplainFact> kept;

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

  /// Answers a question you typed. Most of the ways to do that need no AI.
  Future<void> askTyped(String question, {ClockFormat clock = clock24}) async {
    final turn = _start();
    // Help can't wait for the database.
    if (sortQuestion(question) == QuestionKind.emergency) {
      state = ExplainPointed(question, QuestionKind.emergency);
      return;
    }
    final store = ref.read(explainStoreProvider);
    final today = ref.read(todayProvider);
    final kind = await store.sort(question);
    if (turn != _turn) return;
    final Found found;
    switch (kind) {
      case QuestionKind.emergency ||
          QuestionKind.doctor ||
          QuestionKind.offTopic:
        state = ExplainPointed(question, kind);
        return;
      case QuestionKind.meaning:
        state = ExplainMeaning(question, meaningOf(question)!);
        return;
      case QuestionKind.doses:
        found = await store.dosesFor(question, today);
      case QuestionKind.numbers:
        found = await store.factsFor(question, today, clock: clock);
    }
    if (turn != _turn) return;
    final topic = ExplainTopic(question: question, facts: found.facts);
    if (found.plain case final why?) {
      state = ExplainPlain(
        topic,
        why,
        title: found.title,
        detail: found.detail,
      );
    } else {
      await _answer(topic, turn);
    }
  }

  /// Asks about facts that the app worked out itself, or tries again.
  ///
  /// The question was written or sorted by the app. It isn't sorted here, or a
  /// tracker called "Healthy lunch" would send you to a doctor.
  Future<void> ask(ExplainTopic topic) => _answer(topic, _start());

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
    if (topic.facts.isEmpty) {
      state = ExplainNoFacts(topic.question);
      return;
    }
    if (isAboutHealth(topic.question) ||
        factsForAi(topic.facts).every((f) => f.label == daysCompared)) {
      state = ExplainPlain(topic, PlainReason.health);
      return;
    }
    state = ExplainWorking(topic);
    final result = await _try(topic, turn);
    if (turn == _turn) state = result;
  }

  Future<ExplainState> _try(ExplainTopic topic, int turn) async {
    final ai = ref.read(phoneAiProvider);
    final store = ref.read(explainStoreProvider);
    final given = ExplainTopic(
      question: topic.question,
      facts: factsForAi(topic.facts),
    );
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
        final prompt = buildPrompt(given, budget: budget, last: last);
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
            leftOut: given.facts.length - prompt.facts.length,
            kept: [
              for (final f in topic.facts)
                if (!given.facts.contains(f)) f,
            ],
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
