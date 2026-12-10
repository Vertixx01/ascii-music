import 'dart:math' as math;
import 'dart:typed_data';

/// Turns the latest stretch of output samples into byte levels per frequency bin, the way a
/// browser's analyser node does: Blackman window, FFT, smoothing over time, then decibels mapped
/// from -100..-30 dB onto 0..255.
class Spectrum {
  Spectrum() {
    for (var n = 0; n < _windowSize; n++) {
      final x = 2 * math.pi * n / (_windowSize - 1);
      _window[n] = 0.42 - 0.5 * math.cos(x) + 0.08 * math.cos(2 * x);
    }
    for (var i = 0; i < _size; i++) {
      var j = 0;
      for (var bit = 0; bit < _bits; bit++) {
        if (i & (1 << bit) != 0) j |= 1 << (_bits - 1 - bit);
      }
      _reverse[i] = j;
    }
    for (var k = 0; k < _size ~/ 2; k++) {
      _cos[k] = math.cos(-2 * math.pi * k / _size);
      _sin[k] = math.sin(-2 * math.pi * k / _size);
    }
  }

  static const _windowSize = 256;
  static const _size = 1024;
  static const _bits = 10;
  static const bins = _size ~/ 2;
  static const _smoothing = 0.6;
  static const _minDb = -100.0;
  static const _maxDb = -30.0;

  final _window = Float64List(_windowSize);
  final _reverse = Int32List(_size);
  final _cos = Float64List(_size ~/ 2);
  final _sin = Float64List(_size ~/ 2);
  final _re = Float64List(_size);
  final _im = Float64List(_size);
  final _smoothed = Float64List(bins);
  final _bytes = Uint8List(bins);

  /// Level of the bass (about 40–170 Hz) in the last window, in dB and never clipped: loud
  /// recordings hold the byte levels at the top, so beats are found from this instead.
  double bassDb = _minDb;

  void reset() => _smoothed.fillRange(0, bins, 0);

  /// @param samples the latest output samples (channels summed)
  /// @param scale multiplier that brings them back to the level before the volume control
  Uint8List analyse(Float32List samples, double scale) {
    _re.fillRange(0, _size, 0);
    _im.fillRange(0, _size, 0);
    final count = math.min(samples.length, _windowSize);
    for (var n = 0; n < count; n++) {
      _re[_reverse[n]] = samples[n] * scale * _window[n];
    }
    // Iterative radix-2 FFT over the bit-reversed input.
    for (var span = 2; span <= _size; span <<= 1) {
      final half = span >> 1;
      final stride = _size ~/ span;
      for (var start = 0; start < _size; start += span) {
        for (var k = 0; k < half; k++) {
          final c = _cos[k * stride];
          final s = _sin[k * stride];
          final a = start + k;
          final b = a + half;
          final tr = _re[b] * c - _im[b] * s;
          final ti = _re[b] * s + _im[b] * c;
          _re[b] = _re[a] - tr;
          _im[b] = _im[a] - ti;
          _re[a] += tr;
          _im[a] += ti;
        }
      }
    }
    // The window covers a quarter of the transform: scale as if it filled it.
    const norm = 1 / _windowSize;
    var bassPower = 0.0;
    for (var k = 1; k <= 4; k++) {
      bassPower += (_re[k] * _re[k] + _im[k] * _im[k]) * norm * norm;
    }
    bassDb = bassPower > 1e-10 ? 10 * math.log(bassPower / 4) / math.ln10 : _minDb;
    for (var k = 0; k < bins; k++) {
      final magnitude = math.sqrt(_re[k] * _re[k] + _im[k] * _im[k]) * norm;
      final value = _smoothed[k] = _smoothing * _smoothed[k] + (1 - _smoothing) * magnitude;
      final db = value > 0 ? 20 * math.log(value) / math.ln10 : _minDb;
      final byte = (255 * (db - _minDb) / (_maxDb - _minDb)).floor();
      _bytes[k] = byte < 0 ? 0 : (byte > 255 ? 255 : byte);
    }
    return _bytes;
  }
}
