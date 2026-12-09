import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/video_playback_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('marking watched finishes an episode and unwatched clears it', () async {
    final memory = VideoPlaybackMemory();
    await memory.saveProgress('http://x/ep1', positionMs: 1000, durationMs: 60000, complete: false);
    await memory.setWatched('http://x/ep1', true);
    var record = await memory.loadProgress('http://x/ep1');
    expect(record['complete'], isTrue);
    expect(record['durationMs'], 60000);

    await memory.setWatched('http://x/ep2', true); // never played: still counts
    expect((await memory.loadProgress('http://x/ep2'))['complete'], isTrue);

    await memory.setWatched('http://x/ep1', false);
    record = await memory.loadProgress('http://x/ep1');
    expect(record, isEmpty);
  });
}
