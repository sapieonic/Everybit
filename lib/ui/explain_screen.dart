import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../data/database.dart';
import '../domain/explain.dart';
import '../domain/explain_question.dart';
import '../platform/phone_ai.dart';
import 'common.dart';
import 'explain_providers.dart';
import 'providers.dart';
import 'theme.dart';

/// Puts numbers into words with the AI on this phone.
///
/// Opened with a [topic] after a tap on Explain, it answers that at once.
/// Without one, it waits for a question.
class ExplainScreen extends ConsumerStatefulWidget {
  const ExplainScreen({super.key, this.topic});
  final ExplainTopic? topic;

  @override
  ConsumerState<ExplainScreen> createState() => _ExplainScreenState();
}

class _ExplainScreenState extends ConsumerState<ExplainScreen> {
  static const _suggestions = [
    'What changed this week?',
    'Did I sleep differently this week?',
    'What does heart rate variability mean?',
  ];
  static const _fewAnswers = 5;

  final _question = TextEditingController();
  final _scroll = ScrollController();
  bool _allAnswers = false;

  @override
  void initState() {
    super.initState();
    final topic = widget.topic;
    if (topic != null) {
      // Not during a build.
      Future.microtask(() {
        if (mounted) ref.read(explainProvider.notifier).ask(topic);
      });
    }
  }

