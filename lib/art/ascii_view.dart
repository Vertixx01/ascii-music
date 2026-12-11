import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../audio/tempo.dart';
import '../core/settings.dart';
import '../core/theme_pack.dart';
import 'glyphs.dart';

const _bands = 24;

/// Cells darker than this are left empty, which gives the art its ragged edges.
const threshold = 0.07;
const _revealSeconds = 0.9;
const _maxRings = 4;
const _maxSparks = 160;
const _sparkSeconds = 0.28;
const _glowSize = 48;
const background = Color(0xff07070c);

/// Braille dot bits for the 2×4 samples of a cell, in sample order (row by row, left then right).
const _dotBits = [0x01, 0x08, 0x02, 0x10, 0x04, 0x20, 0x40, 0x80];

/// The moods `auto` sorts the music into, and the modes it picks for each.
const _autoModes = {
  'quiet': ['drift'],
  'steady': ['radial', 'ripple'],
  'busy': ['matrix', 'shock'],
};

class _Bucket {
  _Bucket(this.color, this.cells);
  final int color;
  final Int32List cells;
}

/// The cover as coloured characters that move with the music. Owns the state; [AsciiPainter]
/// draws it.
class AsciiView extends ChangeNotifier {
  /// Glyphs drawn in the last frame.
  int letters = 0;

  /// Smoothed levels from the last frame (0..1), for UI that wants to move with the music.
  double bass = 0;
  double level = 0;

  /// Jumps to 1 on each detected beat, then decays.
  double kick = 0;

  final _random = math.Random();
  ui.Image? _source;
  bool _contain = false;

  String _visual = 'radial';

  /// The mode being drawn: the same as [_visual], except under `auto`.
  String _mode = 'radial';
  bool _braille = false;
  String _theme = 'cover';

  /// Atlas index of each step of the theme's ramp, dark to bright.
  List<int> _glyphs = glyphIndices(ramp);
  double _fontPx = 9;
  double _gain = 1;
  double _glow = 0;
  bool _clear = false;

  double _dpr = 1;
  Size _size = Size.zero;
  int cols = 0;
  int rows = 0;
  double cellW = 0;
  double cellH = 0;
  GlyphAtlas? _atlas;
  int _atlasToken = 0;
  int _sampleToken = 0;

  Float32List _lum = Float32List(0);

  /// Distance from the centre, 0..1.
  Float32List _dist = Float32List(0);
  Float32List _phase = Float32List(0);
  Int8List _jitter = Int8List(0);
  List<_Bucket> _buckets = [];

  /// A blurred, tiny copy of the image, stretched behind the glyphs as a colour wash.
  ui.Image? _glowImage;

  final _energy = Float32List(_bands);
  double _reveal = 1;
  double _time = 0;
  bool _dirty = true;

  // Beat tracking.
  double _bassAverage = 0;
  double _beatCooldown = 0;
  final _tempo = TempoTracker();

  // Onsets: jumps in the unclipped bass level, against the spread of recent jumps.
  final _flux = Float32List(90);
  int _fluxAt = 0;
  double _lastBassDb = -100;
  final _bassPower = Float64List(3);
  int _bassPowerAt = 0;
  double _stepPower = 0;
  double _stepTime = 0;
  double _sinceOnset = 9;
  final List<double> _beatTimes = [];

  /// Loudness smoothed over about 1.5 s, for `drift`.
  double _calm = 0;
  double _wavePhase = 0;
  double _ripplePhase = 0;

  // `auto`: loudness over a few seconds, how long the current pick has held, and how long a
  // different mood has been asked for.
  double _autoLevel = 0;
  double _autoHeld = 0;
  double _autoWanted = 0;
  int _autoTurn = 0;

  // Per-effect state.
  double _scan = 0;
  Float32List _rainHead = Float32List(0);
  Float32List _matrixHead = Float32List(0);
  Float32List _matrixSpeed = Float32List(0);
  double _matrixPush = 0;
  Uint8List _glyphSeed = Uint8List(0);

  /// Braille: eight luminance samples per cell, 0..255.
  Uint8List _sub = Uint8List(0);
  Float32List _rowOffset = Float32List(0);
  Int8List _rowShift = Int8List(0);
  double _glitchLeft = 0;
  final List<double> _rings = [];
  final _sparkCell = Int32List(_maxSparks);
  final _sparkLife = Float32List(_maxSparks);
  int _sparks = 0;

  // What the painter draws: one atlas sprite per glyph.
  Float32List _transforms = Float32List(0);
  Float32List _rects = Float32List(0);
  Int32List _colors = Int32List(0);
  int _spriteCount = 0;
  double _zoom = 1;
  double _glowAlpha = 0;

  bool get transparent => _clear;

  /// The mode being drawn now (under `auto`, the one it picked).
  String get activeVisual => _mode;

  /// What to call the mode on screen: "auto: drift" while auto is choosing.
  String get modeLabel => _visual == 'auto' ? 'auto: $_mode' : _visual;

  /// Estimated tempo of what is playing, 0 when unknown.
  int get bpm => _tempo.bpm;

  /// [contain] letterboxes the whole image instead of cropping it to fill the view.
  /// The view owns [source] from here on and releases it when the next image replaces it.
  void setImage(ui.Image? source, {bool contain = false}) {
    // A picture already recorded from the old image keeps its own reference, so this is safe mid-sample.
    if (_source != source) _source?.dispose();
    _source = source;
    _contain = contain;
    _reveal = 0;
    _tempo.reset();
    _beatTimes.clear();
    // A new track: auto's first pick is a guess, so let it change after a few seconds.
    _autoHeld = _firstHold;
    _rebuild();
  }

