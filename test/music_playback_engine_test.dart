import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/audio_background_service.dart';
import 'package:millitop_tv/services/music_audio_focus.dart';
import 'package:millitop_tv/services/music_queue_order.dart';

void main() {
  group('audio focus', () {
    MusicFocusAction decide({
      required bool begin,
      required AudioInterruptionType type,
      bool playing = true,
      bool resumeOnGain = false,
    }) => decideMusicFocusAction(
      begin: begin,
      type: type,
      playing: playing,
      resumeOnGain: resumeOnGain,
    );

    test('another music app taking over pauses for good', () {
      expect(
        decide(begin: true, type: AudioInterruptionType.unknown),
        MusicFocusAction.pauseForGood,
      );
      // When that app stops, music does not start again by itself.
      expect(
        decide(
          begin: false,
          type: AudioInterruptionType.unknown,
          playing: false,
        ),
        MusicFocusAction.none,
      );
    });

    test('a call or navigation prompt pauses and then resumes', () {
      expect(
        decide(begin: true, type: AudioInterruptionType.pause),
        MusicFocusAction.pauseAndResumeLater,
      );
      expect(
        decide(
          begin: false,
          type: AudioInterruptionType.pause,
          playing: false,
          resumeOnGain: true,
        ),
        MusicFocusAction.resume,
      );
    });

    test('music the listener paused stays paused after an interruption', () {
      expect(
        decide(begin: true, type: AudioInterruptionType.pause, playing: false),
        MusicFocusAction.none,
      );
      expect(
        decide(begin: false, type: AudioInterruptionType.pause, playing: false),
        MusicFocusAction.none,
      );
    });

    test('short sounds only lower the volume', () {
      expect(
        decide(begin: true, type: AudioInterruptionType.duck),
        MusicFocusAction.none,
      );
      expect(
        decide(begin: false, type: AudioInterruptionType.duck),
        MusicFocusAction.none,
      );
    });
  });

  group('shuffle order when songs are added', () {
    // Queue positions 0..4, playing position 2, shuffled as below.
    const order = [2, 4, 0, 3, 1];

    test('Play next goes straight after the current song', () {
      final next = shuffleOrderAfterInsert(
        order,
        at: 3,
        count: 1,
        currentIndex: 2,
        playNext: true,
      );
      // Old positions 3 and 4 moved up by one; the new song (3) is next.
      expect(next, [2, 3, 5, 0, 4, 1]);
    });

    test('several songs added next keep their own order', () {
      final next = shuffleOrderAfterInsert(
        order,
        at: 3,
        count: 2,
        currentIndex: 2,
        playNext: true,
      );
      expect(next, [2, 3, 4, 6, 0, 5, 1]);
    });

    test('Add to queue plays last and leaves the rest alone', () {
      final next = shuffleOrderAfterInsert(
        order,
        at: 5,
        count: 2,
        currentIndex: 2,
        playNext: false,
      );
      expect(next, [2, 4, 0, 3, 1, 5, 6]);
    });
  });

  test('position ticks do not resend the media session state', () async {
    final service = AudioBackgroundService.instance;
    service.clear();
    final states = <PlaybackState>[];
    final sub = service.playbackState.skip(1).listen(states.add);
    const total = Duration(minutes: 3);
    service.updatePlayback(
      playing: true,
      position: Duration.zero,
      duration: total,
    );
    // The player reports its position many times a second.
    for (var i = 1; i <= 20; i++) {
      service.updatePlayback(
        playing: true,
        position: Duration(milliseconds: 20 * i),
        duration: total,
      );
    }
    await Future<void>.delayed(Duration.zero);
    expect(states, hasLength(1));

    // A seek, a pause and buffering are real changes and are sent.
    service.updatePlayback(
      playing: true,
      position: const Duration(seconds: 90),
      duration: total,
    );
    service.updatePlayback(
      playing: false,
      position: const Duration(seconds: 90),
      duration: total,
    );
    service.updatePlayback(
      playing: false,
      position: const Duration(seconds: 90),
      duration: total,
      buffering: true,
    );
    await Future<void>.delayed(Duration.zero);
    expect(states, hasLength(4));
    expect(states.last.processingState, AudioProcessingState.buffering);
    await sub.cancel();
  });
}
