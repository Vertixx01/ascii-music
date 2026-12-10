import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/stats.dart';
import '../core/theme_pack.dart';
import 'ascii_view.dart';
import 'glyphs.dart';

const _months = ['january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october', 'november', 'december'];

/// "2026-12" as "december 2026".
String monthName(String key) {
  final parts = key.split('-');
  final month = parts.length == 2 ? int.tryParse(parts[1]) : null;
  return month == null || month < 1 || month > 12 ? key : '${_months[month - 1]} ${parts[0]}';
}

String _count(int n) {
  final digits = '$n';
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// A portrait card (1080×1350, the shape feeds show whole) of one month's listening: the top
/// track's cover drawn in letters, then plays, minutes, the top artist and the top five tracks.
Future<Uint8List> drawRecap(Recap recap, ui.Image? cover, {required String theme, required Color accent}) async {
  const width = 1080.0, height = 1350.0, margin = 84.0;
  final colors = ThemeRegistry.byId(theme).colors;
  final bg = colors.bg, fg = colors.fg, dim = colors.dim, bright = colors.bright, rule = colors.rule;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, width, height), Paint()..color = bg);

  double text(String value, double x, double y, double size, Color color, {double maxWidth = width - 2 * margin, TextAlign align = TextAlign.left}) {
    final painter = TextPainter(
      text: TextSpan(text: value, style: TextStyle(fontFamily: monoFamily, fontSize: size, height: 1.25, color: color)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
      textAlign: align,
    )..layout(maxWidth: maxWidth);
    final left = align == TextAlign.right ? x - painter.width : x;
    painter.paint(canvas, Offset(left, y));
    final h = painter.height;
    painter.dispose();
    return h;
  }

  var y = margin - 10;
  text('ascii-music', margin, y, 30, accent);
  text(monthName(recap.month), width - margin, y, 30, dim, align: TextAlign.right);
  y += 70;

  // The top track's cover, as the app draws it at rest.
  const art = 600.0;
  if (cover != null) {
    final still = await drawStill(cover, theme, art, 1, fontPx: 9);
    canvas.drawImage(still, const Offset((width - art) / 2, 0) + Offset(0, y), Paint());
    still.dispose();
  } else {
    canvas.drawRect(Rect.fromLTWH((width - art) / 2, y, art, art), Paint()..color = rule);
  }
  y += art + 56;

  text('${_count(recap.plays)} plays', margin, y, 46, bright);
  if (recap.minutes > 0) text('${_count(recap.minutes)} minutes', width - margin, y, 46, bright, align: TextAlign.right);
  y += 76;
  if (recap.topArtist.isNotEmpty) {
    text('most played artist', margin, y, 26, dim);
    y += 36;
    text(recap.topArtist, margin, y, 34, accent);
    y += 64;
  }
  canvas.drawRect(Rect.fromLTWH(margin, y, width - 2 * margin, 2), Paint()..color = rule);
  y += 24;
  for (var n = 0; n < recap.top.length; n++) {
    final (_, title, artist, plays) = recap.top[n];
    text('${n + 1}', margin, y, 28, dim);
    final line = artist.isEmpty ? title : '$title — $artist';
    text(line, margin + 56, y, 28, n == 0 ? bright : fg, maxWidth: width - 2 * margin - 56 - 120);
    text('$plays×', width - margin, y, 28, dim, align: TextAlign.right);
    y += 44;
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(width.toInt(), height.toInt());
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}
