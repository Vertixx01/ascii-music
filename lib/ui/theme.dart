import 'package:flutter/widgets.dart';

import '../art/glyphs.dart';

/// Everything sits on a character grid: one monospace face, 12px, 18px rows. Horizontal sizes are
/// in characters ([Ui.ch]), vertical ones in multiples of [Ui.row]. Chrome stays quiet; inverse
/// video (accent background, dark text) is kept for things that are momentary or lit.
class Ui {
  static const bg = Color(0xff07070c);
  static const fg = Color(0xffc9c9d6);
  static const bright = Color(0xfff4f4f8);
  static const dim = Color(0xff7a7a90);
  static const rule = Color(0xff26263a);
  static const hover = Color(0xff14141f);
  static const heart = Color(0xffff5c8a);

  static const fontPx = 12.0;
  static const row = 18.0;
  static const pad = 12.0;
  static const titleH = 30.0;
  static const barRow = 24.0;
  static const barH = barRow * 2 + 9;
  static const miniBarH = barRow + 9;

  /// Width of one character of the UI font.
  static double ch = 7;

  static void measure() => ch = GlyphAtlas.measure(fontPx);

  static const _accents = {
    'cover': Color(0xffe6a23c),
    'amber': Color(0xffffb03c),
    'green': Color(0xff46f078),
    'ice': Color(0xff6ecdff),
    'white': Color(0xffebebf0),
  };

  static Color accentFor(String theme) => _accents[theme] ?? _accents['cover']!;

  /// The accent mixed 15% into the background: the selected row's wash.
  static Color tintFor(Color accent) => Color.lerp(bg, accent, 0.15)!;

  static TextStyle text({Color color = fg, double size = fontPx, double? height}) => TextStyle(
        fontFamily: monoFamily,
        fontSize: size,
        height: (height ?? row) / size,
        color: color,
        decoration: TextDecoration.none,
        fontWeight: FontWeight.normal,
        letterSpacing: 0,
      );
}

/// The colours that follow the theme, handed down the tree.
class Palette extends InheritedWidget {
  const Palette({super.key, required this.accent, required this.hazy, required super.child});

  final Color accent;

  /// The glass window style: boxes are see-through over the blurred cover.
  final bool hazy;

  Color get tint => Ui.tintFor(accent);

  static Palette of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<Palette>()!;

  @override
  bool updateShouldNotify(Palette oldWidget) => accent != oldWidget.accent || hazy != oldWidget.hazy;
}