  void setVisual(String visual) {
    if (visual == _visual) return;
    _visual = visual;
    _autoHeld = _firstHold;
    _autoWanted = 0;
    _enter(visual == 'auto' ? _autoPick() : visual);
  }

  /// Switches the drawn mode and clears what the last one left behind.
  void _enter(String mode) {
    _mode = mode;
    _jitter.fillRange(0, _jitter.length, 0);
    _rowShift.fillRange(0, _rowShift.length, 0);
    _rings.clear();
    _glitchLeft = 0;
    _dirty = true;
  }

  void setTheme(String theme) {
    final glyphs = glyphIndices(ThemeRegistry.byId(theme).artRamp);
    if (theme == _theme && _sameList(glyphs, _glyphs)) return;
    _theme = theme;
    _glyphs = glyphs;
    _rebuild();
  }

  void setFontSize(int px) {
    final next = px.clamp(fontMin, fontMax).toDouble();
    if (next == _fontPx) return;
    _fontPx = next;
    _layout();
  }

  /// `letters` or `braille`.
  void setGlyphSet(String set) {
    final braille = set == 'braille';
    if (braille == _braille) return;
    _braille = braille;
    if (_size != Size.zero) _layout();
  }

  void setIntensity(String intensity) => _gain = intensities[intensity] ?? 1;

  /// Leaves the background see-through, for looks that put something behind the art.
  void setTransparent(bool on) {
    if (on == _clear) return;
    _clear = on;
    _dirty = true;
  }

  /// Draws the next frame even if nothing moved (a recording needs every frame).
  void redraw() => _dirty = true;

  /// Strength of the colour wash behind the glyphs, 0 (off) to 1.
  void setGlow(double strength) {
    _glow = strength.clamp(0, 1).toDouble();
    _dirty = true;
  }

  void resize(Size size, double dpr) {
    if (size == _size && dpr == _dpr && _atlas != null) return;
    final dprChanged = dpr != _dpr;
    _size = size;
    _dpr = dpr;
    _layout(rebuildAtlas: dprChanged || _atlas == null);
  }

  void _layout({bool rebuildAtlas = true}) {
    cellW = GlyphAtlas.measure(_fontPx);
    cellH = _fontPx * lineHeight;
    cols = math.max(1, (_size.width / cellW).ceil());
    rows = math.max(1, (_size.height / cellH).ceil());
    if (rebuildAtlas || _atlas == null || _atlas!.fontPx != _fontPx || _atlas!.dpr != _dpr || _atlas!.braille != _braille) {
      final token = ++_atlasToken;
      final fontPx = _fontPx;
      final dpr = _dpr;
      unawaited(GlyphAtlas.build(fontPx, dpr, braille: _braille).then((atlas) {
        if (token != _atlasToken) {
          atlas.dispose();
          return;
        }
        _atlas?.dispose();
        _atlas = atlas;
        _dirty = true;
        notifyListeners();
      }));
    }
    _rebuild();
  }

  /// Samples the image into the cell grid: one luminance and one colour per cell.
  void _rebuild() {
    final count = cols * rows;
    _dirty = true;
    _buckets = [];
    _sparks = 0;
    _lum = Float32List(count);
    _dist = Float32List(count);
    _phase = Float32List(count);
    _jitter = Int8List(count);
    _rowOffset = Float32List(rows);
    _rowShift = Int8List(rows);
    _rainHead = Float32List.fromList(List.generate(cols, (_) => _random.nextDouble()));
    _matrixHead = Float32List.fromList(List.generate(cols, (_) => _random.nextDouble()));
    _matrixSpeed = Float32List.fromList(List.generate(cols, (_) => 0.6 + 0.8 * _random.nextDouble()));
    _glyphSeed = Uint8List.fromList(List.generate(count, (_) => _random.nextInt(256)));
    _sub = Uint8List(_braille ? count * 8 : 0);
    _ensureCapacity(count);
    final token = ++_sampleToken;
    final source = _source;
    if (source == null || count <= 1) return;
    unawaited(_sample(source, token, cols, rows));
  }

  void _ensureCapacity(int count) {
    final needed = count + _maxSparks;
    if (_colors.length >= needed) return;
    _transforms = Float32List(needed * 4);
    _rects = Float32List(needed * 4);
    _colors = Int32List(needed);
  }

