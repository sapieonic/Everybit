import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/explain.dart';

/// Opens Explain with the numbers on screen. This tap is what asks the AI.
class ExplainButton extends StatelessWidget {
  const ExplainButton(this.topic, {super.key});
  final ExplainTopic Function() topic;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: TextButton.icon(
      style: TextButton.styleFrom(padding: EdgeInsets.zero),
      onPressed: () => context.push('/explain', extra: topic()),
      icon: const Icon(Icons.auto_awesome_outlined),
      label: const Text('Explain'),
    ),
  );
}
