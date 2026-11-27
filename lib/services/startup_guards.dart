import 'dart:async';

/// Runs [task] for every index in `0..count-1` with at most [limit] running at
/// once. Tasks must handle their own errors.
Future<void> runBounded(
  int count,
  int limit,
  Future<void> Function(int index) task,
) async {
  if (count <= 0) {
    return;
  }
  var next = 0;
  Future<void> worker() async {
    while (true) {
      final index = next++;
      if (index >= count) {
        return;
      }
      await task(index);
    }
  }

  final workers = limit < 1 ? 1 : (limit > count ? count : limit);
  await Future.wait([for (var i = 0; i < workers; i++) worker()]);
}

/// Waits for [future], but never longer than [limit]. The future keeps running
/// after the wait ends; errors raised before the limit still propagate.
Future<void> waitAtMost(Future<void> future, Duration limit) async {
  await future.timeout(limit, onTimeout: () {});
}
