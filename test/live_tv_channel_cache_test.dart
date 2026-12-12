import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_channel_cache.dart';
import 'package:millitop_tv/services/live_tv_epg.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_warmup.dart';

LiveTvSource _source({String id = 's1', String password = 'pw', String type = 'xtream'}) =>
    LiveTvSource(
      id: id,
      name: 'Provider',
      type: type,
      serverUrl: 'http://provider.example',
      username: 'u',
      password: password,
    );

LiveTvChannel _channel(String title) => LiveTvChannel(
  title: title,
  streamUrl: 'http://provider.example/live/$title.ts',
  group: 'News',
  logo: 'http://provider.example/$title.png',
  tvgId: 'id-$title',
  streamId: '42',
);

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('live_tv_channel_cache_test');
    LiveTvChannelCache.resetMemoryForTest();
  });
  tearDown(() async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  LiveTvChannelCache cache({Map<String, LiveTvChannelCacheEntry>? memory}) =>
      LiveTvChannelCache(directory: () async => dir, memory: memory ?? {});

  test('a saved list is read back from disk by a fresh cache', () async {
    final now = DateTime.utc(2026, 12, 11, 12);
    await cache().save(_source(), [_channel('A'), _channel('B')], savedAt: now);

    // New instance, empty memory: this must come from the file.
    final entry = await cache().read(_source(), now: now);
    expect(entry, isNotNull);
    expect(entry!.channels.map((c) => c.title), ['A', 'B']);
    expect(entry.channels.first.tvgId, 'id-A');
    expect(entry.channels.first.streamId, '42');
    expect(entry.channels.first.logo, 'http://provider.example/A.png');
    expect(entry.age(now.add(const Duration(minutes: 5))).inMinutes, 5);
  });

  test('changing the source login discards its cached list', () async {
    await cache().save(_source(), [_channel('A')]);
    expect(await cache().read(_source(password: 'other')), isNull);
    expect(await cache().read(_source()), isNotNull);
  });

  test('an empty answer never replaces a good list', () async {
    await cache().save(_source(), [_channel('A')]);
    await cache().save(_source(), const []);
    final entry = await cache().read(_source());
    expect(entry!.channels.single.title, 'A');
  });

  test('lists older than the maximum age are not trusted', () async {
    final saved = DateTime.utc(2026, 1, 1);
    await cache().save(_source(), [_channel('A')], savedAt: saved);
    final later = saved.add(LiveTvChannelCache.maxAge + const Duration(days: 1));
    expect(await cache().read(_source(), now: later), isNull);
  });

  test('a corrupt file is a miss, not a crash', () async {
    await cache().save(_source(), [_channel('A')]);
    for (final file in Directory('${dir.path}/live_tv_channel_cache').listSync()) {
      if (file is File) {
        await file.writeAsString('{not json');
      }
    }
    expect(await cache().read(_source()), isNull);
  });

  test('clear removes the list', () async {
    await cache().save(_source(), [_channel('A')]);
    await cache().clear(_source());
    expect(await cache().read(_source()), isNull);
  });

  test('guide memory is reused while fresh and dropped when stale', () {
    LiveTvEpgMemory.resetForTest();
    final epg = LiveTvEpg(const {});
    final at = DateTime.utc(2026, 12, 11, 12);
    LiveTvEpgMemory.put(_source(), epg, now: at);
    expect(
      LiveTvEpgMemory.get(_source(), now: at.add(const Duration(minutes: 10))),
      same(epg),
    );
    expect(
      LiveTvEpgMemory.get(_source(), now: at.add(const Duration(hours: 2))),
      isNull,
    );
    expect(LiveTvEpgMemory.get(_source(id: 's2', password: 'x'), now: at), isNull);
  });

  group('channel warm-up', () {
    MediaCatalogWarmupService service({
      required List<LiveTvSource> sources,
      required LiveTvChannelCacheEntry? Function(LiveTvSource) cached,
      required void Function(LiveTvSource) onLoad,
      required void Function(LiveTvSource, int) onSave,
      DateTime? now,
      bool fail = false,
    }) => MediaCatalogWarmupService(
      loadSources: (_) async => sources,
      readChannelCache: (s) async => cached(s),
      loadChannels: (s) async {
        onLoad(s);
        if (fail) {
          throw StateError('provider down');
        }
        return [_channel('A')];
      },
      saveChannelCache: (s, channels) async => onSave(s, channels.length),
      now: () => now ?? DateTime.utc(2026, 12, 11, 12),
    );

    test('downloads lists that are missing and skips fresh ones', () async {
      final loaded = <String>[];
      final saved = <String>[];
      final now = DateTime.utc(2026, 12, 11, 12);
      await service(
        sources: [
          _source(id: 'missing'),
          _source(id: 'fresh'),
          _source(id: 'stale'),
          _source(id: 'movies-only', type: 'managed'),
        ],
        cached: (s) => switch (s.id) {
          'fresh' => LiveTvChannelCacheEntry(
            savedAt: now.subtract(const Duration(minutes: 3)),
            channels: [_channel('A')],
          ),
          'stale' => LiveTvChannelCacheEntry(
            savedAt: now.subtract(const Duration(hours: 3)),
            channels: [_channel('A')],
          ),
          _ => null,
        },
        onLoad: (s) => loaded.add(s.id),
        onSave: (s, n) => saved.add('${s.id}:$n'),
        now: now,
      ).warmChannels(1);
      expect(loaded.toSet(), {'missing', 'stale'});
      expect(saved.toSet(), {'missing:1', 'stale:1'});
    });

    test('a failing provider is swallowed and nothing is saved', () async {
      var saves = 0;
      await service(
        sources: [_source()],
        cached: (_) => null,
        onLoad: (_) {},
        onSave: (_, __) => saves++,
        fail: true,
      ).warmChannels(1);
      expect(saves, 0);
    });
  });
}
