import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/explain.dart';

/// Opens Explain with what the app has to say about the numbers on screen.
class ExplainButton extends StatelessWidget {
  const ExplainButton(this.topic, {super.key});
  final ExplainTopic Function() topic;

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
    label: const Text('Explain'),
  );
}
