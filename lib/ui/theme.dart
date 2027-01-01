import 'package:material_ui/material_ui.dart';

/// The colours that say which tracker something belongs to. They never carry a
/// meaning alone: an icon and a name are always beside them.
enum Hue {
  sky,
  cocoa,
  honey,
  leaf,
  rose,
  plum,
  coral,
  lagoon,
  iris,

  /// For deleted trackers only.
  stone,
}

/// One [Hue] in light or dark.
class HueColours {
  const HueColours({
    required this.block,
    required this.strong,
    required this.deep,
    required this.on,
    required this.pale,
  });

  /// The background of a tile, a card or an icon.
  final Color block;

  /// How far a goal is reached, on [block].
  final Color strong;

  /// Bars, dots and lines, on [block] or on a card.
  final Color deep;

  /// Text and icons on [block], [strong] and [pale].
  final Color on;

  /// The lowest step of the calendar.
  final Color pale;
}

/// Everybit's own colours, on top of Material's.
///
/// Green, the main colour, is for what you can press and for what is chosen.
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.card,
    required this.soft,
    required this.tint,
    required this.softOnTint,
    required this.line,
    required this.track,
    required this.edge,
    required this.stageAwake,
    required this.stageRem,
    required this.stageLight,
    required this.stageDeep,
    required this.hues,
  });

  /// Lists, fields and everything else that lies on the page.
  final Color card;

  /// Quieter text, on the page and on [card].
  final Color soft;

  /// A quiet green behind things that deserve a look, such as medicines.
  final Color tint;

  /// Quieter text on [tint].
  final Color softOnTint;
  final Color line;

  /// The empty part of a bar, an arc or a switch.
  final Color track;

  /// Outlines of fields and choices, dark enough to find them.
  final Color edge;

  /// Sleep stages, always next to their names. Picked so that neighbours stay
  /// apart for colour-blind eyes too.
  final Color stageAwake;
  final Color stageRem;
  final Color stageLight;
  final Color stageDeep;

  final Map<Hue, HueColours> hues;
  HueColours operator [](Hue hue) => hues[hue]!;

  static const light = Palette(
    card: Color(0xFFFFFFFF),
    soft: Color(0xFF4A5C53),
    tint: Color(0xFFCFE4D8),
    softOnTint: Color(0xFF3B4D44),
    line: Color(0xFFD8E3DC),
    track: Color(0xFFDCE7E0),
    edge: Color(0xFF75897F),
    stageAwake: Color(0xFFCF1846),
    stageRem: Color(0xFFDB7434),
    stageLight: Color(0xFF7C88F0),
    stageDeep: Color(0xFF4544B4),
    hues: _lightHues,
  );
  static const dark = Palette(
    card: Color(0xFF1A2520),
    soft: Color(0xFFA9BBB1),
    tint: Color(0xFF27443A),
    softOnTint: Color(0xFFA9BBB1),
    line: Color(0xFF2C3A33),
    track: Color(0xFF2B3932),
    edge: Color(0xFF72867B),
    stageAwake: Color(0xFFEE5277),
    stageRem: Color(0xFFD4872A),
    stageLight: Color(0xFFA3ABF5),
    stageDeep: Color(0xFF6C76E8),
    hues: _darkHues,
  );

  static const _lightHues = {
    Hue.sky: HueColours(
      block: Color(0xFF8EBCD4),
      strong: Color(0xFF60A4C5),
      deep: Color(0xFF006690),
      on: Color(0xFF002B3C),
      pale: Color(0xFFCCE1EC),
    ),
    Hue.cocoa: HueColours(
      block: Color(0xFFD6A576),
      strong: Color(0xFFC48747),
      deep: Color(0xFF532300),
      on: Color(0xFF392004),
      pale: Color(0xFFEDD7C1),
    ),
    Hue.honey: HueColours(
      block: Color(0xFFEFCF65),
      strong: Color(0xFFD8B225),
      deep: Color(0xFF765C12),
      on: Color(0xFF302500),
      pale: Color(0xFFF8E9BA),
    ),
    Hue.leaf: HueColours(
      block: Color(0xFFBEE5AC),
      strong: Color(0xFF9BCD84),
      deep: Color(0xFF105C13),
      on: Color(0xFF1A2C10),
      pale: Color(0xFFE2F3DA),
    ),
    Hue.rose: HueColours(
      block: Color(0xFFF195AC),
      strong: Color(0xFFDF7290),
      deep: Color(0xFF8A2552),
      on: Color(0xFF3C1A23),
      pale: Color(0xFFF9CFDA),
    ),
    Hue.plum: HueColours(
      block: Color(0xFFE9C3F2),
      strong: Color(0xFFD4A2E0),
      deep: Color(0xFF623D85),
      on: Color(0xFF321D37),
      pale: Color(0xFFF5E4F9),
    ),
    Hue.coral: HueColours(
      block: Color(0xFFFBB09C),
      strong: Color(0xFFEA8E76),
      deep: Color(0xFFA32812),
      on: Color(0xFF3D1C13),
      pale: Color(0xFFFDDBD2),
    ),
    Hue.lagoon: HueColours(
      block: Color(0xFFA2E6D6),
      strong: Color(0xFF6FCFBB),
      deep: Color(0xFF1F6E5A),
      on: Color(0xFF002E26),
      pale: Color(0xFFD5F4ED),
    ),
    Hue.iris: HueColours(
      block: Color(0xFFA3A9F6),
      strong: Color(0xFF878CE8),
      deep: Color(0xFF4544B4),
      on: Color(0xFF212341),
      pale: Color(0xFFD6D8FB),
    ),
    Hue.stone: HueColours(
      block: Color(0xFFBFC8C3),
      strong: Color(0xFFA3AFA9),
      deep: Color(0xFF5A6A62),
      on: Color(0xFF1D2A24),
      pale: Color(0xFFEBEEEC),
    ),
  };
  static const _darkHues = {
    Hue.sky: HueColours(
      block: Color(0xFF3B5C76),
      strong: Color(0xFF457193),
      deep: Color(0xFF9DDDFF),
      on: Color(0xFFE8F4FD),
      pale: Color(0xFF2C434F),
    ),
    Hue.cocoa: HueColours(
      block: Color(0xFF4B2C04),
      strong: Color(0xFF643C07),
      deep: Color(0xFFC68E5E),
      on: Color(0xFFFAF0E5),
      pale: Color(0xFF352911),
    ),
    Hue.honey: HueColours(
      block: Color(0xFF6D5101),
      strong: Color(0xFF856400),
      deep: Color(0xFFF4C948),
      on: Color(0xFFF7F1E5),
      pale: Color(0xFF483D0F),
    ),
    Hue.leaf: HueColours(
      block: Color(0xFF436142),
      strong: Color(0xFF50774F),
      deep: Color(0xFFB1F39E),
      on: Color(0xFFEBF5EA),
      pale: Color(0xFF314633),
    ),
    Hue.rose: HueColours(
      block: Color(0xFF580D31),
      strong: Color(0xFF721B43),
      deep: Color(0xFFD881A3),
      on: Color(0xFFFDEDF2),
      pale: Color(0xFF3C1829),
    ),
    Hue.plum: HueColours(
      block: Color(0xFF4D1D63),
      strong: Color(0xFF632C7D),
      deep: Color(0xFFD1A4F3),
      on: Color(0xFFF6EEFB),
      pale: Color(0xFF362145),
    ),
    Hue.coral: HueColours(
      block: Color(0xFF693429),
      strong: Color(0xFF854335),
      deep: Color(0xFFFEA58A),
      on: Color(0xFFFEEEEA),
      pale: Color(0xFF452D25),
    ),
    Hue.lagoon: HueColours(
      block: Color(0xFF00524D),
      strong: Color(0xFF056861),
      deep: Color(0xFF66D7BE),
      on: Color(0xFFE5F6F4),
      pale: Color(0xFF0C3E39),
    ),
    Hue.iris: HueColours(
      block: Color(0xFF464A96),
      strong: Color(0xFF575CB5),
      deep: Color(0xFFA9A7F7),
      on: Color(0xFFEFF1FE),
      pale: Color(0xFF323961),
    ),
    Hue.stone: HueColours(
      block: Color(0xFF3B4741),
      strong: Color(0xFF52605A),
      deep: Color(0xFFA9BBB1),
      on: Color(0xFFEEF4F0),
      pale: Color(0xFF2C3731),
    ),
  };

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
  final ink = light ? const Color(0xFF14231C) : const Color(0xFFE8F1EB);
  final main = light ? const Color(0xFF1B5E49) : const Color(0xFF8FD3B6);
  final onMain = light ? Colors.white : const Color(0xFF07251A);
  final ground = light ? const Color(0xFFEDF3EF) : const Color(0xFF0F1713);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF1B5E49),
        brightness: brightness,
      ).copyWith(
        primary: main,
        onPrimary: onMain,
        surface: ground,
        onSurface: ink,
        onSurfaceVariant: p.soft,
        outline: p.edge,
        outlineVariant: p.line,
        secondaryContainer: p.tint,
        onSecondaryContainer: ink,
        // Bottom sheets, then menus and dialogs, then switches.
        surfaceContainerLow: ground,
        surfaceContainer: p.card,
        surfaceContainerHigh: p.card,
        surfaceContainerHighest: p.track,
      );
  final base = ThemeData(
    colorScheme: scheme,
    fontFamily: 'Lexend',
    scaffoldBackgroundColor: ground,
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
  Color chosen(Color otherwise) => WidgetStateColor.resolveWith(
    (s) => s.contains(WidgetState.selected) ? p.tint : otherwise,
  );
  // The theme has no sizes of its own yet, so these have to name theirs.
  final button = weight(t.titleMedium, FontWeight.w600).copyWith(fontSize: 16);
  return base.copyWith(
    textTheme: t.copyWith(
      // The one large number of a screen.
      displaySmall: weight(
        t.displaySmall,
        FontWeight.w700,
      ).copyWith(fontSize: 36, height: 1.22, letterSpacing: -1.6),
      headlineMedium: weight(
        t.headlineMedium,
        FontWeight.w600,
      ).copyWith(fontSize: 28, height: 1.28, letterSpacing: -.8),
      headlineSmall: weight(
        t.headlineSmall,
        FontWeight.w600,
      ).copyWith(fontSize: 22, height: 1.27, letterSpacing: -.5),
      titleLarge: weight(
        t.titleLarge,
        FontWeight.w600,
      ).copyWith(fontSize: 22, letterSpacing: -.5),
      titleMedium: weight(
        t.titleMedium,
        FontWeight.w600,
      ).copyWith(fontSize: 17, height: 1.3, letterSpacing: -.2),
      bodyLarge: weight(
        t.bodyLarge,
        FontWeight.w500,
      ).copyWith(fontSize: 17, height: 1.3, letterSpacing: -.2),
      bodyMedium: t.bodyMedium?.copyWith(
        fontSize: 16,
        height: 1.35,
        letterSpacing: 0,
      ),
      bodySmall: t.bodySmall?.copyWith(
        fontSize: 14,
        height: 1.3,
        letterSpacing: 0,
        color: p.soft,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: ground,
      scrolledUnderElevation: 0,
      titleTextStyle: weight(
        t.titleLarge,
        FontWeight.w600,
      ).copyWith(color: ink, fontSize: 24, letterSpacing: -.6),
    ),
    dividerTheme: DividerThemeData(color: p.line, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 56),
        shape: pill,
        textStyle: button,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 56),
        shape: pill,
        side: BorderSide(color: main, width: 1.5),
        textStyle: button,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(textStyle: button),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.card,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: p.edge, width: 1.5),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      selectedColor: main,
      backgroundColor: p.card,
      side: BorderSide(color: p.line),
      shape: pill,
      showCheckmark: false,
      // With one line of text, 48 high.
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
      labelStyle: weight(t.labelLarge, FontWeight.w500).copyWith(
        fontSize: 16,
        height: 1.3,
        letterSpacing: 0,
        color: WidgetStateColor.resolveWith(
          (s) => s.contains(WidgetState.selected) ? onMain : ink,
        ),
      ),
    ),
    // The month above a calendar would be just too pale to read easily.
    datePickerTheme: DatePickerThemeData(subHeaderForegroundColor: p.soft),
    // Material's own clock has a light blue and a mint that nothing else has.
    timePickerTheme: TimePickerThemeData(
      dialBackgroundColor: ground,
      dialTextColor: WidgetStateColor.resolveWith(
        (s) => s.contains(WidgetState.selected) ? onMain : ink,
      ),
      hourMinuteColor: chosen(p.track),
      hourMinuteTextColor: ink,
      dayPeriodColor: chosen(Colors.transparent),
      dayPeriodTextColor: ink,
      dayPeriodBorderSide: BorderSide(color: p.edge),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: ground,
      dragHandleColor: p.edge,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
    ),
    listTileTheme: ListTileThemeData(iconColor: ink, textColor: ink),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
