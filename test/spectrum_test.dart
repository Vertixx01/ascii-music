import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ascii_music/audio/spectrum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a pure tone peaks in its own bin, silence stays at zero', () {
    final spectrum = Spectrum();
    final silent = spectrum.analyse(Float32List(256), 1);
    expect(silent.every((level) => level == 0), isTrue);

    // 64 cycles over 1024 points = bin 64; the 256-sample window gives 16 cycles.
    final tone = Float32List.fromList([for (var n = 0; n < 256; n++) 0.005 * math.sin(2 * math.pi * 16 * n / 256)]);
    Uint8List levels = silent;
    for (var frame = 0; frame < 10; frame++) {
      levels = spectrum.analyse(tone, 1);
    }
    var peak = 0;
    for (var bin = 1; bin < levels.length; bin++) {
      if (levels[bin] > levels[peak]) peak = bin;
    }
    expect(peak, inInclusiveRange(63, 65));
    expect(levels[peak], greaterThan(100));
    expect(levels[400], lessThan(levels[peak] ~/ 2));
  });
}
