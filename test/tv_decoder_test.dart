import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/playback_performance.dart';

void main() {
  test('only Android TV boxes get the copy-mode hardware decoder', () {
    // The test host is not Android, so the library default stays in place.
    expect(tvHardwareDecoderFor(null, tv: true), isNull);
    expect(videoControllerConfigurationFor().hwdec, isNull);
    expect(tvHardwareDecoder, 'mediacodec-copy');
  });
}
