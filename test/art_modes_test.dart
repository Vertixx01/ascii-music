import 'dart:typed_data';

import 'package:ascii_music/art/ascii_view.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 512-bin spectrum: a kick (loud low bins) every [period] seconds over a [floor] bed.
Uint8List frameAt(double t, {double period = 0.5, int kick = 255, int floor = 40}) {
  final f = Uint8List(512)..fillRange(0, 512, floor);
  if (period > 0 && t % period < 0.08) f.fillRange(0, 24, kick);
  return f;
}

void run(AsciiView view, double seconds, Uint8List Function(double t) spectrum, [double start = 0]) {
  const dt = 1 / 60;
  for (var t = start; t < start + seconds; t += dt) {
    view.render(spectrum(t), dt);
  }
}

void main() {
  test('kicks at 120 bpm read as 120 bpm', () {
    final view = AsciiView();
    run(view, 10, (t) => frameAt(t));
    expect(view.bpm, 120);
  });

  test('auto starts quiet and moves to a busy mode once the beat is steady', () {
    final view = AsciiView()..setVisual('auto');
    run(view, 6, (t) => frameAt(t, period: 0, floor: 5));
    expect(view.activeVisual, 'drift');
    expect(view.modeLabel, 'auto: drift');
    run(view, 30, (t) => frameAt(t, period: 0.4, floor: 120), 6);
    expect(['matrix', 'shock'], contains(view.activeVisual));
  });

  test('auto changes its first guess soon, then holds each pick for 16 seconds', () {
    final view = AsciiView()..setVisual('auto');
    run(view, 10, (t) => frameAt(t, period: 0.4, floor: 120));
    final picked = view.activeVisual;
    expect(picked, isNot('drift'));
    // The music goes quiet straight away: the pick still holds.
    run(view, 10, (t) => frameAt(t, period: 0, floor: 5), 10);
    expect(view.activeVisual, picked);
    run(view, 15, (t) => frameAt(t, period: 0, floor: 5), 20);
    expect(view.activeVisual, 'drift');
  });
}
