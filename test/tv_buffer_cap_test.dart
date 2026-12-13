import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/playback_performance.dart';

void main() {
  test('TV boxes get a smaller video cache than phones and PCs', () {
    const settings = PlaybackPerformanceSettings(
      desktopBufferMb: 64,
      androidBufferMb: 96,
    );
    final tv = playerConfigurationFor(settings, tv: true);
    final other = playerConfigurationFor(settings, tv: false);
    expect(tv.bufferSize, tvBufferCapMb * 1024 * 1024);
    expect(other.bufferSize, greaterThan(tv.bufferSize));
  });

  test('a cache already below the TV cap is left alone', () {
    const settings = PlaybackPerformanceSettings(
      desktopBufferMb: 32,
      androidBufferMb: 32,
    );
    expect(
      playerConfigurationFor(settings, tv: true).bufferSize,
      32 * 1024 * 1024,
    );
  });
}
