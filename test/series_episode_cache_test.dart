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

  group('up next queue', () {
    QueuedEpisode q(int season, int episode) => QueuedEpisode(
      id: 'e$season$episode',
      title: 'Ep $episode',
      streamUrl: 'http://x/s${season}e$episode.mkv',
      season: season,
      episode: episode,
    );

    LiveTvRecentMedia entry({
      String? url,
      List<QueuedEpisode> queue = const [],
    }) => LiveTvRecentMedia(
      sourceId: 'xt1',
      mediaType: 'series',
      mediaId: 'show1',
      title: 'The Show',
      subtitle: 'S1E1 Ep 1',
      streamUrl: url,
      watchedAtUtc: DateTime.utc(2026, 12, 10),
      upNext: queue,
    );

    test('the queue travels with the history entry and is capped', () {
      final long = [for (var i = 1; i <= 10; i++) q(1, i)];
      final json = entry(url: long.first.streamUrl, queue: long).toJson();
      final back = LiveTvRecentMedia.fromJson(
        Map<String, dynamic>.from(json),
      );
      expect(back.upNext.length, LiveTvRecentMedia.queueLimit);
      expect(back.upNext.first.streamUrl, 'http://x/s1e1.mkv');
      expect(back.upNext[1].label, 'S1E2 · Ep 2');
      // An entry from an older app has no queue and still loads.
      final old = Map<String, dynamic>.from(json)..remove('upNext');
      expect(LiveTvRecentMedia.fromJson(old).upNext, isEmpty);
      // Junk in the queue is skipped, not fatal.
      final junk = Map<String, dynamic>.from(json)
        ..['upNext'] = [
          'nope',
          {'title': 'no url'},
          q(1, 2).toJson(),
        ];
      expect(LiveTvRecentMedia.fromJson(junk).upNext.length, 1);
    });

    test('a device with no episode cache plays what is next from the queue', () async {
      final recent = entry(
        url: 'http://x/s1e2.mkv',
        queue: [q(1, 2), q(1, 3), q(2, 1)],
      );
      final plan = await ContinuePlanner.plan(
        ContinueItem(recent: recent, upNext: true),
        (a, b) async => const [],
      );
      expect(plan!.streamUrl, 'http://x/s1e3.mkv');
      expect(plan.subtitle, 'S1E3 · Ep 3');
      expect(plan.advanced, isTrue);
      expect(plan.episodes.length, 3);
      expect(plan.episodeIndex, 1);
      // What gets written back starts at the episode being played.
      expect(plan.queue.map((e) => e.streamUrl), [
        'http://x/s1e3.mkv',
        'http://x/s2e1.mkv',
      ]);
    });

    test('an unfinished episode resumes itself from the queue alone', () async {
      final recent = entry(
        url: 'http://x/s1e2.mkv',
        queue: [q(1, 2), q(1, 3)],
      );
      final plan = await ContinuePlanner.plan(
        ContinueItem(recent: recent),
        (a, b) async => const [],
      );
      expect(plan!.streamUrl, 'http://x/s1e2.mkv');
      expect(plan.advanced, isFalse);
      expect(plan.queue.first.streamUrl, 'http://x/s1e2.mkv');
    });

    test('a queue that does not know the episode, or has run out, falls back', () async {
      Future<List<CachedEpisode>> none(String a, String b) async => const [];
      expect(
        await ContinuePlanner.plan(
          ContinueItem(
            recent: entry(url: 'http://x/zzz.mkv', queue: [q(1, 2)]),
            upNext: true,
          ),
          none,
        ),
        isNull,
      );
      expect(
        await ContinuePlanner.plan(
          ContinueItem(
            recent: entry(url: 'http://x/s1e3.mkv', queue: [q(1, 2), q(1, 3)]),
            upNext: true,
          ),
          none,
        ),
        isNull,
      );
    });

    test('this device\'s full list wins when it knows the episode', () async {
      final plan = await ContinuePlanner.plan(
        ContinueItem(
          recent: entry(url: 'http://x/s1e1.mkv', queue: [q(1, 1)]),
          upNext: true,
        ),
        (a, b) async => episodes,
      );
      expect(plan!.streamUrl, 'http://x/s1e2.mkv');
      expect(plan.episodes.length, 4);
    });

    test('the Home card names the episode that is waiting', () {
      final finished = entry(
        url: 'http://x/s1e1.mkv',
        queue: [q(1, 1), q(1, 2)],
      );
      final cards = ContinueWatching.build(
        [finished],
        {
          'http://x/s1e1.mkv': {
            'positionMs': 99000,
            'durationMs': 100000,
            'complete': true,
          },
        },
      );
      expect(cards.single.upNext, isTrue);
      expect(cards.single.nextLabel, 'S1E2 · Ep 2');
      expect(cards.single.detail, 'Next: S1E2 · Ep 2');
      // No queue (older entry): the generic wording still works.
      final plain = ContinueWatching.build(
        [entry(url: 'http://x/s1e1.mkv')],
        {
          'http://x/s1e1.mkv': {
            'positionMs': 99000,
            'durationMs': 100000,
            'complete': true,
          },
        },
      );
      expect(plain.single.detail, 'S1E1 Ep 1 · Next episode');
    });

    test('queueFrom starts at the episode and stops at the limit', () {
      final all = SeriesEpisodeCache.order([
        for (var i = 1; i <= 9; i++) _ep(1, i),
      ]);
      final window = UpNext.queueFrom(all, 2);
      expect(window.length, LiveTvRecentMedia.queueLimit);
      expect(window.first.episode, 3);
      expect(UpNext.queueFrom(all, 8).map((e) => e.episode), [9]);
      expect(UpNext.queueFrom(all, -1), isEmpty);
      expect(UpNext.queueFrom(all, 99), isEmpty);
      expect(UpNext.after(window, window.first.streamUrl)!.episode, 4);
      expect(UpNext.after(window, window.last.streamUrl), isNull);
    });
  });
}
