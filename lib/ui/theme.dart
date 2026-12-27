import 'package:material_ui/material_ui.dart';

/// Colours from the plan's mockups that Material has no slot for.
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.soft,
    required this.sun,
    required this.line,
    required this.edge,
    required this.violet,
    required this.apricot,
    required this.stageAwake,
    required this.stageRem,
    required this.stageLight,
    required this.stageDeep,
  });

  /// Quieter text.
  final Color soft;

  /// The apricot behind chips and messages.
  final Color sun;
  final Color line;

  /// Outlines of fields and choices, dark enough to find them.
  final Color edge;

  /// Used with [apricot] and the main colour for dots on the day line.
  final Color violet;
  final Color apricot;

  /// Sleep stages, always next to their names. Picked so that neighbours stay
  /// apart for colour-blind eyes too.
  final Color stageAwake;
  final Color stageRem;
  final Color stageLight;
  final Color stageDeep;

  static const light = Palette(
    soft: Color(0xFF6D4A57),
    sun: Color(0xFFFFE1CF),
    line: Color(0xFFECD5CC),
    edge: Color(0xFFAE8580),
    violet: Color(0xFF4A55B8),
    apricot: Color(0xFFDB7434),
    stageAwake: Color(0xFFCF1846),
    stageRem: Color(0xFFDB7434),
    stageLight: Color(0xFF7C88F0),
    stageDeep: Color(0xFF4A55B8),
  );
  static const dark = Palette(
    soft: Color(0xFFD3AEB0),
    sun: Color(0xFF4A1F2B),
    line: Color(0xFF4D2C38),
    edge: Color(0xFF8A5F6C),
    violet: Color(0xFF98A2FF),
    apricot: Color(0xFFE09A74),
    stageAwake: Color(0xFFEE5277),
    stageRem: Color(0xFFD4872A),
    stageLight: Color(0xFF8590EE),
    stageDeep: Color(0xFF545ED0),
  );

  static Palette of(BuildContext context) =>
      Theme.of(context).extension<Palette>()!;

  @override
  Palette copyWith() => this;
  @override
  Palette lerp(Palette? other, double t) => t < .5 ? this : other ?? this;
}

ThemeData everybitTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final p = light ? Palette.light : Palette.dark;
  final ink = light ? const Color(0xFF2B0F1C) : const Color(0xFFFFE9DE);
  // A shade darker than the icon's, so that it can be read on [Palette.sun].
  final hot = light ? const Color(0xFFC91744) : const Color(0xFFFF7D96);
  final onHot = light ? Colors.white : const Color(0xFF2B0F1C);
  final page = light ? Colors.white : const Color(0xFF241119);
  final raised = light ? const Color(0xFFFFF6F1) : const Color(0xFF331923);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFCF1846),
        brightness: brightness,
      ).copyWith(
        primary: hot,
        onPrimary: onHot,
        surface: page,
        onSurface: ink,
        onSurfaceVariant: p.soft,
        outlineVariant: p.line,
        secondaryContainer: p.sun,
        onSecondaryContainer: ink,
        surfaceContainerLow: page,
        surfaceContainer: page,
        surfaceContainerHigh: raised,
        surfaceContainerHighest: p.sun,
      );
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: 'Lexend',
    scaffoldBackgroundColor: page,
    extensions: [p],
  );
  TextStyle weight(TextStyle? s, FontWeight w) =>
      (s ?? const TextStyle()).copyWith(
        fontWeight: w,
        // Lexend is one variable font, so the weight has to be set as an axis.
        fontVariations: [FontVariation.weight(w.value.toDouble())],
      );
  // Every style names its weight, so none inherits a heavier one by accident.
  TextStyle? plain(TextStyle? s) =>
      s == null ? null : weight(s, s.fontWeight ?? FontWeight.w400);
  final b = base.textTheme;
  final t = b.copyWith(
    bodyLarge: plain(b.bodyLarge),
    bodyMedium: plain(b.bodyMedium),
    bodySmall: plain(b.bodySmall),
    labelLarge: plain(b.labelLarge),
    labelMedium: plain(b.labelMedium),
    labelSmall: plain(b.labelSmall),
    titleSmall: plain(b.titleSmall),
    displayLarge: plain(b.displayLarge),
    displayMedium: plain(b.displayMedium),
    displaySmall: plain(b.displaySmall),
    headlineLarge: plain(b.headlineLarge),
    headlineMedium: plain(b.headlineMedium),
  );
  const pill = StadiumBorder();
  // The theme has no sizes of its own yet, so these have to name theirs.
  final button = weight(t.titleMedium, FontWeight.w600).copyWith(fontSize: 16);
  return base.copyWith(
    textTheme: t.copyWith(
      headlineSmall: weight(
        t.headlineSmall,
        FontWeight.w600,
      ).copyWith(height: 1.2, letterSpacing: -.3),
      titleLarge: weight(t.titleLarge, FontWeight.w600),
      titleMedium: weight(t.titleMedium, FontWeight.w600),
      bodySmall: t.bodySmall?.copyWith(fontSize: 13, color: p.soft),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: page,
      scrolledUnderElevation: 0,
      titleTextStyle: weight(
        t.titleLarge,
        FontWeight.w600,
      ).copyWith(color: ink, fontSize: 20),
    ),
    dividerTheme: DividerThemeData(color: p.line, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: pill,
        textStyle: button,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: pill,
        side: BorderSide(color: hot, width: 2),
        textStyle: button,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.edge, width: 1.5),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: hot,
      backgroundColor: page,
      side: BorderSide(color: p.edge, width: 1.5),
      shape: pill,
      showCheckmark: false,
      secondaryLabelStyle: TextStyle(color: onHot),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: page,
      indicatorColor: p.sun,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
