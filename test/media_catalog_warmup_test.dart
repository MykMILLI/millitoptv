import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';
import 'package:millitop_tv/services/media_catalog_warmup.dart';

void main() {
  LiveTvSource source({
    required String id,
    String type = 'm3u',
    String name = 'Source',
  }) => LiveTvSource(id: id, name: name, type: type, m3uUrl: 'https://example.com/list.m3u');

  LiveTvMediaItem movie(String id) => LiveTvMediaItem(
    id: id,
    title: id,
    streamUrl: 'https://stream.example/$id',
  );

  test('warms managed catalog and media sources after profile is ready', () async {
    int managedFetches = 0;
    int sourceFetches = 0;
    int managedSaves = 0;
    int sourceSaves = 0;
    String? managedVersionSent;
    final sources = [source(id: 'm3u-1')];

    final service = MediaCatalogWarmupService(
      connectionSnapshot: () => (connected: true, key: 'conn-1'),
      loadSources: (_) async => sources,
      retainSources: (_, __) async {},
      readManagedCatalogCache: (_, __) async => null,
      saveManagedCatalogCache: (_, __, ___, {String? version}) async {
        managedSaves++;
      },
      readSourceCache: (_, __) async => null,
      saveSourceCache: (_, __, {required movies, required series, DateTime? savedAt}) async {
        sourceSaves++;
        expect(movies, isNotEmpty);
      },
      fetchManagedCatalog: ({
        required expectedConnection,
        required profileId,
        String? catalogVersion,
      }) async {
        managedFetches++;
        managedVersionSent = catalogVersion;
        return {'catalogVersion': 'v2', 'libraries': []};
      },
      loadMovies: (_) async {
        sourceFetches++;
        return [movie('m1')];
      },
      loadSeries: (_) async => [movie('s1')],
    );

    await service.warmProfile(7);

    expect(managedFetches, 1);
    expect(managedVersionSent, isNull);
    expect(sourceFetches, 1);
    expect(managedSaves, 1);
    expect(sourceSaves, 1);
  });

  test('skips source fetch when cache is still fresh', () async {
    int movieFetches = 0;
    int sourceSaves = 0;
    final cached = MediaCatalogCacheEntry(
      savedAt: DateTime.utc(2026, 1, 1, 0, 0, 0),
      movies: [movie('old-movie')],
      series: [movie('old-series')],
    );
    final now = DateTime.utc(2026, 1, 1, 0, 20, 0);

    final service = MediaCatalogWarmupService(
      connectionSnapshot: () => (connected: true, key: 'conn-2'),
      loadSources: (_) async => [source(id: 'm3u-2')],
      retainSources: (_, __) async {},
      readManagedCatalogCache: (_, __) async => null,
      saveManagedCatalogCache: (_, __, ___, {String? version}) async {},
      readSourceCache: (_, __) async => cached,
      saveSourceCache: (_, __, {required movies, required series, DateTime? savedAt}) async {
        sourceSaves++;
      },
      fetchManagedCatalog: ({
        required expectedConnection,
        required profileId,
        String? catalogVersion,
      }) async => {'catalogVersion': 'v3', 'libraries': []},
      loadMovies: (_) async {
        movieFetches++;
        return [movie('new')];
      },
      loadSeries: (_) async => [],
      now: () => now,
    );

    await service.warmProfile(4);

    expect(movieFetches, 0);
    expect(sourceSaves, 0);
  });

  test('deduplicates concurrent warmup requests for the same profile', () async {
    int loadSourcesCalls = 0;
    final hold = Completer<void>();

    final service = MediaCatalogWarmupService(
      connectionSnapshot: () => (connected: true, key: 'conn-3'),
      loadSources: (_) async {
        loadSourcesCalls++;
        await hold.future;
        return [source(id: 'm3u-3')];
      },
      retainSources: (_, __) async {},
      readManagedCatalogCache: (_, __) async => null,
      saveManagedCatalogCache: (_, __, ___, {String? version}) async {},
      readSourceCache: (_, __) async => null,
      saveSourceCache: (_, __, {required movies, required series, DateTime? savedAt}) async {},
      fetchManagedCatalog: ({
        required expectedConnection,
        required profileId,
        String? catalogVersion,
      }) async => {'catalogVersion': 'v1', 'libraries': []},
      loadMovies: (_) async => [],
      loadSeries: (_) async => [],
    );

    final a = service.warmProfile(12);
    final b = service.warmProfile(12);
    hold.complete();
    await Future.wait([a, b]);

    expect(loadSourcesCalls, 1);
  });
}
