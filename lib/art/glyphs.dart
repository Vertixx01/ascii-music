import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Dark to bright.
const ramp = " .'`^\",:;Il!i><~+_-?][}{1)(|\\/tfjrxnuvczXYUJCLQ0OZmwqpdbkhao*#MW&8%B@\$";
const lineHeight = 1.05;
const monoFamily = 'Cascadia';

/// Every glyph the art draws, rendered once in white, so a frame is one atlas draw.
class GlyphAtlas {
  GlyphAtlas._(this.image, this.fontPx, this.dpr, this.cellW, this.cellH, this._slotW, this._slotH, this._index);

  final ui.Image image;
  final double fontPx;
  final double dpr;

  /// Size of one character cell on screen, in logical pixels.
  final double cellW;
  final double cellH;
  final double _slotW;
  final double _slotH;
  final Map<String, int> _index;

  static const _extra = '*+';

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

  static Future<GlyphAtlas> build(double fontPx, double dpr) async {
    final cellW = measure(fontPx);
    final cellH = fontPx * lineHeight;
    final chars = ramp + _extra;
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
      painter.paint(canvas, Offset(n * slotW + 1, 1));
      painter.dispose();
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage((chars.length * slotW).ceil(), slotH.ceil());
    picture.dispose();
    return GlyphAtlas._(image, fontPx, dpr, cellW, cellH, slotW, slotH, index);
  }

  /// Writes the atlas rectangle of glyph [char] into [rects] at sprite [n].
  void rectFor(int glyph, List<double> rects, int n) {
    final o = n * 4;
    rects[o] = glyph * _slotW;
    rects[o + 1] = 0;
    rects[o + 2] = glyph * _slotW + _slotW;
    rects[o + 3] = _slotH;
  }

  int indexOf(String char) => _index[char] ?? 0;

  /// The offset from a cell's corner to where its sprite starts, in logical pixels.
  double get inset => 1 / dpr;

  void dispose() => image.dispose();
}
