import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';

class _FallbackService implements AiService {
  int calls = 0;

  @override
  Future<AiReply> reply(AiRequest request) async {
    calls++;
    return const AiReply(text: 'fallback');
  }
}

LiveTvSource _source(String id, String name) => LiveTvSource(
  id: id,
  name: name,
  type: 'm3u',
  m3uUrl: 'https://example.invalid/$id.m3u',
);

LiveTvMediaItem _movie(String id, String title, {int? year}) => LiveTvMediaItem(
  id: id,
  title: title,
  streamUrl: 'https://stream.invalid/$id',
  year: year,
);

Future<MavaeCatalogService> _catalogWithSources({
  required int profileId,
  required MediaCatalogCache cache,
  required List<LiveTvSource> sources,
  String connectionKey = 'conn-a',
}) async {
  return MavaeCatalogService(
    profileId: profileId,
    fallback: _FallbackService(),
    cache: cache,
    sourcesLoader: (_) async => sources,
    connectionKeyProvider: () => connectionKey,
  );
}

void main() {
  test('extracts direct title availability question', () {
    expect(
      mavaeTitleQuery('Is the movie Cop and a Half in my catalog?'),
      'Cop and a Half',
    );
    expect(mavaeTitleQuery('Can I watch Interstellar?'), 'Interstellar');
    expect(
      mavaeTitleQuery('I gave you a title its Cop and a 1/2'),
      'Cop and a half',
    );
  });

  test('classifies ambiguous catalog query', () {
    final intent = mavaeCatalogIntent('Do I have that in my catalog?');
    expect(intent.type, CatalogIntentType.ambiguous);
  });

  test('matches title variants with punctuation and case differences', () {
    expect(mavaeMatchesTitle('Cop & a Half (1993)', 'cop and a half'), isTrue);
    expect(mavaeMatchesTitle('Cop and a Half (1993)', 'Cop and a 1/2'), isTrue);
    expect(
      mavaeMatchesTitle(
        'Halloween H20: 20 Years Later (1998)',
        'HALLOWEEN h20',
      ),
      isTrue,
    );
  });

  test('search returns exact title availability with media cards', () async {
    final cache = MediaCatalogCache(memory: {}, persist: false);
    final source = _source('m3u-a', 'Primary');
    await cache.saveSource(
      1,
      source,
      movies: [_movie('cop-half', 'Cop and a Half', year: 1993)],
      series: const [],
      savedAt: DateTime.utc(2026, 1, 1, 12),
    );
    final service = await _catalogWithSources(
      profileId: 1,
      cache: cache,
      sources: [source],
    );

    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(
            role: AiRole.user,
            text: 'Is the movie Cop and a Half in my catalog?',
          ),
        ],
      ),
    );

    expect(reply.media, isNotEmpty);
    expect(reply.media.first.title, 'Cop and a Half');
    expect(reply.media.first.mediaType, 'movie');
    expect(reply.text, contains('Found 1 catalog match'));
  });

  test(
    'returns multiple matching versions instead of forcing clarification',
    () async {
      final cache = MediaCatalogCache(memory: {}, persist: false);
      final source = _source('m3u-b', 'Secondary');
      await cache.saveSource(
        1,
        source,
        movies: [
          _movie('hall-1978', 'Halloween', year: 1978),
          _movie('hall-2007', 'Halloween', year: 2007),
        ],
        series: const [],
        savedAt: DateTime.utc(2026, 1, 1, 12),
      );
      final service = await _catalogWithSources(
        profileId: 1,
        cache: cache,
        sources: [source],
      );

      final reply = await service.search('Halloween', mediaType: 'movie');
      expect(reply.media.length, 2);
      expect(reply.text, contains('Halloween (1978) [movie]'));
      expect(reply.text, contains('Halloween (2007) [movie]'));
    },
  );

  test('distinguishes not found from catalog unavailable', () async {
    final source = _source('m3u-c', 'Tertiary');
    final notFoundCache = MediaCatalogCache(memory: {}, persist: false);
    await notFoundCache.saveSource(
      1,
      source,
      movies: [_movie('matrix', 'The Matrix', year: 1999)],
      series: const [],
    );
    final searchable = await _catalogWithSources(
      profileId: 1,
      cache: notFoundCache,
      sources: [source],
    );
    final notFound = await searchable.search(
      'Cop and a Half',
      mediaType: 'movie',
    );
    expect(notFound.media, isEmpty);
    expect(notFound.text, contains('did not find a match'));

    final unavailable = await _catalogWithSources(
      profileId: 1,
      cache: MediaCatalogCache(memory: {}, persist: false),
      sources: [source],
    );
    final noCache = await unavailable.search(
      'Cop and a Half',
      mediaType: 'movie',
    );
    expect(noCache.media, isEmpty);
    expect(noCache.text, contains('could not search your catalog yet'));
  });

  test('uses bounded horror context for Jason follow-up search', () async {
    final cache = MediaCatalogCache(memory: {}, persist: false);
    final source = _source('m3u-horror', 'Horror source');
    await cache.saveSource(
      1,
      source,
      movies: [
        _movie('friday-6', 'Friday the 13th Part VI: Jason Lives', year: 1986),
      ],
      series: const [],
      savedAt: DateTime.utc(2026, 1, 1, 12),
    );
    final service = await _catalogWithSources(
      profileId: 1,
      cache: cache,
      sources: [source],
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(
            role: AiRole.user,
            text: 'Show me Halloween H20 in my catalog',
          ),
          AiMessage(role: AiRole.assistant, text: 'Found 1 match'),
          AiMessage(
            role: AiRole.user,
            text: 'Are there any Jason movies in the catalog?',
          ),
        ],
      ),
    );
    expect(reply.text, contains('Assuming you mean Jason Voorhees'));
    expect(reply.media.single.title, contains('Friday the 13th'));
  });

  test('keeps results isolated by profile cache', () async {
    final cache = MediaCatalogCache(memory: {}, persist: false);
    final source = _source('m3u-z', 'Shared source');
    await cache.saveSource(
      2,
      source,
      movies: [_movie('private', 'Private Library Movie', year: 2020)],
      series: const [],
    );
    final service = await _catalogWithSources(
      profileId: 1,
      cache: cache,
      sources: [source],
    );
    final reply = await service.search('Private Library Movie');
    expect(reply.media, isEmpty);
    expect(reply.text, contains('could not search your catalog yet'));
  });
}
