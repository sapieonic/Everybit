import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/explain.dart';

/// Opens Explain with what the app has to say about the numbers on screen.
class ExplainButton extends StatelessWidget {
  const ExplainButton(this.topic, {super.key, this.about});
  final ExplainTopic Function() topic;

  /// For a screen reader, where a screen has more than one of these: "Steps".
  final String? about;

  @override
  Widget build(BuildContext context) => FilledButton.tonalIcon(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      iconColor: Theme.of(context).colorScheme.primary,
      iconSize: 20,
    ),
    onPressed: () => context.push('/explain', extra: topic()),
    icon: const Icon(Icons.auto_awesome_rounded),
    label: Text(
      'Explain',
      semanticsLabel: about == null ? null : 'Explain: $about',
    ),
  );
}
