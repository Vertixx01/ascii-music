import 'package:flutter/widgets.dart';

import '../art/glyphs.dart';
import '../core/theme_pack.dart';

/// Everything sits on a character grid: one monospace face, 12px, 18px rows. Horizontal sizes are
/// in characters ([Ui.ch]), vertical ones in multiples of [Ui.row]. Chrome stays quiet; inverse
/// video (accent background, dark text) is kept for things that are momentary or lit.
class Ui {
  static ThemeColors colors = ThemeColors.standard;
  static String borders = 'single';

  static Color get bg => colors.bg;
  static Color get fg => colors.fg;
  static Color get bright => colors.bright;
  static Color get dim => colors.dim;
  static Color get rule => colors.rule;
  static Color get hover => colors.hover;
  static Color get heart => colors.heart;

  static void applyTheme(ThemePack pack) {
    colors = pack.colors;
    borders = pack.borders;
  }

  static const fontPx = 12.0;
  static const row = 18.0;
  static const pad = 12.0;
  static const titleH = 30.0;
  static const barRow = 24.0;

  /// A phone or tablet: the screen is driven by fingers, so buttons get room and hints become buttons.
  static bool touch = false;

  /// The button row of the bar: taller on touch screens, so a thumb can hit it.
  static double get buttonRow => touch ? 36 : barRow;
  static double get barH => barRow + buttonRow + 9;
  static const miniBarH = barRow + 9;

  /// Width of one character of the UI font.
  static double ch = 7;

  static void measure() => ch = GlyphAtlas.measure(fontPx);

  static Color accentFor(String theme) => ThemeRegistry.byId(theme).colors.accent;

  /// The accent mixed 15% into the background: the selected row's wash.
  static Color tintFor(Color accent, [Color? base]) => Color.lerp(base ?? bg, accent, 0.15)!;

  static TextStyle text({Color? color, double size = fontPx, double? height}) => TextStyle(
        fontFamily: monoFamily,
        fontSize: size,
        height: (height ?? row) / size,
        color: color ?? fg,
        decoration: TextDecoration.none,
        fontWeight: FontWeight.normal,
        letterSpacing: 0,
      );
}

/// The active theme palette, handed down the widget tree so theme changes rebuild dependants in one frame.
class Palette extends InheritedWidget {
  const Palette({
    super.key,
    required this.accent,
    required this.hazy,
    this.colors = ThemeColors.standard,
    this.borders = 'single',
    required super.child,
  });

  final Color accent;
  final ThemeColors colors;
  final String borders;

  /// The glass window style: boxes are see-through over the blurred cover.
  final bool hazy;

  Color get tint => Ui.tintFor(accent, colors.bg);

  static Palette of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Palette>() ??
      Palette(accent: Ui.colors.accent, hazy: false, colors: Ui.colors, borders: Ui.borders, child: const SizedBox.shrink());

  @override
  bool updateShouldNotify(Palette oldWidget) =>
      accent != oldWidget.accent || hazy != oldWidget.hazy || colors != oldWidget.colors || borders != oldWidget.borders;
}