  Future<void> _sample(ui.Image source, int token, int cols, int rows) async {
    // Fit the image to the grid's on-screen aspect ratio: centre-crop to fill,
    // or shrink to fit inside when `contain` is set.
    final sourceW = source.width.toDouble();
    final sourceH = source.height.toDouble();
    final targetAspect = (cols * cellW) / (rows * cellH);
    final sourceAspect = sourceW / sourceH;
    var sw = sourceW;
    var sh = sourceH;
    var dw = cols.toDouble();
    var dh = rows.toDouble();
    if (_contain) {
      if (sourceAspect > targetAspect) {
        dh = rows * targetAspect / sourceAspect;
      } else {
        dw = cols * sourceAspect / targetAspect;
      }
    } else if (sourceAspect > targetAspect) {
      sw = sh * targetAspect;
    } else {
      sh = sw / targetAspect;
    }
    final sx = (sourceW - sw) / 2;
    final sy = (sourceH - sh) / 2;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Rect.fromLTWH(0, 0, cols.toDouble(), rows.toDouble()), Paint()..color = const Color(0xff000000));
    canvas.drawImageRect(
      source,
      Rect.fromLTWH(sx, sy, sw, sh),
      Rect.fromLTWH((cols - dw) / 2, (rows - dh) / 2, dw, dh),
      Paint()..filterQuality = FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final sampled = await picture.toImage(cols, rows);
    picture.dispose();
    final data = await sampled.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (token != _sampleToken || data == null) {
      sampled.dispose();
      return;
    }
    final px = data.buffer.asUint8List();
    final count = cols * rows;

    var lo = 1.0;
    var hi = 0.0;
    for (var i = 0; i < count; i++) {
      final l = (0.2126 * px[i * 4] + 0.7152 * px[i * 4 + 1] + 0.0722 * px[i * 4 + 2]) / 255;
      _lum[i] = l;
      if (l < lo) lo = l;
      if (l > hi) hi = l;
    }
    // Stretch contrast so the darkest part of the cover falls away to black,
    // unless the cover is nearly flat (stretching would only amplify noise).
    final stretch = hi - lo > 0.15;
    final tint = ThemeRegistry.byId(_theme).tint;

    // Braille: the same picture at 2×4 samples per cell, on the same contrast stretch.
    if (_braille && _sub.length == count * 8) {
      final subRecorder = ui.PictureRecorder();
      Canvas(subRecorder)
        ..drawRect(Rect.fromLTWH(0, 0, cols * 2.0, rows * 4.0), Paint()..color = const Color(0xff000000))
        ..drawImageRect(
          source,
          Rect.fromLTWH(sx, sy, sw, sh),
          Rect.fromLTWH((cols - dw), (rows - dh) * 2, dw * 2, dh * 4),
          Paint()..filterQuality = FilterQuality.high,
        );
      final subPicture = subRecorder.endRecording();
      final subImage = await subPicture.toImage(cols * 2, rows * 4);
      subPicture.dispose();
      final subData = await subImage.toByteData(format: ui.ImageByteFormat.rawRgba);
      subImage.dispose();
      if (token != _sampleToken || subData == null) {
        sampled.dispose();
        return;
      }
      final spx = subData.buffer.asUint8List();
      final sub = _sub;
      final w = cols * 2;
      for (var y = 0; y < rows * 4; y++) {
        for (var x = 0; x < w; x++) {
          final o = (y * w + x) * 4;
          var l = (0.2126 * spx[o] + 0.7152 * spx[o + 1] + 0.0722 * spx[o + 2]) / 255;
          if (stretch) l = ((l - lo) / (hi - lo)).clamp(0.0, 1.0);
          sub[((y >> 2) * cols + (x >> 1)) * 8 + (y & 3) * 2 + (x & 1)] = (l * 255).round();
        }
      }
    }

    final groups = <int, List<int>>{};
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        final i = y * cols + x;
        final l = stretch ? (_lum[i] - lo) / (hi - lo) : _lum[i];
        _lum[i] = l;
        _phase[i] = _random.nextDouble();
        final dx = (x + 0.5) / cols - 0.5;
        final dy = (y + 0.5) / rows - 0.5;
        _dist[i] = math.min(1, math.sqrt(dx * dx + dy * dy) / 0.7071);

        if (l < threshold * 0.5) continue; // never visible, even at full energy

        double r, g, b;
        if (tint != null) {
          r = tint[0].toDouble();
          g = tint[1].toDouble();
          b = tint[2].toDouble();
        } else {
          // Boost saturation so tinted glyphs stay vivid on black.
          r = px[i * 4].toDouble();
          g = px[i * 4 + 1].toDouble();
          b = px[i * 4 + 2].toDouble();
          final gray = (r + g + b) / 3;
          r = math.max(0, gray + (r - gray) * 1.35);
          g = math.max(0, gray + (g - gray) * 1.35);
          b = math.max(0, gray + (b - gray) * 1.35);
        }
        // Lift brightness: even dim cells must be legible.
        final scale = (120 + 135 * l) / math.max(math.max(r, g), math.max(b, 1));
        final key = (math.min(15, (r * scale).floor() >> 4) << 8) | (math.min(15, (g * scale).floor() >> 4) << 4) | math.min(15, (b * scale).floor() >> 4);
        (groups[key] ??= []).add(i);
      }
    }

    // Cells are grouped by quantised colour, which keeps the palette small and stable.
    _buckets = [
      for (final entry in groups.entries)
        _Bucket(
          (((entry.key >> 8) & 15) * 17) << 16 | (((entry.key >> 4) & 15) * 17) << 8 | ((entry.key & 15) * 17),
          Int32List.fromList(entry.value),
        ),
    ];

    // The colour wash: the sampled image shrunk and blurred, in the theme's tint if it has one.
    final glowRecorder = ui.PictureRecorder();
    final glow = Canvas(glowRecorder);
    final saturate = _saturation(tint != null ? 0 : 1.7);
    glow.saveLayer(null, Paint()..imageFilter = ui.ImageFilter.compose(outer: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5, tileMode: TileMode.clamp), inner: ColorFilter.matrix(saturate)));
    // Overdraw the edges so the blur has no dark border.
    glow.drawImageRect(sampled, Rect.fromLTWH(0, 0, cols.toDouble(), rows.toDouble()), const Rect.fromLTWH(-6, -6, _glowSize + 12, _glowSize + 12), Paint()..filterQuality = FilterQuality.medium);
    glow.restore();
    if (tint != null) {
      glow.drawRect(const Rect.fromLTWH(0, 0, _glowSize * 1.0, _glowSize * 1.0), Paint()
        ..color = Color.fromARGB(255, tint[0], tint[1], tint[2])
        ..blendMode = BlendMode.multiply);
    }
    final glowPicture = glowRecorder.endRecording();
    final glowImage = await glowPicture.toImage(_glowSize, _glowSize);
    glowPicture.dispose();
    sampled.dispose();
    if (token != _sampleToken) {
      glowImage.dispose();
      return;
    }
    _glowImage?.dispose();
    _glowImage = glowImage;
    _dirty = true;
    notifyListeners();
  }

  static List<double> _saturation(double s) {
    const rw = 0.2126, gw = 0.7152, bw = 0.0722;
    final a = (1 - s) * rw, b = (1 - s) * gw, c = (1 - s) * bw;
    return [a + s, b, c, 0, 0, a, b + s, c, 0, 0, a, b, c + s, 0, 0, 0, 0, 0, 1, 0];
  }

  /// A beat: kick the zoom, launch a shock ring, shuffle the glitch rows.
  void _beat() {
    _tempo.beat(_time);
    _beatTimes.add(_time);
    // Drift ignores beats on purpose: it is for music that shouldn't be shaken.
    if (_mode != 'drift') kick = 1;
    if (_mode == 'matrix') _matrixPush = math.max(_matrixPush, 0.5 + bass * 1.8 * _gain);
    if (_mode == 'shock') {
      if (_rings.length >= _maxRings) _rings.removeAt(0);
      _rings.add(0);
    }
    if (_mode == 'glitch') {
      _glitchLeft = 0.14;
      final reach = math.max(2, (7 * _gain).round());
      for (var y = 0; y < _rowShift.length; y++) {
        _rowShift[y] = _random.nextDouble() < 0.3 ? ((_random.nextDouble() * 2 - 1) * reach).round() : 0;
      }
    }
  }

  /// Reads the spectrum into smoothed bands and advances every effect's clock.
  /// A beat, found as the bass level jumping clearly more than it has lately been jumping.
  bool _onset(double rawDb, double dt) {
    // Frames come at whatever rate the display runs (60, 144, 240 Hz…). Collect the bass power
    // into fixed 1/60 s steps so a beat's rise looks the same on every screen.
    _stepPower += math.pow(10, math.max(-100, rawDb) / 10).toDouble() * dt;
    _stepTime += dt;
    _sinceOnset += dt;
    if (_stepTime < 1 / 60) return false;
    final stepPower = _stepPower / _stepTime;
    _stepPower = 0;
    _stepTime = 0;

    // One window is shorter than a bass wave, so its level swings with the wave's phase:
    // average the last few steps (about 50 ms) first.
    _bassPower[_bassPowerAt] = stepPower;
    _bassPowerAt = (_bassPowerAt + 1) % _bassPower.length;
    var power = 0.0;
    for (final v in _bassPower) {
      power += v;
    }
    final db = 10 * math.log(math.max(1e-10, power / _bassPower.length)) / math.ln10;
    final flux = math.max(0.0, db - _lastBassDb);
    _lastBassDb = db;
    var sum = 0.0, squares = 0.0;
    for (final v in _flux) {
      sum += v;
      squares += v * v;
    }
    final mean = sum / _flux.length;
    final spread = math.sqrt(math.max(0, squares / _flux.length - mean * mean));
    _flux[_fluxAt] = flux;
    _fluxAt = (_fluxAt + 1) % _flux.length;
    if (flux > mean + 1.5 * spread && flux > 2.5 && _sinceOnset > 0.25) {
      _sinceOnset = 0;
      return true;
    }
    return false;
  }

  void _advance(Uint8List? freq, double dt, double? bassDb) {
    final energy = _energy;
    final reactive = _mode != 'static';
    var total = 0.0;
    for (var b = 0; b < _bands; b++) {
      var target = 0.0;
      if (freq != null && reactive) {
        // Log-spaced bins, skipping DC and the near-empty top of the spectrum.
        final top = freq.length * 0.72;
        final from = (2 * math.pow(top / 2, b / _bands)).floor();
        final to = math.max(from + 1, (2 * math.pow(top / 2, (b + 1) / _bands)).floor());
        var sum = 0;
        for (var i = from; i < to; i++) {
          sum += freq[i];
        }
        // Highs carry less energy than bass: tilt them up so they still register.
        target = math.min(1, (sum / (to - from) / 255) * (1 + (1.2 * b) / _bands) * _gain);
      }
      final rate = target > energy[b] ? 30 : 7;
      energy[b] += (target - energy[b]) * (1 - math.exp(-dt * rate));
      total += energy[b];
    }
    level = total / _bands;
    bass = (energy[0] + energy[1] + energy[2]) / 3;
    _time += dt;

    // A beat is bass jumping clear of its own recent average.
    _bassAverage += (bass - _bassAverage) * (1 - math.exp(-dt * 2.5));
    _beatCooldown -= dt;
    kick *= math.exp(-dt * 6);
    var beatNow = false;
    // With the unclipped bass level, beats come from its jumps; without it, from the byte levels.
    final hit = freq != null && bassDb != null ? _onset(bassDb, dt) : bass > 0.2 && bass > _bassAverage * 1.25 + 0.04;
    if (reactive && _beatCooldown <= 0 && hit) {
      _beatCooldown = 0.2;
      beatNow = true;
      _beat();
    }
    while (_beatTimes.isNotEmpty && _time - _beatTimes.first > 8) {
      _beatTimes.removeAt(0);
    }
    _calm += (level - _calm) * (1 - math.exp(-dt / 1.5));
    _autoLevel += (level - _autoLevel) * (1 - math.exp(-dt / 3));
    if (_visual == 'auto' && freq != null) _autoStep(dt, beatNow);

    // With a tempo, wave sways once every four beats and ripple sends a ring every two.
    final beatHz = _tempo.bpm / 60;
    _wavePhase += dt * (beatHz > 0 ? math.pi / 2 * beatHz : 2.6);
    _ripplePhase += dt * (beatHz > 0 ? math.pi * beatHz : 5);

    // The scanline and the rain fall faster when the music is louder.
    _scan = (_scan + dt * (0.12 + level * 1.1)) % 1;
    if (_mode == 'matrix') {
      // Every column falls at its own speed; each bass hit throws them all forward.
      _matrixPush *= math.exp(-dt * 4);
      final head = _matrixHead, speed = _matrixSpeed;
      final pace = 0.1 + level * 0.45 + _matrixPush * 1.3;
      for (var x = 0; x < head.length; x++) {
        head[x] = (head[x] + dt * speed[x] * pace) % 1;
      }
      // Trail characters keep changing, a few percent of them each frame.
      final seeds = _glyphSeed;
      if (seeds.isNotEmpty) {
        final changes = (seeds.length * dt * 2.5).floor() + 1;
        for (var n = 0; n < changes; n++) {
          seeds[_random.nextInt(seeds.length)] = _random.nextInt(256);
        }
      }
    }
    if (_mode == 'rain') {
      final head = _rainHead;
      for (var x = 0; x < head.length; x++) {
        final e = energy[math.min(_bands - 1, (x / head.length * _bands).floor())];
        head[x] = (head[x] + dt * (0.1 + e * 1.4)) % 1;
      }
    }
    for (var n = _rings.length - 1; n >= 0; n--) {
      _rings[n] += dt * 0.9;
      if (_rings[n] > 1.25) _rings.removeAt(n);
    }
    if (_glitchLeft > 0) {
      _glitchLeft -= dt;
      if (_glitchLeft <= 0) _rowShift.fillRange(0, _rowShift.length, 0);
    }

    // Row offsets: a travelling sine for `wave`, the shuffled rows for `glitch`.
    final offset = _rowOffset;
    if (_mode == 'wave') {
      final reach = (bass * 3.2 + level * 2) * cellW;
      for (var y = 0; y < offset.length; y++) {
        offset[y] = math.sin(y * 0.28 + _wavePhase) * reach;
      }
    } else {
      for (var y = 0; y < offset.length; y++) {
        offset[y] = _rowShift[y] * cellW;
      }
    }

    // Sparks: bright treble throws white glyphs across the art for a moment.
    var alive = 0;
    for (var n = 0; n < _sparks; n++) {
      final life = _sparkLife[n] - dt;
      if (life <= 0) continue;
      _sparkCell[alive] = _sparkCell[n];
      _sparkLife[alive++] = life;
    }
    _sparks = alive;
    if (reactive && _mode != 'drift' && _buckets.isNotEmpty) {
      final treble = (energy[_bands - 1] + energy[_bands - 3] + energy[_bands - 5]) / 3;
      final spawn = math.min(_maxSparks - _sparks, (treble * treble * 7 * _gain + _random.nextDouble()).floor());
      for (var n = 0; n < spawn && treble > 0.18; n++) {
        final cells = _buckets[_random.nextInt(_buckets.length)].cells;
        _sparkCell[_sparks] = cells[_random.nextInt(cells.length)];
        _sparkLife[_sparks++] = _sparkSeconds;
      }
    }

    // Flicker: re-roll the character offset of a few random cells, more when it's loud.
    final count = _lum.length;
    if (count > 0) {
      // Drift barely changes its letters.
      final rolls = (level * count * (_mode == 'drift' ? 0.003 : 0.04)).floor();
      for (var n = 0; n < rolls; n++) {
        _jitter[_random.nextInt(count)] = _random.nextInt(9) - 4;
      }
    }
  }

  /// The mood of the last few seconds: few beats or little sound is quiet, many beats is busy.
  String _mood() {
    final rate = _beatTimes.length / 8;
    if (_autoLevel < 0.1 || rate < 0.35) return 'quiet';
    if (rate > 1.5 && _autoLevel > 0.22) return 'busy';
    return 'steady';
  }

  String _autoPick() {
    final choices = _autoModes[_mood()]!;
    return choices[_autoTurn % choices.length];
  }

  /// Under `auto`, moves to another mode when the music has changed mood for a while. A pick
  /// holds at least 16 s, and the change lands on a beat (or anywhere, going quiet).
  /// How long auto's pick has already "held" when it starts: 16 s minus about 4.
  static const _firstHold = 12.0;

  void _autoStep(double dt, bool beatNow) {
    _autoHeld += dt;
    final mood = _mood();
    final current = _autoModes[mood]!.contains(_mode);
    _autoWanted = current ? 0 : _autoWanted + dt;
    if (_autoHeld < 16 || _autoWanted < 3) return;
    if (!beatNow && mood != 'quiet') return;
    _autoTurn++;
    _autoHeld = 0;
    _autoWanted = 0;
    _enter(_autoPick());
  }

  /// Advances one frame. [freq] is the byte spectrum, or null when nothing is playing.
  /// [bassDb], when given, is the unclipped bass level that beats are found from.
  void render(Uint8List? freq, double dt, {double? bassDb}) {
    _advance(freq, dt, bassDb);

    final revealing = _reveal < 1;
    if (revealing) _reveal = math.min(1, _reveal + dt / _revealSeconds);
    final still = level < 0.002 && kick < 0.01 && _sparks == 0 && _rings.isEmpty;
    if (still && !revealing && !_dirty) return; // nothing would change
    _dirty = false;

    final atlas = _atlas;
    if (atlas == null || atlas.fontPx != _fontPx || atlas.braille != _braille) {
      _spriteCount = 0;
      notifyListeners();
      return;
    }

    final energy = _energy;
    final lum = _lum, dist = _dist, phase = _phase, jitter = _jitter;
    final rowOffset = _rowOffset, rainHead = _rainHead, rings = _rings;
    final matrixHead = _matrixHead, glyphSeed = _glyphSeed, sub = _sub;
    final braille = _braille && sub.length == lum.length * 8;
    final brailleBase = atlas.brailleBase;
    final matrix = _mode == 'matrix';
    final calm = math.min(1.0, _calm * 2.5);
    final sweepAt = (_time / 12) % 1;
    final transforms = _transforms, rects = _rects, colors = _colors;
    final scale = 1 / atlas.dpr;
    final inset = atlas.inset;
    final glyphs = _glyphs;
    final last = glyphs.length - 1;
    final lift = 0.12 * kick;
    final count = cols * rows;
    var n = 0;
    for (final bucket in _buckets) {
      final rgb = bucket.color;
      final cells = bucket.cells;
      for (var k = 0; k < cells.length; k++) {
        final i = cells[k];
        if (i >= count || phase[i] > _reveal) continue;
        final x = i % cols;
        final y = i ~/ cols;

        var v = lum[i];
        var alpha = 0.85;
        var head = false;
        switch (_mode) {
          case 'radial':
            // Rings: each cell follows the band for its distance from the centre.
            final e = energy[math.min(_bands - 1, (dist[i] * _bands).floor())];
            v *= 0.85 + 0.45 * e + 0.15 * bass;
            alpha = 0.62 + 0.7 * e + 0.3 * bass;
          case 'spectrum':
            // Bars: a column is lit from the bottom up to its band's level.
            final e = energy[math.min(_bands - 1, (x / cols * _bands).floor())];
            final lit = 1 - y / rows < e * 1.15;
            v *= lit ? 1.2 : 0.7;
            alpha = lit ? 1 : 0.34;
          case 'scan':
            // A bright line sweeping down the art.
            var d = (y / rows - _scan).abs();
            if (d > 0.5) d = 1 - d;
            final glow = math.max(0.0, 1 - d * 7);
            v *= 0.8 + 0.7 * glow + 0.15 * bass;
            alpha = 0.45 + 0.55 * glow + 0.2 * bass;
          case 'wave':
            // Rows sway sideways (see rowOffset); brightness follows the bass.
            v *= 0.85 + 0.4 * bass;
            alpha = 0.6 + 0.5 * bass + 0.4 * level;
          case 'rain':
            // Each column has a falling head with a fading trail behind it.
            var behind = rainHead[x] - y / rows;
            if (behind < 0) behind += 1;
            final trail = math.max(0.0, 1 - behind * 3.5);
            v *= 0.5 + 0.85 * trail;
            alpha = 0.24 + 0.76 * trail;
          case 'matrix':
            // Streams of changing characters with a white head, thrown forward by the bass.
            var behind = matrixHead[x] - y / rows;
            if (behind < 0) behind += 1;
            head = behind * rows < 1;
            final trail = math.max(0.0, 1 - behind * 2.6);
            v *= 0.35 + trail;
            alpha = 0.1 + 0.9 * trail;
          case 'drift':
            // Slow: brightness follows the loudness over seconds, and a soft light crosses
            // the art corner to corner every twelve seconds.
            var d = (x / cols + y / rows) / 2 - sweepAt;
            d -= d.roundToDouble();
            final sweep = math.max(0.0, 1 - d.abs() * 5);
            v *= 0.72 + 0.3 * calm + 0.3 * sweep * sweep;
            alpha = 0.42 + 0.35 * calm + 0.25 * sweep;
          case 'shock':
            // Each beat sends a ring out from the centre.
            var ring = 0.0;
            for (var r = 0; r < rings.length; r++) {
              final near = 1 - (dist[i] - rings[r]).abs() * 9;
              if (near > 0) ring = math.max(ring, near * (1 - rings[r] * 0.6));
            }
            v *= 0.78 + 0.75 * ring + 0.12 * bass;
            alpha = 0.5 + 0.6 * ring + 0.2 * bass;
          case 'glitch':
            // Rows jump sideways on the beat (see rowOffset) and the picture flickers.
            final e = energy[math.min(_bands - 1, (dist[i] * _bands).floor())];
            v *= 0.85 + 0.35 * e;
            alpha = _glitchLeft > 0 && rowOffset[y] != 0 ? 1 : 0.6 + 0.5 * e;
          case 'ripple':
            // Standing rings that travel outward, deeper when it's louder.
            final swell = 0.5 + 0.5 * math.sin(dist[i] * 20 - _ripplePhase);
            final depth = math.min(1.0, 0.25 + level * 2.2);
            v *= 0.72 + 0.6 * swell * depth;
            alpha = 0.45 + 0.55 * swell * depth + 0.15 * bass;
        }
        int index;
        if (braille) {
          // A dot is lit where its own sample, scaled the way the effect scaled the cell, is bright.
          final l = lum[i];
          final gain = l > 0.004 ? v / l : 0.0;
          if (gain <= 0) continue;
          final cut = 107 / gain;
          final o8 = i * 8;
          var pattern = 0;
          for (var d = 0; d < 8; d++) {
            if (sub[o8 + d] > cut) pattern |= _dotBits[d];
          }
          if (pattern == 0) continue;
          index = brailleBase + pattern;
        } else {
          if (v < threshold) continue;
          if (matrix) {
            // Matrix draws from the denser two thirds of the ramp, whatever the cover's shade.
            index = last ~/ 3 + glyphSeed[i] % (last - last ~/ 3) + 1;
            if (index > last) index = last;
          } else {
            index = (math.min(1.0, v) * last).floor() + jitter[i];
            index = index < 1 ? 1 : (index > last ? last : index);
          }
          index = glyphs[index];
        }
        alpha += lift;
        if (alpha > 1) alpha = 1;
        final o = n * 4;
        transforms[o] = scale;
        transforms[o + 1] = 0;
        transforms[o + 2] = x * cellW + rowOffset[y] - inset;
        transforms[o + 3] = y * cellH - inset;
        atlas.rectFor(index, rects, n);
        colors[n] = head ? 0xffffffff : ((alpha * 255).round() << 24) | rgb;
        n++;
      }
    }
    letters = n;

    if (_sparks > 0) {
      final star = atlas.indexOf('*');
      final plus = atlas.indexOf('+');
      for (var s = 0; s < _sparks; s++) {
        final i = _sparkCell[s];
        if (i >= count || phase[i] > _reveal) continue;
        final y = i ~/ cols;
        final o = n * 4;
        transforms[o] = scale;
        transforms[o + 1] = 0;
        transforms[o + 2] = (i % cols) * cellW + rowOffset[y] - inset;
        transforms[o + 3] = y * cellH - inset;
        atlas.rectFor(s.isOdd ? star : plus, rects, n);
        colors[n] = (((_sparkLife[s] / _sparkSeconds).clamp(0, 1) * 255).round() << 24) | 0xffffff;
        n++;
      }
    }
    _spriteCount = n;
    // Each beat pushes the whole picture outward a touch.
    _zoom = kick > 0.01 && _mode != 'drift' ? 1 + 0.028 * kick * _gain : 1;
    final glowLift = _mode == 'drift' ? 0.5 * _calm : 0.4 * bass + 0.18 * kick;
    _glowAlpha = _glow > 0 && _glowImage != null ? math.min(0.9, _glow * (0.3 + glowLift)) : 0;
    notifyListeners();
  }

  void paint(Canvas canvas, Size size) {
    if (!_clear) canvas.drawRect(Offset.zero & size, Paint()..color = ThemeRegistry.byId(_theme).colors.bg);
    final glowImage = _glowImage;
    if (_glowAlpha > 0 && glowImage != null) {
      canvas.drawImageRect(
        glowImage,
        Rect.fromLTWH(0, 0, glowImage.width.toDouble(), glowImage.height.toDouble()),
        Offset.zero & size,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..color = Color.fromRGBO(255, 255, 255, _glowAlpha),
      );
    }
    final atlas = _atlas;
    if (atlas == null || _spriteCount == 0) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (_zoom != 1) {
      canvas.translate(size.width / 2, size.height / 2);
      canvas.scale(_zoom);
      canvas.translate(-size.width / 2, -size.height / 2);
    }
    canvas.drawRawAtlas(
      atlas.image,
      Float32List.sublistView(_transforms, 0, _spriteCount * 4),
      Float32List.sublistView(_rects, 0, _spriteCount * 4),
      Int32List.sublistView(_colors, 0, _spriteCount),
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.low,
    );
    canvas.restore();
  }

  /// The art as plain text, without the audio reaction.
  String toText() {
    final chars = ThemeRegistry.byId(_theme).artRamp;
    final last = chars.length - 1;
    final braille = _braille && _sub.length == _lum.length * 8;
    final lines = <String>[];
    for (var y = 0; y < rows; y++) {
      final line = StringBuffer();
      for (var x = 0; x < cols; x++) {
        final i = y * cols + x;
        if (braille) {
          var pattern = 0;
          for (var d = 0; d < 8; d++) {
            if (_sub[i * 8 + d] > 107) pattern |= _dotBits[d];
          }
          // U+2800 is blank but not whitespace; a space keeps lines trimmable.
          line.write(pattern == 0 ? ' ' : String.fromCharCode(0x2800 + pattern));
          continue;
        }
        final l = i < _lum.length ? _lum[i] : 0.0;
        line.write(l < threshold ? ' ' : chars[math.max(1, (math.min(1.0, l) * last).floor())]);
      }
      lines.add(line.toString().trimRight());
    }
    return lines.join('\n');
  }

  @override
  void dispose() {
    _atlas?.dispose();
    _glowImage?.dispose();
    _source?.dispose();
    super.dispose();
  }
}

