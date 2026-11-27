import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';

class _NoFallback implements AiService {
  @override
  Future<AiReply> reply(AiRequest request) async => throw StateError(
    'Catalog search must not use the language-model fallback.',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('spoken title matches the exact 1993 screenshot label', () {
    expect(mavaeMatchesTitle('Cop & ½ (1993)', 'cop and a half'), isTrue);
    expect(mavaeMatchesTitle('Cop & 1/2 (1993)', 'cop and a half'), isTrue);
    expect(mavaeMatchesTitle('Cop & 1⁄2 (1993)', 'cop and a half'), isTrue);
  });

  test('fraction spelling does not admit unrelated cop or copy titles', () {
    for (final title in [
      'Bon Cop Bad Cop (2006)',
      'Carbon Copy (1981)',
      'Certified Copy (2010)',
      'Clone Cops (2024)',
    ]) {
      expect(
        mavaeMatchesTitle(title, 'cop and a half'),
        isFalse,
        reason: title,
      );
    }
  });

  test('realistic cached movie label returns the 1993 movie card', () async {
    final cache = MediaCatalogCache(memory: {}, persist: false);
    const source = LiveTvSource(
      id: 'fraction-fixture',
      name: 'Live TV',
      type: 'm3u',
      m3uUrl: 'https://fixture.invalid/playlist',
    );
    await cache.saveSource(
      1,
      source,
      movies: const [
        LiveTvMediaItem(
          id: 'movie-1993',
          title: 'Cop & ½ (1993)',
          streamUrl: 'https://fixture.invalid/movie-1993',
          year: 1993,
        ),
        LiveTvMediaItem(
          id: 'wrong',
          title: 'Clone Cops (2024)',
          streamUrl: 'https://fixture.invalid/wrong',
          year: 2024,
        ),
      ],
      series: const [],
    );
    final service = MavaeCatalogService(
      profileId: 1,
      fallback: _NoFallback(),
      cache: cache,
      sourcesLoader: (_) async => [source],
      connectionKeyProvider: () => 'fraction-fixture',
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(
            role: AiRole.user,
            text: 'find cop and a half in my library',
          ),
        ],
      ),
    );
    expect(reply.media.length, 1);
    expect(reply.media.single.mediaId, 'movie-1993');
    expect(reply.media.single.title, 'Cop & ½ (1993)');
  });
}
