import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import '../art/glyphs.dart' show ramp;

/// The file a theme repository keeps at its root.
const themeFileName = 'ascii-music-theme.json';

/// The GitHub topic that lists a repository in the marketplace.
const themeTopic = 'ascii-music-theme';

const themeSchema = 1;
const maxManifestBytes = 64 * 1024;
const maxPreviewBytes = 1024 * 1024;
const borderStyles = ['single', 'heavy', 'rounded', 'double'];

/// A theme was refused; [reason] says why, in words for the listener.
class ThemeError implements Exception {
  const ThemeError(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// The interface colours of a theme.
class ThemeColors {
  const ThemeColors({
    required this.bg,
    required this.fg,
    required this.bright,
    required this.dim,
    required this.rule,
    required this.hover,
    required this.accent,
    required this.heart,
  });

  final Color bg, fg, bright, dim, rule, hover, accent, heart;

  static const standard = ThemeColors(
    bg: Color(0xff07070c),
    fg: Color(0xffc9c9d6),
    bright: Color(0xfff4f4f8),
    dim: Color(0xff7a7a90),
    rule: Color(0xff26263a),
    hover: Color(0xff14141f),
    accent: Color(0xffe6a23c),
    heart: Color(0xffff5c8a),
  );

  ThemeColors withAccent(Color accent) =>
      ThemeColors(bg: bg, fg: fg, bright: bright, dim: dim, rule: rule, hover: hover, accent: accent, heart: heart);

  static const names = ['bg', 'fg', 'bright', 'dim', 'rule', 'hover', 'accent', 'heart'];

  Color byName(String name) => switch (name) {
        'bg' => bg,
        'fg' => fg,
        'bright' => bright,
        'dim' => dim,
        'rule' => rule,
        'hover' => hover,
        'accent' => accent,
        _ => heart,
      };

  @override
  bool operator ==(Object other) => other is ThemeColors && names.every((name) => byName(name) == other.byName(name));

  @override
  int get hashCode => Object.hashAll(names.map(byName));
}

/// A theme: interface colours, how the art is tinted and drawn, and the border style.
/// Data only. Nothing in it runs.
class ThemePack {
  const ThemePack({
    required this.id,
    required this.name,
    this.author = '',
    this.version = '1.0.0',
    this.description = '',
    required this.colors,
    this.tint,
    this.ramp,
    this.borders = 'single',
    this.preview = '',
    this.builtIn = false,
  });

  final String id;
  final String name;
  final String author;
  final String version;
  final String description;
  final ThemeColors colors;

  /// The colour every glyph is drawn in; null draws each glyph in the cover's own colour.
  final List<int>? tint;

  /// Dark to bright, starting with a space; null uses the built-in ramp.
  final String? ramp;

  /// One of [borderStyles].
  final String borders;

  /// File name of the preview image next to the manifest, or ''.
  final String preview;
  final bool builtIn;

  String get artRamp => ramp ?? _defaultRamp;

  Map<String, Object> toJson() => {
        'schema': themeSchema,
        'id': id,
        'name': name,
        if (author.isNotEmpty) 'author': author,
        'version': version,
        if (description.isNotEmpty) 'description': description,
        'colors': {for (final name in ThemeColors.names) name: hex(colors.byName(name))},
        'art': {
          'tint': tint == null ? 'cover' : hex(Color.fromARGB(255, tint![0], tint![1], tint![2])),
          'ramp': ?ramp,
        },
        'borders': borders,
        if (preview.isNotEmpty) 'preview': preview,
      };

  /// Reads and checks a manifest. Every field is checked; anything off is refused with the reason.
  static ThemePack parse(String text) {
    if (utf8.encode(text).length > maxManifestBytes) throw const ThemeError('The theme file is larger than 64 KB.');
    final Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      throw const ThemeError('The theme file is not valid JSON.');
    }
    if (raw is! Map<String, Object?>) throw const ThemeError('The theme file should hold one JSON object.');
    final Map<String, Object?> data = raw;

    String field(String key, {required int max, bool required = true, String fallback = ''}) {
      final value = data[key];
      if (value == null && !required) return fallback;
      if (value is! String || value.trim().isEmpty) throw ThemeError('"$key" should be some text.');
      final trimmed = value.trim();
      if (trimmed.length > max) throw ThemeError('"$key" is longer than $max characters.');
      if (trimmed.runes.any((r) => r < 0x20 || r == 0x7f)) throw ThemeError('"$key" has control characters in it.');
      return trimmed;
    }

    if (data['schema'] != themeSchema) throw const ThemeError('"schema" should be 1.');
    final id = field('id', max: 40);
    if (!validId(id)) throw const ThemeError('"id" should be lower-case letters, digits and dashes, like "night-owl".');
    if (builtInThemes.any((pack) => pack.id == id)) throw ThemeError('"$id" is the name of a built-in theme.');
    final version = field('version', max: 20, required: false, fallback: '1.0.0');
    if (!RegExp(r'^\d+(\.\d+){0,2}$').hasMatch(version)) throw const ThemeError('"version" should look like 1.2.0.');

    final colorsRaw = data['colors'];
    if (colorsRaw is! Map) throw const ThemeError('"colors" should be an object of hex colours.');
    final base = ThemeColors.standard;
    Color colour(String name) {
      final value = colorsRaw[name];
      if (value == null) {
        if (name == 'hover' || name == 'heart' || name == 'rule') return base.byName(name);
        throw ThemeError('"colors.$name" is missing.');
      }
      final parsed = value is String ? parseHex(value) : null;
      if (parsed == null) throw ThemeError('"colors.$name" should be a hex colour like "#1a1b26".');
      return parsed;
    }

    final colors = ThemeColors(
      bg: colour('bg'),
      fg: colour('fg'),
      bright: colour('bright'),
      dim: colour('dim'),
      rule: colour('rule'),
      hover: colour('hover'),
      accent: colour('accent'),
      heart: colour('heart'),
    );
    for (final (name, min) in [('fg', 4.5), ('bright', 4.5), ('accent', 3.0), ('dim', 3.0)]) {
      final ratio = contrast(colors.byName(name), colors.bg);
      if (ratio < min) {
        throw ThemeError('"colors.$name" on "colors.bg" has a contrast of ${ratio.toStringAsFixed(1)}:1; it needs at least ${min.toStringAsFixed(1)}:1 to be readable.');
      }
    }

    final art = data['art'] ?? const <String, Object?>{};
    if (art is! Map) throw const ThemeError('"art" should be an object.');
    List<int>? tint;
    final tintRaw = art['tint'] ?? 'cover';
    if (tintRaw != 'cover') {
      final parsed = tintRaw is String ? parseHex(tintRaw) : null;
      if (parsed == null) throw const ThemeError('"art.tint" should be "cover" or a hex colour.');
      tint = [(parsed.r * 255).round(), (parsed.g * 255).round(), (parsed.b * 255).round()];
    }
    String? artRamp;
    if (art['ramp'] != null) {
      final value = art['ramp'];
      if (value is! String) throw const ThemeError('"art.ramp" should be text.');
      artRamp = checkRamp(value);
    }

    final borders = data['borders'] ?? 'single';
    if (borders is! String || !borderStyles.contains(borders)) throw ThemeError('"borders" should be one of ${borderStyles.join(', ')}.');
    var preview = '';
    if (data['preview'] != null) {
      preview = field('preview', max: 64);
      if (!RegExp(r'^[A-Za-z0-9._-]+\.(png|jpe?g)$').hasMatch(preview) || preview.startsWith('.')) {
        throw const ThemeError('"preview" should be a .png or .jpg file name next to the theme file.');
      }
    }

    return ThemePack(
      id: id,
      name: field('name', max: 40),
      author: field('author', max: 40, required: false),
      version: version,
      description: field('description', max: 200, required: false),
      colors: colors,
      tint: tint,
      ramp: artRamp,
      borders: borders,
      preview: preview,
    );
  }
}

final _defaultRamp = ramp;

bool validId(String id) => RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,38}[a-z0-9])?$').hasMatch(id);

