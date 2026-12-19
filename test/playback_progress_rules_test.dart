import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/playback_progress_rules.dart';

void main() {
  group('thresholds', () {
    test('3% starts a title, 97% finishes it', () {
      expect(PlaybackProgressRules.isStarted(2999, 100000), isFalse);
      expect(PlaybackProgressRules.isStarted(3000, 100000), isTrue);
      expect(PlaybackProgressRules.isComplete(96999, 100000), isFalse);
      expect(PlaybackProgressRules.isComplete(97000, 100000), isTrue);
      expect(PlaybackProgressRules.isResumable(50000, 100000), isTrue);
      expect(PlaybackProgressRules.isResumable(97000, 100000), isFalse);
      expect(PlaybackProgressRules.isResumable(1000, 100000), isFalse);
    });

    test('an unknown length is never started or complete', () {
      expect(PlaybackProgressRules.isStarted(5000, 0), isFalse);
      expect(PlaybackProgressRules.isComplete(5000, 0), isFalse);
      expect(PlaybackProgressRules.fraction(5000, 0), isNull);
    });
  });

  group('pickResumeMs', () {
    final now = DateTime.now().toUtc();

    test('only one side has a position', () {
      expect(PlaybackProgressRules.pickResumeMs(localMs: 5000), 5000);
      expect(PlaybackProgressRules.pickResumeMs(remoteMs: 7000), 7000);
      expect(PlaybackProgressRules.pickResumeMs(), isNull);
      expect(PlaybackProgressRules.pickResumeMs(localMs: 0, remoteMs: 0), isNull);
    });

    test('the newer side wins when they disagree', () {
      expect(
        PlaybackProgressRules.pickResumeMs(
          localMs: 90000,
          localAt: now,
          remoteMs: 30000,
          remoteAt: now.subtract(const Duration(minutes: 5)),
        ),
        90000,
      );
      expect(
        PlaybackProgressRules.pickResumeMs(
          localMs: 30000,
          localAt: now.subtract(const Duration(minutes: 5)),
          remoteMs: 90000,
          remoteAt: now,
        ),
        90000,
      );
    });

    test('times within the tolerance keep the server value', () {
      expect(
        PlaybackProgressRules.pickResumeMs(
          localMs: 61000,
          localAt: now,
          remoteMs: 60000,
          remoteAt: now.subtract(const Duration(seconds: 4)),
        ),
        60000,
      );
    });

    test('a server with no timestamp loses to a recent local position', () {
      expect(
        PlaybackProgressRules.pickResumeMs(
          localMs: 80000,
          localAt: now.subtract(const Duration(minutes: 1)),
          remoteMs: 10000,
        ),
        80000,
      );
      expect(
        PlaybackProgressRules.pickResumeMs(
          localMs: 80000,
          localAt: now.subtract(const Duration(days: 3)),
          remoteMs: 10000,
        ),
        10000,
      );
    });
  });
}