  @override
  void dispose() {
    _question.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Shows the top of the screen, as every tap changes what is there.
  void _show(void Function(Explain) action) {
    FocusScope.of(context).unfocus();
    action(ref.read(explainProvider.notifier));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _ask(String question) {
    final q = question.trim();
    if (q.isEmpty) {
      return showMessage(
        ScaffoldMessenger.of(context),
        'Write a question first.',
      );
    }
    _question.clear();
    String clock(int m) => formatTime(context, DateTime.utc(2000, 1, 1, 0, m));
    _show((e) => e.askTyped(q, clock: clock));
  }

  Future<void> _delete(Explanation x) async {
    final messenger = ScaffoldMessenger.of(context);
    final undo = await trySaving(
      messenger,
      () => ref.read(explainStoreProvider).delete(x),
    );
    if (undo == null || !mounted) return;
    final now = ref.read(explainProvider);
    if (now is ExplainAnswered && now.saved.id == x.id) {
      ref.read(explainProvider.notifier).clear();
    }
    showMessage(messenger, 'Answer deleted', undo: undo);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(explainProvider);
    final earlier = [
      for (final x
          in ref.watch(explanationsProvider).value ?? const <Explanation>[])
        if (state is! ExplainAnswered || state.saved.id != x.id) x,
    ];
    final text = Theme.of(context).textTheme;
    final idle = state is ExplainIdle;
    const gap = SizedBox(height: 28);
    return Scaffold(
      appBar: AppBar(title: const Text('Explain')),
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            if (idle)
              const Text(
                'Ask about your daily numbers, or what a word means. The AI on '
                'this phone puts your numbers into a few plain sentences, and '
                'only when you ask.',
              )
            else
              ..._result(context, state),
            gap,
            _Heading(idle ? 'Ask something' : 'Ask something else'),
            const SizedBox(height: 12),
            TextField(
              controller: _question,
              minLines: 1,
              maxLines: 3,
              maxLength: 200,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: _ask,
              decoration: InputDecoration(
                labelText: 'Your question',
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: 'Ask',
                  icon: const Icon(Icons.send_outlined),
                  onPressed: () => _ask(_question.text),
                ),
              ),
            ),
            const SizedBox(height: 10),
            for (final s in _suggestions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Tile(title: s, onTap: () => _ask(s)),
              ),
            if (earlier.isNotEmpty) ...[
              const SizedBox(height: 20),
              const _Heading('Earlier answers'),
              for (final x in _allAnswers ? earlier : earlier.take(_fewAnswers))
                ListTile(
                  key: ValueKey(x.id),
                  contentPadding: EdgeInsets.zero,
                  title: Text(x.question),
                  subtitle: Text(
                    formatDate(
                      x.createdAt.toLocal(),
                      now: ref.read(nowProvider)(),
                    ),
                    style: text.bodySmall,
                  ),
                  trailing: IconButton(
                    tooltip: 'Delete this answer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(x),
                  ),
                  onTap: () => _show((e) => e.open(x)),
                ),
              if (!_allAnswers && earlier.length > _fewAnswers)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => setState(() => _allAnswers = true),
                    child: Text('Show all ${earlier.length}'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _result(BuildContext context, ExplainState state) {
    final text = Theme.of(context).textTheme;
    final question = switch (state) {
      ExplainIdle() => '',
      ExplainPointed(:final question) => question,
      ExplainMeaning(:final question) => question,
      ExplainNoFacts(:final question) => question,
      ExplainAsked(:final topic) => topic.question,
    };
    final facts = state is ExplainAsked
        ? state.topic.facts
        : const <ExplainFact>[];
    return [
      Text('You asked', style: text.bodySmall),
      const SizedBox(height: 4),
      Semantics(header: true, child: Text(question, style: text.headlineSmall)),
      const SizedBox(height: 16),
      // Read aloud when it changes.
      Semantics(
        liveRegion: true,
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _outcome(context, state),
        ),
      ),
      if (facts.isNotEmpty) ...[
        const SizedBox(height: 24),
        _Heading(
          state is ExplainAnswered ? 'The numbers it used' : 'The numbers',
        ),
        const SizedBox(height: 4),
        for (final f in facts) _FactRow(f),
        if (state is ExplainAnswered && state.leftOut > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              state.leftOut == 1
                  ? '1 less important fact didn’t fit.'
                  : '${state.leftOut} less important facts didn’t fit.',
              style: text.bodySmall,
            ),
          ),
      ],
      if (state is ExplainAnswered && state.kept.isNotEmpty) ...[
        const SizedBox(height: 24),
        const _Heading('Kept from the AI'),
        const SizedBox(height: 4),
        Text(
          'Your notes, and anything about symptoms or medicine.',
          style: text.bodySmall,
        ),
        for (final f in state.kept) _FactRow(f),
      ],
    ];
  }

  List<Widget> _outcome(BuildContext context, ExplainState state) {
    final text = Theme.of(context).textTheme;
    Widget action(String label, void Function(Explain) act) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: OutlinedButton(onPressed: () => _show(act), child: Text(label)),
    );
    switch (state) {
      case ExplainIdle():
        return const [];
      case ExplainPointed(kind: QuestionKind.emergency):
        return const [
          _Notice(
            icon: Icons.emergency_outlined,
            title: 'Get help now',
            text:
                'If you or someone else may be in danger, call your local '
                'emergency number now, or go to the nearest hospital. If you '
                'think of harming yourself, tell someone near you and call a '
                'crisis line or the emergency number. This app can’t help '
                'with an emergency.',
          ),
        ];
      case ExplainPointed(kind: QuestionKind.offTopic):
        return const [
          _Notice(
            icon: Icons.help_outline,
            title: 'Explain can only talk about what you track',
            text:
                'Ask about your sleep, steps, heart rate or one of your own '
                'trackers. You can also ask what a word such as REM sleep '
                'means. It describes your numbers and gives no advice.',
          ),
        ];
      case ExplainPointed():
        return const [
          _Notice(
            icon: Icons.medical_services_outlined,
            title: 'This is a question for a doctor',
            text:
                'Everybit can’t tell whether you are ill or healthy, and never '
                'gives advice about medicine. Please ask a doctor or '
                'pharmacist. Your numbers here may help them.',
          ),
        ];
      case ExplainMeaning(:final meaning):
        return [
          Text(meaning.term, style: text.titleMedium),
          const SizedBox(height: 6),
          Text(meaning.text, style: text.bodyLarge?.copyWith(height: 1.5)),
          const SizedBox(height: 14),
          _generalMeaning,
        ];
      case ExplainPlain(:final why, :final detail, :final topic):
        return switch (why) {
          PlainReason.tooEarly => [
            Text('Too early to say', style: text.titleMedium),
            const SizedBox(height: 6),
            Text(detail ?? ''),
          ],
          PlainReason.health => const [
            Text(
              'The AI isn’t asked about symptoms, medicine or your own notes. '
              'Here are the plain numbers.',
            ),
          ],
          PlainReason.doses => [
            Text(
              topic.facts.isEmpty
                  ? 'There are no medicines in Everybit yet.'
                  : 'Here is what you marked. A dose that is not marked may '
                        'still have been taken. The AI isn’t asked about '
                        'medicine.',
            ),
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: OutlinedButton(
                onPressed: () => context.push('/medicines'),
                child: const Text('Open Medicines'),
              ),
            ),
          ],
        };
      case ExplainNoFacts():
        return const [
          Text(
            'There is nothing recorded in the last four weeks to answer this '
            'with. Today doesn’t count yet, as it isn’t over. Log a few days '
            'first, then ask again.',
          ),
        ];
      case ExplainWorking():
        return [
          const Row(
            children: [
              SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              SizedBox(width: 12),
              Expanded(child: Text('Putting it into words…')),
            ],
          ),
          action('Stop', (e) => e.cancel()),
        ];
      case ExplainAnswered(:final saved, :final topic):
        return [
          Text(saved.answer, style: text.bodyLarge?.copyWith(height: 1.5)),
          const SizedBox(height: 14),
          if (topic.facts.isEmpty)
            _generalMeaning
          else
            const _Line(
              Icons.calendar_view_day_outlined,
              'Looked at daily numbers only',
            ),
          const _Line(Icons.phone_android, 'Answered on this phone'),
          const _Line(
            Icons.info_outline,
            'AI can be wrong. This isn’t medical advice.',
          ),
        ];
      case ExplainRefused(:final why, :final topic):
        return [Text(_refused(why)), action('Try again', (e) => e.ask(topic))];
      case ExplainFailed(:final why, :final topic):
        return [
          Text('${_failed(why)} Here are the plain numbers.'),
          if (why != PhoneAiProblem.unsupported &&
              why != PhoneAiProblem.unsafe &&
              why != PhoneAiProblem.tooLong)
            action('Try again', (e) => e.ask(topic)),
        ];
      case ExplainNeedsDownload(:final problem):
        return [
          if (problem != null) ...[
            Text(
              problem == PhoneAiProblem.noSpace
                  ? 'There isn’t enough free space on this phone. Free some '
                        'up, then try again.'
                  : 'The download didn’t finish. Check your connection, then '
                        'try again.',
            ),
            const SizedBox(height: 10),
          ],
          const Text(
            'This phone can put this into words, but needs to download its AI '
            'first. Android’s own AI service does that, not Everybit, which '
            'never goes online. It can be large, so Wi-Fi is best.',
          ),
          action('Download', (e) => e.download()),
        ];
      case ExplainDownloading(:final progress, :final topic):
        return progress == null
            ? [
                const Text(
                  'Android is already downloading its AI. This can take a '
                  'while.',
                ),
                action('Check again', (e) => e.ask(topic)),
              ]
            : [
                _Progress(progress),
                const SizedBox(height: 10),
                const Text(
                  'Android is downloading its AI. This can take a while. If '
                  'you leave, ask again later to see if it is ready.',
                ),
              ];
      case ExplainReady(:final topic):
        return [
          const Text('The AI on this phone is ready.'),
          action('Put it into words', (e) => e.ask(topic)),
        ];
    }
  }

  static const _generalMeaning = _Line(
    Icons.menu_book_outlined,
    'What it means in general, not about your numbers',
  );

  static String _refused(AnswerProblem why) => switch (why) {
    AnswerProblem.numbers =>
      'The AI’s words didn’t match the numbers, so they aren’t shown. Here '
          'are the plain numbers.',
    AnswerProblem.claims || AnswerProblem.shape =>
      'The AI’s answer wasn’t good enough to show. Here are the plain '
          'numbers.',
  };

  static String _failed(PhoneAiProblem why) => switch (why) {
    PhoneAiProblem.unsupported =>
      'This phone has no AI that can put this into words.',
    PhoneAiProblem.needsUpdate =>
      'The AI on this phone needs a newer version of Android or its AI '
          'service. Update your phone, then try again.',
    PhoneAiProblem.busy =>
      'The AI on this phone is busy. Try again in a minute.',
    PhoneAiProblem.quota =>
      'Android limits how much an app may use its AI, and Everybit has '
          'reached that limit. Try again later, or tomorrow.',
    PhoneAiProblem.background =>
      'Android only lets the AI work while Everybit is on the screen. Keep it '
          'open, then try again.',
    PhoneAiProblem.tooLong =>
      'This is too long for the AI on this phone. Try a shorter question.',
    PhoneAiProblem.unsafe =>
      'The AI on this phone won’t answer this one. Try other words.',
    PhoneAiProblem.noSpace =>
      'There isn’t enough free space on this phone for its AI.',
    PhoneAiProblem.cancelled => 'Stopped.',
    PhoneAiProblem.cutOff ||
    PhoneAiProblem.failed => 'The AI on this phone didn’t answer.',
  };
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

/// One fact, with its value below its name so that both fit a narrow screen.
class _FactRow extends StatelessWidget {
  const _FactRow(this.fact);
  final ExplainFact fact;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Palette.of(context).line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(fact.label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(fact.value),
        ],
      ),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: Palette.of(context).soft),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Palette.of(context).sun,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon),
        const SizedBox(height: 8),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(text),
      ],
    ),
  );
}

/// How far the download is. The size only shows when Android gives it.
class _Progress extends StatelessWidget {
  const _Progress(this.progress);
  final DownloadProgress progress;

  static String _size(int bytes) => bytes >= 1000000000
      ? '${(bytes / 1000000000).toStringAsFixed(1)} GB'
      : '${(bytes / 1000000).round()} MB';

  @override
  Widget build(BuildContext context) {
    final (:done, :total) = progress;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(
          value: total == null ? null : (done / total).clamp(0, 1).toDouble(),
          minHeight: 8,
          borderRadius: BorderRadius.circular(4),
          semanticsLabel: 'Download',
        ),
        const SizedBox(height: 8),
        Text(
          total == null
              ? done == 0
                    ? 'Starting the download'
                    : '${_size(done)} downloaded'
              : '${_size(done)} of ${_size(total)}',
        ),
      ],
    );
  }
}
