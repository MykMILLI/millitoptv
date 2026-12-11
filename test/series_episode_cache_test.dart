import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/continue_watching.dart';
import 'package:millitop_tv/services/home_preferences.dart';
import 'package:millitop_tv/services/series_episode_cache.dart';

CachedEpisode _ep(int season, int episode) => CachedEpisode(
  id: 'e$season$episode',
  title: 'Ep $episode',
  streamUrl: 'http://x/s${season}e$episode.mkv',
  season: season,
  episode: episode,
);

ContinueItem _item({
  required String type,
  String? url,
  bool upNext = false,
  String? subtitle,
}) => ContinueItem(
  recent: LiveTvRecentMedia(
    sourceId: 'xt1',
    mediaType: type,
    mediaId: 'show1',
    title: 'The Show',
    subtitle: subtitle,
    posterUrl: 'http://x/p.jpg',
    streamUrl: url,
    watchedAtUtc: DateTime.utc(2026, 12, 10),
  ),
  upNext: upNext,
);

void main() {
  // Deliberately out of order: the cache sorts by season then episode.
  final episodes = [_ep(2, 1), _ep(1, 2), _ep(1, 1), _ep(1, 3)];

  test('an unfinished episode resumes itself', () {
    final target = SeriesEpisodeCache.resolve(
      _item(type: 'series', url: 'http://x/s1e2.mkv'),
      episodes,
    )!;
    expect(target.episode.streamUrl, 'http://x/s1e2.mkv');
    expect(target.advanced, isFalse);
    expect(target.index, 1);
    expect(target.next!.streamUrl, 'http://x/s1e3.mkv');
    expect(target.all.map((e) => e.label).first, 'S1E1 · Ep 1');
  });

  test('a finished episode plays the next one, across seasons', () {
    final target = SeriesEpisodeCache.resolve(
      _item(type: 'series', url: 'http://x/s1e3.mkv', upNext: true),
      episodes,
    )!;
    expect(target.episode.streamUrl, 'http://x/s2e1.mkv');
    expect(target.advanced, isTrue);
    expect(target.next, isNull);
  });

  test('a finished last episode, or an unknown one, has no target', () {
    expect(
      SeriesEpisodeCache.resolve(
        _item(type: 'series', url: 'http://x/s2e1.mkv', upNext: true),
        episodes,
      ),
      isNull,
    );
    expect(
      SeriesEpisodeCache.resolve(
        _item(type: 'series', url: 'http://x/other.mkv'),
        episodes,
      ),
      isNull,
    );
    expect(
      SeriesEpisodeCache.resolve(_item(type: 'series', url: 'u'), const []),
      isNull,
    );
  });

  test('a movie plays directly without touching the episode cache', () async {
    var asked = false;
    final plan = await ContinuePlanner.plan(
      _item(type: 'movie', url: 'http://x/m.mkv', subtitle: 'Action'),
      (a, b) async {
        asked = true;
        return const [];
      },
    );
    expect(asked, isFalse);
    expect(plan!.streamUrl, 'http://x/m.mkv');
    expect(plan.title, 'The Show');
    expect(plan.episodes, isEmpty);
  });

  test('a series plans the episode, label and queue from the cache', () async {
    final plan = await ContinuePlanner.plan(
      _item(type: 'series', url: 'http://x/s1e1.mkv', upNext: true),
      (sourceId, mediaId) async {
        expect(sourceId, 'xt1');
        expect(mediaId, 'show1');
        return episodes;
      },
    );
    expect(plan!.streamUrl, 'http://x/s1e2.mkv');
    expect(plan.subtitle, 'S1E2 · Ep 2');
    expect(plan.episodeIndex, 1);
    expect(plan.episodes.length, 4);
  });

  test('entries that cannot start directly fall back', () async {
    Future<List<CachedEpisode>> none(String a, String b) async => const [];
    expect(
      await ContinuePlanner.plan(_item(type: 'movie', url: null), none),
      isNull,
    );
    expect(
      await ContinuePlanner.plan(
        _item(type: 'movie', url: 'jellyfin://item/abc'),
        none,
      ),
      isNull,
    );
    expect(
      await ContinuePlanner.plan(
        _item(type: 'series', url: 'http://x/s1e1.mkv'),
        none,
      ),
      isNull,
    );
  });

  test('recent channels keep their saved address through JSON', () {
    final channel = LiveTvRecentChannel(
      sourceId: 's1',
      sourceName: 'Source',
      channelId: 'tvg:abc',
      channelName: 'News',
      watchedAtUtc: DateTime.utc(2026, 12, 10),
      streamUrl: 'http://x/live/1.ts',
      logo: 'http://x/l.png',
      group: 'News',
    );
    final back = LiveTvRecentChannel.fromJson(channel.toJson());
    expect(back.streamUrl, 'http://x/live/1.ts');
    expect(back.logo, 'http://x/l.png');
    expect(back.group, 'News');
    final old = LiveTvRecentChannel.fromJson({
      'sourceId': 's1',
      'channelId': 'name:news',
      'channelName': 'News',
      'watchedAtUtc': '2026-12-10T00:00:00Z',
    });
    expect(old.streamUrl, isNull);
  });
}
