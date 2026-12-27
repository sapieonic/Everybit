import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The tabs at the bottom, with room in the middle for [AddButton].
class TabBarWithGap extends StatelessWidget {
  const TabBarWithGap({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });

  /// An icon, the same when chosen, and a name.
  final List<(IconData, IconData, String)> tabs;
  final int selected;
  final ValueChanged<int> onSelected;

  static const _height = 80.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Material(
        color: p.card,
        shape: Border(top: BorderSide(color: p.line)),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: _height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, tab) in tabs.indexed) ...[
                  if (i == tabs.length ~/ 2) const Expanded(child: SizedBox()),
                  Expanded(child: _tab(context, i, tab)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, int i, (IconData, IconData, String) tab) {
    final chosen = i == selected;
    final (icon, chosenIcon, name) = tab;
    final theme = Theme.of(context);
    final colour = chosen
        ? theme.colorScheme.primary
        : Palette.of(context).soft;
    return MergeSemantics(
      child: Semantics(
        selected: chosen,
        button: true,
        // The number says how many tabs there are, as on other bars.
        label: 'Tab ${i + 1} of ${tabs.length}',
        child: InkResponse(
          onTap: () => onSelected(i),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(chosen ? chosenIcon : icon, color: colour),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  name,
                  maxLines: 1,
                  style:
                      (chosen
                              ? theme.textTheme.titleMedium
                              : theme.textTheme.bodySmall)
                          ?.copyWith(
                            fontSize: 13,
                            height: 1.4,
                            letterSpacing: 0,
                            color: colour,
                          ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The round button in the middle of the tabs.
class AddButton extends StatelessWidget {
  const AddButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  static const size = 72.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colours = theme.colorScheme;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Semantics(
        button: true,
        child: Container(
          width: size,
          height: size,
          // A ring of the page's colour lifts it off the bar.
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: colours.surface,
            shape: BoxShape.circle,
          ),
          child: Material(
            color: colours.primary,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_rounded, size: 28, color: colours.onPrimary),
                  Text(
                    'Add',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 13,
                      height: 1.1,
                      letterSpacing: 0,
                      color: colours.onPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Puts [AddButton] in the gap, a little above the bar.
class InTabBar extends FloatingActionButtonLocation {
  const InTabBar();

  static const _above = 16.0;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry g) => Offset(
    (g.scaffoldSize.width - g.floatingActionButtonSize.width) / 2,
    g.contentBottom - _above,
  );
}
