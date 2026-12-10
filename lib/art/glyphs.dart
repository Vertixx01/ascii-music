import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Dark to bright.
const ramp = " .'`^\",:;Il!i><~+_-?][}{1)(|\\/tfjrxnuvczXYUJCLQ0OZmwqpdbkhao*#MW&8%B@\$";
const lineHeight = 1.05;
const monoFamily = 'Cascadia';

/// Every glyph the art draws, rendered once in white, so a frame is one atlas draw.
class GlyphAtlas {
  GlyphAtlas._(this.image, this.fontPx, this.dpr, this.cellW, this.cellH, this._slotW, this._slotH, this._index, this.brailleBase);

  final ui.Image image;
  final double fontPx;
  final double dpr;

  /// Size of one character cell on screen, in logical pixels.
  final double cellW;
  final double cellH;
  final double _slotW;
  final double _slotH;
  final Map<String, int> _index;

  /// Index of U+2800 (the empty braille cell), or -1 when the atlas has no braille.
  /// Pattern `p` (bit 0 = dot 1 … bit 7 = dot 8) is glyph `brailleBase + p`.
  final int brailleBase;

  bool get braille => brailleBase >= 0;

  static const _extra = '*+';
  static const _perRow = 64;

  /// Width of one character of the monospace face at [fontPx].
  static double measure(double fontPx) {
    final painter = TextPainter(
      text: TextSpan(text: 'M' * 20, style: TextStyle(fontFamily: monoFamily, fontSize: fontPx, height: 1)),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width / 20;
    painter.dispose();
    return width;
  }

  static Future<GlyphAtlas> build(double fontPx, double dpr, {bool braille = false}) async {
    final cellW = measure(fontPx);
    final cellH = fontPx * lineHeight;
    final base = ramp.length + _extra.length;
    final chars = [
      for (final c in (ramp + _extra).split('')) c,
      if (braille) for (var p = 0; p < 256; p++) String.fromCharCode(0x2800 + p),
    ];
    final slotW = (cellW * dpr).ceilToDouble() + 2;
    final slotH = (cellH * dpr).ceilToDouble() + 2;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final index = <String, int>{};
    final style = TextStyle(fontFamily: monoFamily, fontSize: fontPx * dpr, height: lineHeight, color: const Color(0xffffffff));
    for (var n = 0; n < chars.length; n++) {
      final char = chars[n];
      index.putIfAbsent(char, () => n);
      final painter = TextPainter(text: TextSpan(text: char, style: style), textDirection: TextDirection.ltr)..layout();
      painter.paint(canvas, Offset((n % _perRow) * slotW + 1, (n ~/ _perRow) * slotH + 1));
      painter.dispose();
    }
    final picture = recorder.endRecording();
    final columns = chars.length < _perRow ? chars.length : _perRow;
    final lines = (chars.length + _perRow - 1) ~/ _perRow;
    final image = await picture.toImage((columns * slotW).ceil(), (lines * slotH).ceil());
    picture.dispose();
    return GlyphAtlas._(image, fontPx, dpr, cellW, cellH, slotW, slotH, index, braille ? base : -1);
  }

  /// Writes the atlas rectangle of glyph [char] into [rects] at sprite [n].
  void rectFor(int glyph, List<double> rects, int n) {
    final o = n * 4;
    final left = (glyph % _perRow) * _slotW;
    final top = (glyph ~/ _perRow) * _slotH;
    rects[o] = left;
    rects[o + 1] = top;
    rects[o + 2] = left + _slotW;
    rects[o + 3] = top + _slotH;
  }

  int indexOf(String char) => _index[char] ?? 0;

  /// The offset from a cell's corner to where its sprite starts, in logical pixels.
  double get inset => 1 / dpr;

  void dispose() => image.dispose();
}
