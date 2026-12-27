import 'package:material_ui/material_ui.dart';

import 'theme.dart';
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
          Text(group.label, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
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
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: glyph.shows,
      isSelected: selected,
      onPressed: () => Navigator.pop(context, (picked: glyph)),
      style: IconButton.styleFrom(
        fixedSize: const Size(56, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: selected ? colors.primary : Palette.of(context).tint,
        foregroundColor: selected ? colors.onPrimary : colors.primary,
      ),
      icon: Icon(glyph.icon, size: 28),
    );
  }
}
