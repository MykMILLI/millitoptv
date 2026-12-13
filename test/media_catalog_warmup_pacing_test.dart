import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_warmup.dart';

LiveTvSource _source(String id) => LiveTvSource(
  id: id,
  name: id,
  type: 'm3u',
  m3uUrl: 'https://example.com/$id.m3u',
);

LiveTvMediaItem _item(String id) =>
    LiveTvMediaItem(id: id, title: id, streamUrl: 'https://stream.example/$id');

void main() {
  /// Runs a profile warm-up over three sources and reports the most loads
  /// that were ever in flight at the same moment.
  Future<int> peakLoads({required bool lowPower}) async {
    var running = 0;
    var peak = 0;
    Future<List<LiveTvMediaItem>> load(String id) async {
      running++;
      if (running > peak) peak = running;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      running--;
      return [_item(id)];
    }

    final service = MediaCatalogWarmupService(
      connectionSnapshot: () => (connected: true, key: 'conn'),
      loadSources: (_) async => [_source('a'), _source('b'), _source('c')],
      retainSources: (_, __) async {},
      readManagedCatalogCache: (_, __) async => null,
      saveManagedCatalogCache: (_, __, ___, {String? version}) async {},
      readSourceCache: (_, __) async => null,
      saveSourceCache: (_, __, {required movies, required series, savedAt}) async {},
      fetchManagedCatalog: ({
        required expectedConnection,
        required profileId,
        String? catalogVersion,
      }) async => {'catalogVersion': 'v1', 'libraries': []},
      loadMovies: (s) => load('m-${s.id}'),
      loadSeries: (s) => load('s-${s.id}'),
      lowPower: () => lowPower,
      startupDelay: Duration.zero,
    );
    await service.warmProfile(1);
    return peak;
  }

  test('normal devices load every source at the same time', () async {
    expect(await peakLoads(lowPower: false), greaterThan(1));
  });

  test('TV boxes load one list at a time', () async {
    expect(await peakLoads(lowPower: true), 1);
  });

  test('TV channel warm-up waits for the startup delay', () async {
    final loaded = <String>[];
    final service = MediaCatalogWarmupService(
      loadSources: (_) async => [_source('a')],
      readChannelCache: (_) async => null,
      loadChannels: (s) async {
        loaded.add(s.id);
        return const <LiveTvChannel>[];
      },
      saveChannelCache: (_, __) async {},
      lowPower: () => true,
      startupDelay: const Duration(milliseconds: 300),
    );
    final done = service.warmChannels(1);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(loaded, isEmpty);
    await done;
    expect(loaded, ['a']);
  });
}
