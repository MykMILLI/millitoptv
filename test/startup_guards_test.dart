import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/startup_guards.dart';

void main() {
  test(
    'runBounded never exceeds its limit and runs every index once',
    () async {
      var active = 0;
      var peak = 0;
      final seen = <int>[];
      await runBounded(8, 3, (index) async {
        active++;
        if (active > peak) {
          peak = active;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
        seen.add(index);
        active--;
      });
      expect(peak, 3);
      expect(seen.toSet(), {0, 1, 2, 3, 4, 5, 6, 7});
      expect(seen.length, 8);
    },
  );

  test('runBounded handles empty, tiny and invalid limits', () async {
    var calls = 0;
    await runBounded(0, 3, (_) async => calls++);
    expect(calls, 0);
    await runBounded(2, 99, (_) async => calls++);
    expect(calls, 2);
    await runBounded(2, 0, (_) async => calls++);
    expect(calls, 4);
  });

  test('a slow task does not hold back the others', () async {
    final slow = Completer<void>();
    final finished = <int>[];
    final run = runBounded(4, 3, (index) async {
      if (index == 0) {
        await slow.future;
      }
      finished.add(index);
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(finished, containsAll([1, 2, 3]));
    slow.complete();
    await run;
    expect(finished.length, 4);
  });

  test(
    'waitAtMost returns at the limit while the work keeps running',
    () async {
      final never = Completer<void>();
      final watch = Stopwatch()..start();
      await waitAtMost(never.future, const Duration(milliseconds: 40));
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(30));
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expect(never.isCompleted, isFalse);
    },
  );

  test('waitAtMost returns early and keeps real errors visible', () async {
    final watch = Stopwatch()..start();
    await waitAtMost(Future<void>.value(), const Duration(seconds: 5));
    expect(watch.elapsedMilliseconds, lessThan(1000));
    await expectLater(
      waitAtMost(
        Future<void>.error(StateError('real failure')),
        const Duration(seconds: 5),
      ),
      throwsStateError,
    );
  });
}
