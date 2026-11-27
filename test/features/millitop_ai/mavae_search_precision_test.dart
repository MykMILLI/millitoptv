import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';

class _Fallback implements AiService {
  @override
  Future<AiReply> reply(AiRequest request) async =>
      const AiReply(text: 'fallback');
}

const _unrelated =
    'My Isekai Life: I Gained a Second Character Class and Became '
    'the Strongest Sage in the World! (2022) S01 E01';

Future<MavaeCatalogService> _fixture({required bool includeMovie}) async {
  final cache = MediaCatalogCache(memory: {}, persist: false);
  const source = LiveTvSource(
    id: 'precision-fixture',
    name: 'Precision fixture',
    type: 'm3u',
    m3uUrl: 'https://example.invalid/fixture.m3u',
  );

  await cache.saveSource(
    1,
    source,
    movies: [
      if (includeMovie)
        const LiveTvMediaItem(
          id: 'cop-half',
          title: 'Cop and a Half',
          streamUrl: 'https://example.invalid/movie',
          year: 1993,
        ),
    ],
    series: const [
      LiveTvMediaItem(
        id: 'unrelated-episode',
        title: _unrelated,
        streamUrl: 'https://example.invalid/episode',
        series: true,
      ),
    ],
  );

  return MavaeCatalogService(
    profileId: 1,
    fallback: _Fallback(),
    cache: cache,
    sourcesLoader: (_) async => [source],
    connectionKeyProvider: () => 'precision-fixture-connection',
  );
}

void main() {
  test('find strips library wording from requested title', () {
    expect(
      mavaeTitleQuery('Find cop and a half in my library'),
      'cop and a half',
    );
    expect(
      mavaeTitleQuery('Find "Cop and a Half" in my library.'),
      'Cop and a Half',
    );
    expect(
      mavaeTitleQuery('Search for Cop and a Half in the catalog'),
      'Cop and a Half',
    );
  });

  test('unrelated series cannot match through ordinary words', () {
    expect(
      mavaeMatchesTitle(_unrelated, 'cop and a half in my library'),
      isFalse,
    );
    expect(mavaeMatchesTitle(_unrelated, 'cop and a half'), isFalse);
  });

  test('distinctive title words cannot be missing', () {
    expect(mavaeMatchesTitle('Half a World Away', 'Cop and a Half'), isFalse);
    expect(mavaeMatchesTitle('Halloween', 'Halloween H20'), isFalse);
    expect(mavaeMatchesTitle('With Love', 'It'), isFalse);
  });

  test('legitimate punctuation fraction and franchise matches survive', () {
    expect(mavaeMatchesTitle('Cop & a Half (1993)', 'Cop and a Half'), isTrue);
    expect(mavaeMatchesTitle('Cop and a Half (1993)', 'Cop and a 1/2'), isTrue);
    expect(
      mavaeMatchesTitle(
        'Halloween H20: 20 Years Later (1998)',
        'Halloween H20',
      ),
      isTrue,
    );
    expect(mavaeMatchesTitle('Halloween II', 'Halloween'), isTrue);
    expect(mavaeMatchesTitle('It (2017)', 'It'), isTrue);
  });

  test('screenshot query returns only the actual movie', () async {
    final service = await _fixture(includeMovie: true);
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: [
          AiMessage(
            role: AiRole.user,
            text: 'Find cop and a half in my library',
          ),
        ],
      ),
    );

    expect(reply.media.length, 1);
    expect(reply.media.single.title, 'Cop and a Half');
    expect(reply.media.single.mediaType, 'movie');
    expect(reply.text, isNot(contains('My Isekai Life')));
    expect(reply.text, contains('for "cop and a half"'));
  });

  test(
    'missing requested movie does not produce unrelated episode results',
    () async {
      final service = await _fixture(includeMovie: false);
      final reply = await service.search('cop and a half in my library');

      expect(reply.media, isEmpty);
      expect(reply.text, contains('did not find a match'));
      expect(reply.text, isNot(contains('My Isekai Life')));
    },
  );
}
