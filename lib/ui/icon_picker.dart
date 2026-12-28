import 'package:material_ui/material_ui.dart';

import 'tracker_icon.dart';

/// Lets you pick an icon. [suggested] is the one that suits the name, used
/// when you pick none. Returns null when you change nothing.
Future<({Glyph? picked})?> pickIcon(
  BuildContext context, {
  required Glyph? picked,
  required Glyph suggested,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: .7,
    maxChildSize: .95,
    builder: (context, scroll) => ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text('Choose an icon', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: TrackerIcon.glyph(suggested),
          title: const Text('Suits the name'),
          subtitle: const Text('Changes along when you rename the tracker'),
          selected: picked == null,
          trailing: picked == null ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(context, (picked: null)),
        ),
        for (final group in GlyphGroup.values) ...[
          const SizedBox(height: 16),
          Semantics(
            container: true,
            header: true,
            child: Text(
              group.label,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 2,
            runSpacing: 2,
            children: [
              for (final g in Glyph.values)
                if (g.group == group) _Choice(g, selected: g == picked),
            ],
          ),
        ],
      ],
    ),
  ),
);

class _Choice extends StatelessWidget {
  const _Choice(this.glyph, {required this.selected});
  final Glyph glyph;
  final bool selected;

  @override
  Widget build(BuildContext context) => Ringed(
    selected: selected,
    radius: 20,
    child: IconButton(
      tooltip: glyph.shows,
      isSelected: selected,
      onPressed: () => Navigator.pop(context, (picked: glyph)),
      padding: EdgeInsets.zero,
      icon: TrackerIcon.glyph(glyph, size: 56),
    ),
  );
}

/// A ring around the thing that is chosen, for things that have a colour of
/// their own. Keeps the same size either way.
class Ringed extends StatelessWidget {
  const Ringed({
    super.key,
    required this.selected,
    required this.radius,
    required this.child,
  });
  final bool selected;

  /// The radius of [child]'s corners.
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius + 4.5),
      border: Border.all(
        color: selected
            ? Theme.of(context).colorScheme.primary
            : Colors.transparent,
        width: 2.5,
      ),
    ),
    child: child,
  );
}
