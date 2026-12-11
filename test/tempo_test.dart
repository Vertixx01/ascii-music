import 'package:ascii_music/audio/tempo.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TempoTracker feed(Iterable<double> times) {
    final t = TempoTracker();
    for (final s in times) {
      t.beat(s);
    }
    return t;
  }

  test('steady 120 bpm', () {
    expect(feed([for (var i = 0; i < 20; i++) i * 0.5]).bpm, 120);
  });

  test('steady 90 bpm', () {
    expect(feed([for (var i = 0; i < 20; i++) i * 60 / 90]).bpm, 90);
  });

  test('a missed beat does not move the median', () {
    final times = [for (var i = 0; i < 20; i++) i * 0.5]..removeAt(10);
    expect(feed(times).bpm, 120);
  });

  test('double triggers are ignored', () {
    final times = <double>[];
    for (var i = 0; i < 20; i++) {
      times.add(i * 0.5);
      if (i.isEven) times.add(i * 0.5 + 0.05);
    }
    expect(feed(times).bpm, 120);
  });

  test('half-time detection folds up into range', () {
    expect(feed([for (var i = 0; i < 20; i++) i * 1.0]).bpm, 120);
  });

  test('too few beats reads 0', () {
    expect(feed([0, 0.5, 1, 1.5]).bpm, 0);
  });

  test('a long gap restarts the estimate', () {
    final t = feed([for (var i = 0; i < 10; i++) i * 0.5]);
    t.beat(20);
    expect(t.bpm, 0);
  });
}
