import 'package:ascii_music/core/pool.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('runs every task, never more than the limit at once', () async {
    var running = 0, most = 0;
    final done = <int>[];
    await runPool(10, 4, (n) async {
      running++;
      most = running > most ? running : most;
      await Future<void>.delayed(Duration(milliseconds: 5 + (n * 7) % 13));
      running--;
      done.add(n);
    });
    expect(most, 4);
    expect(done..sort(), List.generate(10, (n) => n));
  });

  test('is faster than one at a time', () async {
    final watch = Stopwatch()..start();
    await runPool(8, 4, (_) => Future<void>.delayed(const Duration(milliseconds: 40)));
    expect(watch.elapsedMilliseconds, lessThan(8 * 40 * 0.6));
  });

  test('a stop lets running tasks finish but starts no more', () async {
    var started = 0;
    var stopped = false;
    await runPool(20, 3, (n) async {
      started++;
      if (n == 4) stopped = true;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }, stop: () => stopped);
    expect(started, lessThan(8));
  });

  test('fewer tasks than the limit, and a limit below one, still work', () async {
    var count = 0;
    await runPool(2, 8, (_) async => count++);
    await runPool(3, 0, (_) async => count++);
    await runPool(0, 4, (_) async => count++);
    expect(count, 5);
  });
}
