import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/native_play_errors.dart';

void main() {
  test('decoder probing and the disk cache are not playback failures', () {
    // Real lines from Android telemetry that used to restart the video.
    for (final line in [
      'Failed to create file cache.',
      'h264_mediacodec: Both surface and native_window are NULL',
      'hevc_mediacodec: Both surface and native_window are NULL',
      'mpeg4_mediacodec: MediaCodec 0xb400007 failed to start',
      'Could not open codec.',
    ]) {
      expect(classifyNativePlayError(line), NativePlayError.harmless, reason: line);
    }
  });

  test('network hiccups and unknown lines wait for the stall watchdog', () {
    for (final line in [
      'tls: mbedtls_ssl_read returned -0x7880',
      'tcp: Connection reset by peer',
      'Error decoding audio.',
      'something new from a future player version',
    ]) {
      expect(classifyNativePlayError(line), NativePlayError.transient, reason: line);
    }
  });

  test('a stream that cannot be opened is fatal', () {
    for (final line in [
      'Failed to open https://example/video.mkv.',
      'Failed to recognize file format.',
      'http: HTTP error 401 Unauthorized',
      'tcp: Connection to tcp://example:443 failed: Connection refused',
      "Failed to initialize a decoder for codec 'xyz'.",
    ]) {
      expect(classifyNativePlayError(line), NativePlayError.fatal, reason: line);
    }
  });

  test('a song cut off by a dropped connection has not finished', () {
    const length = Duration(minutes: 3, seconds: 40);
    expect(
      playbackEndedEarly(position: const Duration(seconds: 70), length: length),
      isTrue,
    );
    expect(
      playbackEndedEarly(
        position: const Duration(minutes: 3, seconds: 38),
        length: length,
      ),
      isFalse,
    );
    // Unknown or very short lengths are never second-guessed.
    expect(
      playbackEndedEarly(position: Duration.zero, length: Duration.zero),
      isFalse,
    );
    expect(
      playbackEndedEarly(
        position: const Duration(seconds: 2),
        length: const Duration(seconds: 12),
      ),
      isFalse,
    );
  });
}
