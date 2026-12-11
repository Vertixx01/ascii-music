import 'dart:math' as math;

/// Estimates tempo from the times of detected beats.
class TempoTracker {
  TempoTracker({this.keep = 32, this.minBeats = 6});

  final int keep;
  final int minBeats;
  final List<double> _times = [];

  /// Records a beat at [seconds] (any monotonic clock).
  void beat(double seconds) {
    if (_times.isNotEmpty) {
      final gap = seconds - _times.last;
      // Faster than 240 bpm is a double trigger; skip it.
      if (gap < 0.25) return;
      // A long silence starts a new estimate.
      if (gap > 2) {
        _times.clear();
        _bpm = 0;
      }
      _dirty = true;
    }
    _times.add(seconds);
    if (_times.length > keep) _times.removeAt(0);
    _dirty = true;
  }

  void reset() {
    _times.clear();
    _bpm = 0;
    _jumps = 0;
    _dirty = true;
  }

  /// Beats per minute, rounded; 0 until there are enough beats to say.
  ///
  /// Takes the most common gap between beats (each gap folded into 70–180 bpm, so a missed beat
  /// still counts towards the right tempo), then averages the gaps close to it. Stray hits such as
  /// claps make odd gaps that rarely agree with each other, so they don't move the peak.
  int get bpm {
    if (_times.length < minBeats) return 0;
    if (_dirty) {
      _dirty = false;
      final next = _estimate();
      // Small moves show at once; a big jump has to hold for three beats, so one odd stretch
      // (a fill, a break) doesn't make the number flicker.
      if (_bpm == 0 || (next - _bpm).abs() <= _bpm * 0.06) {
        _bpm = next;
        _jumps = 0;
      } else if (++_jumps >= 3) {
        _bpm = next;
        _jumps = 0;
      }
    }
    return _bpm;
  }

  int _jumps = 0;

  int _bpm = 0;
  bool _dirty = true;

  static double _fold(double bpm) {
    while (bpm < 70) {
      bpm *= 2;
    }
    while (bpm >= 180) {
      bpm /= 2;
    }
    return bpm;
  }

  int _estimate() {
    final tempos = [for (var i = 1; i < _times.length; i++) _fold(60 / (_times[i] - _times[i - 1]))];
    // A smoothed histogram on a half-bpm grid; its peak is the tempo most gaps agree on.
    var peak = 0.0;
    var peakScore = 0.0;
    for (var candidate = 70.0; candidate < 180; candidate += 0.5) {
      var score = 0.0;
      for (final t in tempos) {
        final d = (t - candidate) / 3;
        score += math.exp(-d * d / 2);
      }
      if (score > peakScore) {
        peakScore = score;
        peak = candidate;
      }
    }
    final near = [for (final t in tempos) if ((t - peak).abs() <= peak * 0.06) t];
    if (near.isEmpty) return peak.round();
    return (near.reduce((a, b) => a + b) / near.length).round();
  }

  /// Seconds per beat at the current estimate, or null.
  double? get period {
    final b = bpm;
    return b == 0 ? null : 60 / b;
  }
}
