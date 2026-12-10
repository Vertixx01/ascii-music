import 'dart:math' as math;

/// Runs [task] for 0 to [count] - 1 with at most [parallel] running at once, starting them in order.
/// [stop] is asked before each new one starts; ones already running finish.
Future<void> runPool(int count, int parallel, Future<void> Function(int index) task, {bool Function()? stop}) async {
  var next = 0;
  Future<void> worker() async {
    while (next < count && !(stop?.call() ?? false)) {
      await task(next++);
    }
  }

  await Future.wait([for (var w = 0; w < math.min(math.max(1, parallel), count); w++) worker()]);
}
