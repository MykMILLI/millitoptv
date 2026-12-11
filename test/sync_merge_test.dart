import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/home_preferences.dart';
import 'package:millitop_tv/services/sync_merge.dart';
import 'package:millitop_tv/services/video_playback_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _entry(String id, String at, String url) => {
  'sourceId': 's',
  'mediaType': 'series',
  'mediaId': 'show',
  'title': 'Show',
  'subtitle': 'E$id',
  'streamUrl': url,
  'watchedAtUtc': at,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('SyncMerge', () {
    test('newest watched episode wins in either order', () {
      final pc = [_entry('5', '2026-12-10T20:00:00Z', 'u5')];
      final tablet = [_entry('3', '2026-12-09T20:00:00Z', 'u3')];
      expect(SyncMerge.mergeRecentMedia(tablet, pc).single['streamUrl'], 'u5');
      expect(SyncMerge.mergeRecentMedia(pc, tablet).single['streamUrl'], 'u5');
    });

    test('removed titles stay removed until watched again', () {
      final removed = {'s|series|show': '2026-12-02T00:00:00Z'};
      final old = [_entry('1', '2026-12-01T00:00:00Z', 'u1')];
      expect(SyncMerge.mergeRecentMedia(old, old, removed: removed), isEmpty);
      final again = [_entry('2', '2026-12-03T00:00:00Z', 'u2')];
      expect(
        SyncMerge.mergeRecentMedia(old, again, removed: removed).single['streamUrl'],
        'u2',
      );
    });

    test('stamped maps keep the newest record per key', () {
      final out = SyncMerge.mergeStampedMaps(
        {'a': {'positionMs': 900, 'updatedAtUtc': '2026-12-10T20:00:00Z'}},
        {
          'a': {'positionMs': 100, 'updatedAtUtc': '2026-12-10T19:00:00Z'},
          'b': {'positionMs': 7, 'updatedAtUtc': '2026-12-10T02:00:00Z'},
        },
      );
      expect((out['a'] as Map)['positionMs'], 900);
      expect((out['b'] as Map)['positionMs'], 7);
    });

    test('urlKey differs for long URLs sharing a prefix', () {
      final base = 'https://example.com/${'x' * 150}';
      expect(SyncMerge.urlKey('${base}1'), isNot(SyncMerge.urlKey('${base}2')));
    });
  });

  group('VideoPlaybackMemory', () {
    test('long URLs with a shared prefix keep separate positions', () async {
      final base = 'https://example.com/series/${'x' * 150}';
      final memory = VideoPlaybackMemory();
      await memory.saveProgress('${base}E1.mkv',
          positionMs: 1000, durationMs: 5000, complete: true);
      await memory.saveProgress('${base}E2.mkv',
          positionMs: 42, durationMs: 5000, complete: false);
      expect((await memory.loadProgress('${base}E1.mkv'))['positionMs'], 1000);
      expect((await memory.loadProgress('${base}E2.mkv'))['positionMs'], 42);
    });

    test('imported progress applies only when newer', () async {
      final memory = VideoPlaybackMemory();
      await memory.saveProgress('u',
          positionMs: 500, durationMs: 1000, complete: false);
      final key = SyncMerge.urlKey('u');
      final older = {
        key: {
          'positionMs': 10,
          'durationMs': 1000,
          'complete': false,
          'updatedAtUtc': '2000-01-01T00:00:00Z',
        },
      };
      expect(await memory.importProgress(['u'], older), 0);
      final newer = {
        key: {
          'positionMs': 800,
          'durationMs': 1000,
          'complete': false,
          'updatedAtUtc': '2999-01-01T00:00:00Z',
        },
      };
      expect(await memory.importProgress(['u'], newer), 1);
      expect((await memory.loadProgress('u'))['positionMs'], 800);
    });

    test('marking unwatched writes a reset that exports', () async {
      final memory = VideoPlaybackMemory();
      await memory.saveProgress('u',
          positionMs: 500, durationMs: 1000, complete: true);
      await memory.setWatched('u', false);
      expect(await memory.loadProgress('u'), isEmpty);
      final exported = await memory.exportProgress(['u']);
      final record = exported[SyncMerge.urlKey('u')] as Map;
      expect(record['complete'], false);
      expect(record['cleared'], true);
    });

    test('a newer unwatched reset from another device clears progress', () async {
      final memory = VideoPlaybackMemory();
      await memory.saveProgress('u',
          positionMs: 500, durationMs: 1000, complete: true);
      final reset = {
        SyncMerge.urlKey('u'): {
          'positionMs': 0,
          'durationMs': 0,
          'complete': false,
          'cleared': true,
          'updatedAtUtc': '2999-01-01T00:00:00Z',
        },
      };
      expect(await memory.importProgress(['u'], reset), 1);
      expect(await memory.loadProgress('u'), isEmpty);
    });
  });

  group('theme', () {
    test('a newer remote theme applies, an older one does not', () async {
      final prefs = HomePreferences();
      await prefs.setVisualTheme(1, 'mine', updatedAtUtc: '2026-12-10T20:00:00Z');
      expect(
        await prefs.applyRemoteVisualTheme(1, 'old', '2026-12-09T20:00:00Z'),
        isFalse,
      );
      expect(await prefs.visualTheme(1), 'mine');
      expect(
        await prefs.applyRemoteVisualTheme(1, 'new', '2026-12-11T08:00:00Z'),
        isTrue,
      );
      expect(await prefs.visualTheme(1), 'new');
    });

    test('an unstamped remote theme never overrides a choice', () async {
      final prefs = HomePreferences();
      await prefs.setVisualTheme(1, 'mine');
      expect(await prefs.applyRemoteVisualTheme(1, 'legacy', null), isFalse);
      expect(await prefs.visualTheme(1), 'mine');
    });
  });

  group('history', () {
    test('advancing an episode retargets the history entry', () async {
      final prefs = HomePreferences();
      await prefs.upsertLiveTvRecentMedia(
        1,
        LiveTvRecentMedia(
          sourceId: 's',
          mediaType: 'series',
          mediaId: 'show',
          title: 'Show',
          subtitle: 'S1E1',
          streamUrl: 'u1',
          watchedAtUtc: DateTime.utc(2026, 12, 10),
        ),
      );
      final moved = await prefs.advanceLiveTvRecentMediaEpisode(
        1,
        episodeUrls: {'u1', 'u2'},
        streamUrl: 'u2',
        subtitle: 'S1E2',
      );
      final history = await prefs.liveTvRecentMedia(1);
      expect(moved, isTrue);
      expect(history.single.streamUrl, 'u2');
      expect(history.single.subtitle, 'S1E2');
    });

    test('stale remote history does not replace newer local history', () async {
      final prefs = HomePreferences();
      await prefs.upsertLiveTvRecentMedia(
        1,
        LiveTvRecentMedia(
          sourceId: 's',
          mediaType: 'series',
          mediaId: 'show',
          title: 'Show',
          streamUrl: 'u5',
          watchedAtUtc: DateTime.utc(2026, 12, 10, 20),
        ),
      );
      await prefs.mergeCollectionSyncState(1, {
        'recentMedia': [_entry('3', '2026-12-09T20:00:00Z', 'u3')],
      });
      expect((await prefs.liveTvRecentMedia(1)).single.streamUrl, 'u5');
    });
  });
}