class AsciiPainter extends CustomPainter {
  AsciiPainter(this.view) : super(repaint: view);
  final AsciiView view;

  @override
  void paint(Canvas canvas, Size size) => view.paint(canvas, size);

  @override
  bool shouldRepaint(AsciiPainter oldDelegate) => oldDelegate.view != view;
}

/// Stand-in artwork for tracks without a cover: the title in gradient block letters.
Future<ui.Image> titleImage(String title) async {
  const size = 600.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, size, size), Paint()..color = const Color(0xff000000));

  final words = title.toUpperCase().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).take(6).toList();
  if (words.isEmpty) words.add('?');
  TextPainter painterFor(String word, double fontPx, Paint? paint) => TextPainter(
        text: TextSpan(
          text: word,
          style: TextStyle(fontSize: fontPx, fontWeight: FontWeight.w900, height: 1, foreground: paint, color: paint == null ? const Color(0xffffffff) : null),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  var fontPx = 150.0;
  var widest = 0.0;
  for (final word in words) {
    final painter = painterFor(word, fontPx, null);
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  fontPx = math.min(fontPx, math.min(fontPx * size * 0.86 / widest, size * 0.8 / words.length));
  final gradient = Paint()
    ..shader = ui.Gradient.linear(Offset.zero, const Offset(size, size), [const Color(0xff5b8cff), const Color(0xffff5fb0)]);
  final top = size / 2 - (words.length - 1) * fontPx / 2;
  for (var i = 0; i < words.length; i++) {
    final painter = painterFor(words[i], fontPx, gradient);
    painter.paint(canvas, Offset(size / 2 - painter.width / 2, top + i * fontPx - painter.height / 2));
    painter.dispose();
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.toInt(), size.toInt());
  picture.dispose();
  return image;
}

/// A small, still ASCII picture of an image, centre-cropped to a square: an album tile.
/// [size] is the tile's side on screen in logical pixels.
Future<ui.Image> drawStill(ui.Image source, String theme, double size, double dpr, {double fontPx = 6}) async {
  final atlas = await GlyphAtlas.build(fontPx, dpr);
  final cols = math.max(1, (size / atlas.cellW).ceil());
  final rows = math.max(1, (size / atlas.cellH).ceil());
  final side = math.min(source.width, source.height).toDouble();

  final sampleRecorder = ui.PictureRecorder();
  Canvas(sampleRecorder).drawImageRect(
    source,
    Rect.fromLTWH((source.width - side) / 2, (source.height - side) / 2, side, side),
    Rect.fromLTWH(0, 0, cols.toDouble(), rows.toDouble()),
    Paint()..filterQuality = FilterQuality.high,
  );
  final samplePicture = sampleRecorder.endRecording();
  final sampled = await samplePicture.toImage(cols, rows);
  samplePicture.dispose();
  final data = await sampled.toByteData(format: ui.ImageByteFormat.rawRgba);
  sampled.dispose();
  final px = data!.buffer.asUint8List();

  final count = cols * rows;
  final lum = Float32List(count);
  var lo = 1.0;
  var hi = 0.0;
  for (var i = 0; i < count; i++) {
    final l = (0.2126 * px[i * 4] + 0.7152 * px[i * 4 + 1] + 0.0722 * px[i * 4 + 2]) / 255;
    lum[i] = l;
    if (l < lo) lo = l;
    if (l > hi) hi = l;
  }
  final stretch = hi - lo > 0.15;
  final pack = ThemeRegistry.byId(theme);
  final tint = pack.tint;
  final glyphs = glyphIndices(pack.artRamp);
  final last = glyphs.length - 1;
  final transforms = Float32List(count * 4);
  final rects = Float32List(count * 4);
  final colors = Int32List(count);
  var n = 0;
  for (var i = 0; i < count; i++) {
    final l = stretch ? (lum[i] - lo) / (hi - lo) : lum[i];
    if (l < threshold) continue;
    final r = (tint?[0] ?? px[i * 4]).toDouble();
    final g = (tint?[1] ?? px[i * 4 + 1]).toDouble();
    final b = (tint?[2] ?? px[i * 4 + 2]).toDouble();
    // The same lift the main view gives its glyphs, so dim cells stay legible.
    final scale = (120 + 135 * l) / math.max(math.max(r, g), math.max(b, 1));
    final o = n * 4;
    transforms[o] = 1 / dpr;
    transforms[o + 1] = 0;
    transforms[o + 2] = (i % cols) * atlas.cellW - atlas.inset;
    transforms[o + 3] = (i ~/ cols) * atlas.cellH - atlas.inset;
    atlas.rectFor(glyphs[math.max(1, (math.min(1.0, l) * last).floor())], rects, n);
    colors[n] = 0xff000000 | (math.min(255, r * scale).floor() << 16) | (math.min(255, g * scale).floor() << 8) | math.min(255, b * scale).floor();
    n++;
  }

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(dpr);
  canvas.drawRect(Rect.fromLTWH(0, 0, size, size), Paint()..color = pack.colors.bg);
  canvas.clipRect(Rect.fromLTWH(0, 0, size, size));
  canvas.drawRawAtlas(
    atlas.image,
    Float32List.sublistView(transforms, 0, n * 4),
    Float32List.sublistView(rects, 0, n * 4),
    Int32List.sublistView(colors, 0, n),
    BlendMode.modulate,
    null,
    Paint(),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage((size * dpr).round(), (size * dpr).round());
  picture.dispose();
  atlas.dispose();
  return image;
}

/// Decodes a cover image; null when it is unreadable.
Future<ui.Image?> decodeImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    return null;
  }
}

/// Shrinks a cover to a queue thumbnail (centre-cropped square, [px] wide).
Future<ui.Image?> thumbnail(ui.Image cover, int px) async {
  final side = math.min(cover.width, cover.height).toDouble();
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
    cover,
    Rect.fromLTWH((cover.width - side) / 2, (cover.height - side) / 2, side, side),
    Rect.fromLTWH(0, 0, px.toDouble(), px.toDouble()),
    Paint()..filterQuality = FilterQuality.high,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(px, px);
  picture.dispose();
  return image;
}

/// Where each character of [chars] sits in the glyph atlas, which holds the built-in ramp first.
List<int> glyphIndices(String chars) => [for (final char in chars.split('')) math.max(0, ramp.indexOf(char))];

bool _sameList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var n = 0; n < a.length; n++) {
    if (a[n] != b[n]) return false;
  }
  return true;
}
