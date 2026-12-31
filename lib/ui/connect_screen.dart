import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/health.dart';
import '../domain/health_connection.dart';
import '../platform/health_source.dart';
import 'common.dart';
import 'health_providers.dart';
import 'health_words.dart';
import 'theme.dart';
import 'tracker_icon.dart';

/// Chooses which Fitbit data to add, before Android asks in its own screen.
class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});

  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _unwanted = <HealthKind>{};
  bool _history = false;
  bool _busy = false;

  /// Android was asked and nothing was allowed.
  bool _refused = false;

  Future<void> _continue(HealthAccess access) async {
    // A second tap can come before the button shows it is busy.
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    final source = ref.read(healthSourceProvider);
    setState(() => _busy = true);
    try {
      final wanted = access.supported.difference(_unwanted);
      if (!access.granted.containsAll(wanted)) await source.request(wanted);
      var now = await source.access();
      if (now.granted.isEmpty) {
        if (mounted) setState(() => _refused = true);
        return;
      }
      if (_history && now.history == HistoryAccess.off) {
        await source.requestHistory();
        now = await source.access();
      }
      await ref.read(healthSyncProvider.notifier).connect(now);
      if (!mounted) return;
      showMessage(messenger, 'Connected. Looking for your Fitbit data…');
      context.pop();
    } catch (_) {
      showMessage(messenger, 'Health Connect didn’t answer. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSettings() async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await ref.read(healthSourceProvider).openSettings()) {
      showMessage(messenger, cannotOpenHealthConnect);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = ref.watch(healthAccessProvider);
    final found = access.value;
    final ready = found?.availability == HealthAvailability.ready;
    final wanted = found?.supported.difference(_unwanted) ?? const {};
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Connect Fitbit')),
        body: SafeArea(
          child: switch (access) {
            AsyncValue(hasError: true) => _Note(
              title: 'Health Connect didn’t answer',
              body: 'Nothing was changed. Please try again in a moment.',
              action: 'Try again',
              onAction: () => ref.invalidate(healthAccessProvider),
            ),
            AsyncValue(value: null) => const Center(
              child: CircularProgressIndicator(),
            ),
            AsyncValue(value: final HealthAccess a) => switch (a.availability) {
              HealthAvailability.missing => const _Note(
                title: 'This phone has no Health Connect',
                body:
                    'Fitbit data reaches Everybit through Health Connect, '
                    'which is part of Android. It isn’t available here. It '
                    'also doesn’t work in a work profile.\n\nYour own trackers '
                    'work without it.',
              ),
              HealthAvailability.needsInstall => _Note(
                title: 'First, get Health Connect',
                body:
                    'Fitbit data reaches Everybit through Health Connect, a '
                    'free app from Google. On this phone it is missing or too '
                    'old.\n\nInstall or update it, then come back here. If the '
                    'button does nothing, search for Health Connect in the '
                    'Play Store.\n\nYour own trackers work without it.',
                action: 'Get Health Connect',
                onAction: ref.read(healthSourceProvider).install,
              ),
              HealthAvailability.ready => _choices(a),
            },
          },
        ),
        bottomNavigationBar: ready
            ? BottomButton(
                label: 'Continue to Health Connect',
                onPressed: _busy || wanted.isEmpty
                    ? null
                    : () => _continue(found!),
              )
            : null,
      ),
    );
  }

  Widget _choices(HealthAccess access) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(sides, 4, sides, 20),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Choose what Fitbit data to add. Everybit only reads it and '
                'never changes it. Skip it and your own trackers still work.',
              ),
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => context.push('/health-privacy'),
                child: const Text('What happens to my data?'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        const GoogleHealthSteps(),
        if (_refused) ...[
          const SizedBox(height: TileGrid.gap),
          _Refused(onOpen: _openSettings),
        ],
        for (final MapEntry(key: title, value: kinds) in kindGroups.entries)
          if (kinds.any(access.supported.contains)) ...[
            SectionTitle(title),
            RowsCard(
              rows: [
                for (final k in kinds)
                  if (access.supported.contains(k))
                    _choice(
                      glyph: glyphOfKind(k),
                      title: k.label,
                      detail: whatIsRead(k),
                      value: !_unwanted.contains(k),
                      onChanged: (on) => setState(
                        () => on ? _unwanted.remove(k) : _unwanted.add(k),
                      ),
                    ),
              ],
            ),
          ],
        if (access.history != HistoryAccess.unavailable) ...[
          const SectionTitle('Further back'),
          if (access.history == HistoryAccess.on)
            const PlainCard(
              child: Text('Everybit may already read data older than 30 days.'),
            )
          else
            RowsCard(
              rows: [
                _choice(
                  glyph: Glyph.event,
                  title: 'Data older than 30 days',
                  detail:
                      'Up to a year, if it is there. Android asks for this '
                      'separately.',
                  value: _history,
                  onChanged: (on) => setState(() => _history = on),
                ),
              ],
            ),
        ],
      ],
    );
  }

  Widget _choice({
    required Glyph glyph,
    required String title,
    required String detail,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => CheckboxListTile(
    contentPadding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
    secondary: TrackerIcon.glyph(glyph, size: 40),
    title: Text(title),
    subtitle: Text(detail, style: Theme.of(context).textTheme.bodySmall),
    value: value,
    onChanged: _busy ? null : (on) => onChanged(on ?? false),
  );
}

const cannotOpenHealthConnect =
    'Health Connect could not be opened. Look for it in your phone’s settings.';

/// How to let the Fitbit's own app share its data. Without this step, there is
/// nothing to read.
class GoogleHealthSteps extends StatelessWidget {
  const GoogleHealthSteps({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget step(int n, String words) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$n.  ', style: text.bodyMedium),
          Expanded(child: Text(words, style: text.bodyMedium)),
        ],
      ),
    );
    final p = Palette.of(context);
    return PlainCard(
      color: p.tint,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(
              'First, let Google Health share',
              style: text.titleMedium,
            ),
          ),
          step(1, 'Open Google Health, the app that used to be called Fitbit.'),
          step(2, 'Go to Connections, then Partner apps.'),
          step(3, 'Let it write to Health Connect.'),
          const SizedBox(height: 8),
          Text(
            'You only do this once. New data then arrives about every 15 '
            'minutes.',
            style: text.bodySmall?.copyWith(color: p.softOnTint),
          ),
        ],
      ),
    );
  }
}

class _Refused extends StatelessWidget {
  const _Refused({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: PlainCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Nothing was allowed, so nothing is read. That’s fine: your own '
            'trackers work without it.\n\nIf you did want to connect and '
            'Android doesn’t ask again, allow Everybit in Health Connect, '
            'then come back and tap Continue.',
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: onOpen,
            child: const Text('Open Health Connect'),
          ),
        ],
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note({
    required this.title,
    required this.body,
    this.action,
    this.onAction,
  });
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(sides, 4, sides, 20),
    children: [
      PlainCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 10),
            Text(body),
            if (action != null) ...[
              const SizedBox(height: 20),
              FilledButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    ],
  );
}
