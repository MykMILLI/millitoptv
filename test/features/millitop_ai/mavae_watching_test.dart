import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';
import 'package:millitop_tv/services/home_preferences.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Fallback implements AiService {
  @override
  Future<AiReply> reply(AiRequest request) async =>
      const AiReply(text: 'fallback');
}

const _source = LiveTvSource(
  id: 'vod',
  name: 'Provider VOD',
  type: 'm3u',
  m3uUrl: 'https://example.invalid/vod.m3u',
);

LiveTvMediaItem _movie(
  String id,
  String title, {
  List<String> genres = const [],
  String? group,
  DateTime? addedAt,
}) => LiveTvMediaItem(
  id: id,
  title: title,
  streamUrl: 'https://stream.invalid/$id',
  genres: genres,
  group: group,
  addedAt: addedAt,
);

Future<MavaeCatalogService> _catalog() async {
  final cache = MediaCatalogCache(memory: {}, persist: false);
  await cache.saveSource(
    1,
    _source,
    movies: [
      _movie('m1', 'The Hangover', genres: ['Comedy']),
      _movie('m2', 'Superbad', genres: ['Comedy'], addedAt: DateTime.now()),
      _movie('m3', 'The Conjuring', group: 'EN | Horror Movies'),
      _movie('m4', 'Marriage Story', genres: ['Drama']),
    ],
    series: const [],
    savedAt: DateTime.now(),
  );
  return MavaeCatalogService(
    profileId: 1,
    fallback: _Fallback(),
    cache: cache,
    sourcesLoader: (_) async => const [_source],
    connectionKeyProvider: () => '',
  );
}

Future<AiReply> _ask(MavaeAgentService agent, String text) => agent.reply(
  AiRequest(
    profileId: '1',
    messages: [AiMessage(role: AiRole.user, text: text)],
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('moods match genres and provider categories', () async {
    final catalog = await _catalog();
    final funny = await catalog.pickForMood(['comedy'], random: Random(1));
    expect(funny.map((m) => m.title), containsAll(['Superbad', 'The Hangover']));
    expect(funny.map((m) => m.title), isNot(contains('Marriage Story')));
    final scary = await catalog.pickForMood(['horror'], random: Random(1));
    expect(scary.single.title, 'The Conjuring');
  });

  test('recommendations follow what was watched and skip it', () async {
    final catalog = await _catalog();
    final picks = await catalog.recommend(
      watchedTitles: ['the hangover'],
      random: Random(1),
    );
    expect(picks.first.title, 'Superbad');
    expect(picks.map((p) => p.title), isNot(contains('The Hangover')));
  });

  group('Mavae', () {
    Future<MavaeAgentService> agent() async => MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
      catalogService: await _catalog(),
      liveTvSourcesLoader: (_) async => const [],
    );

    test('"Play something funny" picks a comedy, not a song', () async {
      final reply = await _ask(await agent(), 'Play something funny');
      expect(reply.text, startsWith('How about'));
      expect(reply.text, contains('comedy'));
      expect(reply.media, isNotEmpty);
      expect(
        reply.media.every((m) => ['Superbad', 'The Hangover'].contains(m.title)),
        isTrue,
      );
    });

    test('"Continue The Bear" resumes it', () async {
      await HomePreferences().upsertLiveTvRecentMedia(
        1,
        LiveTvRecentMedia(
          sourceId: 'vod',
          mediaType: 'series',
          mediaId: 'bear',
          title: 'The Bear',
          subtitle: 'S3 E4',
          watchedAtUtc: DateTime.now().toUtc(),
        ),
      );
      final reply = await _ask(await agent(), 'Continue the bear');
      expect(reply.text, startsWith('Picking up The Bear (S3 E4)'));
      expect(reply.media.single.mediaId, 'bear');
    });

    test('"What should I watch?" recommends from the catalog', () async {
      final reply = await _ask(await agent(), 'What should I watch?');
      expect(reply.text, startsWith('Based on what you’ve been watching'));
      expect(reply.media, isNotEmpty);
    });
  });
}