/// A ramp is 4 to 70 different characters from the built-in one, dark to bright, starting with a
/// space; that way every glyph is one the font and the glyph atlas already have.
String checkRamp(String value) {
  if (value.length < 4 || value.length > ramp.length) throw const ThemeError('"art.ramp" should have 4 to ${ramp.length} characters.');
  if (!value.startsWith(' ')) throw const ThemeError('"art.ramp" should start with a space (the darkest step).');
  final seen = <String>{};
  for (final char in value.split('')) {
    if (!ramp.contains(char)) throw ThemeError('"art.ramp" uses "$char", which the art cannot draw. Use characters from: ${ramp.trim()}');
    if (!seen.add(char)) throw ThemeError('"art.ramp" has "$char" twice.');
  }
  return value;
}

Color? parseHex(String text) {
  final match = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(text.trim());
  return match == null ? null : Color(0xff000000 | int.parse(match[1]!, radix: 16));
}

String hex(Color c) => '#${(c.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

/// WCAG relative luminance and contrast ratio.
double luminance(Color c) {
  double channel(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double contrast(Color a, Color b) {
  final la = luminance(a), lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// True for PNG or JPEG bytes no larger than [maxPreviewBytes], judged by the first bytes.
bool validPreview(Uint8List bytes) {
  if (bytes.length > maxPreviewBytes || bytes.length < 8) return false;
  const png = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  final isPng = List.generate(8, (i) => bytes[i] == png[i]).every((ok) => ok);
  final isJpeg = bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff;
  return isPng || isJpeg;
}

/// Compares versions like 1.2.0; true when [a] is newer than [b].
bool newerVersion(String a, String b) {
  List<int> parts(String v) => [...v.split('.').map((part) => int.tryParse(part) ?? 0), 0, 0, 0].take(3).toList();
  final x = parts(a), y = parts(b);
  for (var n = 0; n < 3; n++) {
    if (x[n] != y[n]) return x[n] > y[n];
  }
  return false;
}

ThemePack _builtIn(String id, Color accent, List<int>? tint, String description) => ThemePack(
      id: id,
      name: id,
      author: 'ascii-music',
      description: description,
      colors: ThemeColors.standard.withAccent(accent),
      tint: tint,
      builtIn: true,
    );

/// Today's five colour themes, unchanged.
final builtInThemes = <ThemePack>[
  _builtIn('cover', const Color(0xffe6a23c), null, 'Each glyph in the colour of the cover beneath it.'),
  _builtIn('green', const Color(0xff46f078), [70, 255, 120], 'Phosphor green.'),
  _builtIn('amber', const Color(0xffffb03c), [255, 176, 60], 'Amber monitor.'),
  _builtIn('ice', const Color(0xff6ecdff), [110, 205, 255], 'Cold blue.'),
  _builtIn('white', const Color(0xffebebf0), [235, 235, 240], 'Plain white.'),
];

/// The built-in themes and the installed ones, found by id.
class ThemeRegistry {
  static final Map<String, ThemePack> _installed = {};

  static List<ThemePack> get all => [...builtInThemes, ..._installed.values];
  static List<ThemePack> get installed => _installed.values.toList();

  static ThemePack byId(String id) => builtInThemes.where((pack) => pack.id == id).firstOrNull ?? _installed[id] ?? builtInThemes.first;
  static bool has(String id) => builtInThemes.any((pack) => pack.id == id) || _installed.containsKey(id);

  static void setInstalled(Iterable<ThemePack> packs) {
    _installed
      ..clear()
      ..addEntries(packs.map((pack) => MapEntry(pack.id, pack)));
  }
}
