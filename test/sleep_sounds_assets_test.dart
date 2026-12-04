import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bundled sleep-sounds assets are loadable and non-empty', () async {
    const soundPaths = <String>[
      'assets/native/sleep_sounds/moodist/rain/heavy-rain-loop.flac',
      'assets/native/sleep_sounds/moodist/rain/thunder-loop.flac',
      'assets/native/sleep_sounds/moodist/noise/white-noise-loop.flac',
      'assets/native/sleep_sounds/moodist/noise/pink-noise-loop.flac',
    ];

    for (final path in soundPaths) {
      final bytes = await rootBundle.load(path);
      expect(bytes.lengthInBytes, greaterThan(0), reason: path);
    }
  });
}
