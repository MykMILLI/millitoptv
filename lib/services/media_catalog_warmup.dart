import 'dart:async';

import 'android_tv_platform.dart';
import 'app_log.dart';
import 'device_connection.dart';
import 'home_preferences.dart';
import 'live_tv_channel_cache.dart';
import 'live_tv_control.dart';
import 'live_tv_playlist.dart';
import 'live_tv_source.dart';
import 'media_catalog_cache.dart';

typedef ConnectionSnapshot = ({bool connected, String key});

class MediaCatalogWarmupService {
  MediaCatalogWarmupService({
    ConnectionSnapshot Function()? connectionSnapshot,
    Future<List<LiveTvSource>> Function(int profileId)? loadSources,
    Future<void> Function(int profileId, Iterable<String> sourceIds)?
        retainSources,
    Future<ManagedCatalogCacheEntry?> Function(
      int profileId,
      String connectionKey,
    )?
    readManagedCatalogCache,
    Future<void> Function(
      int profileId,
      String connectionKey,
      Map<String, dynamic> response, {
      String? version,
    })?
    saveManagedCatalogCache,
    Future<MediaCatalogCacheEntry?> Function(
      int profileId,
      LiveTvSource source,
    )?
    readSourceCache,
    Future<void> Function(
      int profileId,
      LiveTvSource source, {
      required List<LiveTvMediaItem> movies,
      required List<LiveTvMediaItem> series,
      DateTime? savedAt,
    })?
    saveSourceCache,
    Future<Map<String, dynamic>> Function({
      required String expectedConnection,
      required int profileId,
      String? catalogVersion,
    })?
    fetchManagedCatalog,
    Future<List<LiveTvMediaItem>> Function(LiveTvSource source)? loadMovies,
    Future<List<LiveTvMediaItem>> Function(LiveTvSource source)? loadSeries,
    Future<LiveTvChannelCacheEntry?> Function(LiveTvSource source)?
    readChannelCache,
    Future<void> Function(LiveTvSource source, List<LiveTvChannel> channels)?
    saveChannelCache,
    Future<List<LiveTvChannel>> Function(LiveTvSource source)? loadChannels,
    DateTime Function()? now,
    bool Function()? lowPower,
    Duration? startupDelay,
  }) : _connectionSnapshot =
           connectionSnapshot ??
           (() => (
             connected: DeviceConnection.instance.isConnected,
             key: DeviceConnection.instance.connectionKey,
           )),
       _loadSources = loadSources ?? HomePreferences().liveTvSources,
       _retainSources = retainSources ?? MediaCatalogCache().retainSources,
       _readManagedCatalogCache =
           readManagedCatalogCache ?? MediaCatalogCache().managedCatalog,
       _saveManagedCatalogCache =
           saveManagedCatalogCache ?? MediaCatalogCache().saveManagedCatalog,
       _readSourceCache = readSourceCache ?? MediaCatalogCache().source,
       _saveSourceCache = saveSourceCache ?? MediaCatalogCache().saveSource,
       _fetchManagedCatalog =
           fetchManagedCatalog ?? LiveTvControlService().mediaLibraryCatalog,
       _loadMovies = loadMovies ?? const LiveTvPlaylistService().loadMovies,
       _loadSeries = loadSeries ?? const LiveTvPlaylistService().loadSeries,
       _readChannelCache =
           readChannelCache ?? ((source) => LiveTvChannelCache().read(source)),
       _saveChannelCache =
           saveChannelCache ??
           ((source, channels) => LiveTvChannelCache().save(source, channels)),
       _loadChannels =
           loadChannels ??
           ((source) async =>
               (await const LiveTvPlaylistService().loadFromSource(
                 source,
               )).channels),
       _now = now ?? DateTime.now,
       _lowPower = lowPower ?? (() => AndroidTvPlatform.instance.isTv),
       _startupDelay = startupDelay ?? const Duration(seconds: 60);

  static final MediaCatalogWarmupService instance = MediaCatalogWarmupService();

  final ConnectionSnapshot Function() _connectionSnapshot;
  final Future<List<LiveTvSource>> Function(int profileId) _loadSources;
  final Future<void> Function(int profileId, Iterable<String> sourceIds)
  _retainSources;
  final Future<ManagedCatalogCacheEntry?> Function(
    int profileId,
    String connectionKey,
  )
  _readManagedCatalogCache;
  final Future<void> Function(
    int profileId,
    String connectionKey,
    Map<String, dynamic> response, {
    String? version,
  })
  _saveManagedCatalogCache;
  final Future<MediaCatalogCacheEntry?> Function(
    int profileId,
    LiveTvSource source,
  )
  _readSourceCache;
  final Future<void> Function(
    int profileId,
    LiveTvSource source, {
    required List<LiveTvMediaItem> movies,
    required List<LiveTvMediaItem> series,
    DateTime? savedAt,
  })
  _saveSourceCache;
  final Future<Map<String, dynamic>> Function({
    required String expectedConnection,
    required int profileId,
    String? catalogVersion,
  })
  _fetchManagedCatalog;
  final Future<List<LiveTvMediaItem>> Function(LiveTvSource source)
  _loadMovies;
  final Future<List<LiveTvMediaItem>> Function(LiveTvSource source)
  _loadSeries;
  final Future<LiveTvChannelCacheEntry?> Function(LiveTvSource source)
  _readChannelCache;
  final Future<void> Function(LiveTvSource source, List<LiveTvChannel> channels)
  _saveChannelCache;
  final Future<List<LiveTvChannel>> Function(LiveTvSource source)
  _loadChannels;
  final DateTime Function() _now;

  /// TV boxes are slow, 32-bit and short on memory. Parsing every provider's
  /// movie, series and channel lists at once while the app is starting froze
  /// the UI (Android reported "input dispatching timed out"). In this mode the
  /// jobs wait for the app to settle, run strictly one at a time, and yield
  /// to the UI between steps.
  final bool Function() _lowPower;
  final Duration _startupDelay;
  Future<void> _lane = Future<void>.value();
  bool _settled = false;

  Future<void> _paced(Future<void> Function() job) {
    if (!_lowPower()) {
      return job();
    }
    final next = _lane.catchError((Object _) {}).then((_) async {
      if (!_settled) {
        await Future<void>.delayed(_startupDelay);
        _settled = true;
      }
      return job();
    });
    _lane = next;
    return next;
  }

  Future<void> _yieldToUi() => _lowPower()
      ? Future<void>.delayed(const Duration(milliseconds: 250))
      : Future<void>.value();

  final Map<String, Future<void>> _inFlightByProfile = {};
  final Map<int, Future<void>> _channelsInFlight = {};

  /// Downloads each Live TV source's channel list in the background (when its
  /// saved copy is missing or stale) so the channels screen opens already
  /// filled. Needs no dashboard connection: providers are contacted directly.
  Future<void> warmChannels(int profileId) {
    final running = _channelsInFlight[profileId];
    if (running != null) {
      return running;
    }
    final task = _paced(() => _warmChannelsInternal(profileId)).whenComplete(() {
      _channelsInFlight.remove(profileId);
    });
    _channelsInFlight[profileId] = task;
    return task;
  }

  Future<void> _warmChannelsInternal(int profileId) async {
    try {
      final sources = (await _loadSources(
        profileId,
      )).where((item) => item.isM3u || item.isXtream).toList();
      // Two at a time (one on a TV): this runs while the app is starting.
      final batch = _lowPower() ? 1 : 2;
      for (var start = 0; start < sources.length; start += batch) {
        await Future.wait([
          for (final source in sources.skip(start).take(batch))
            _warmChannelSource(source),
        ]);
        await _yieldToUi();
      }
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.catalog,
        'Background channel warmup failed',
        error: error,
        stackTrace: stack,
        details: {'profileId': profileId},
      );
    }
  }

  Future<void> _warmChannelSource(LiveTvSource source) async {
    try {
      final cached = await _readChannelCache(source);
      if (cached != null && cached.age(_now()) <= LiveTvChannelCache.freshFor) {
        return;
      }
      final channels = await _loadChannels(
        source,
      ).timeout(const Duration(seconds: 40));
      await _saveChannelCache(source, channels);
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.catalog,
        'Background channel list warmup failed',
        error: error,
        stackTrace: stack,
        details: {'sourceId': source.id},
      );
    }
  }

  Future<void> warmProfile(int profileId) {
    final state = _connectionSnapshot();
    if (!state.connected || state.key.isEmpty) {
      return Future.value();
    }
    final key = '$profileId|${state.key}';
    final running = _inFlightByProfile[key];
    if (running != null) {
      return running;
    }
    final task = _paced(() => _warmProfileInternal(profileId, state.key))
        .whenComplete(() {
      _inFlightByProfile.remove(key);
    });
    _inFlightByProfile[key] = task;
    return task;
  }

  Future<void> _warmProfileInternal(int profileId, String connectionKey) async {
    final sources = await _loadSources(profileId);
    await _retainSources(profileId, sources.map((item) => item.id));
    await _warmManagedCatalog(profileId, connectionKey);

    final direct = [
      for (final source in sources)
        if (!_isManagedSource(source)) source,
    ];
    if (_lowPower()) {
      for (final source in direct) {
        await _warmSource(profileId, source);
        await _yieldToUi();
      }
      return;
    }
    await Future.wait([
      for (final source in direct) _warmSource(profileId, source),
    ]);
  }

  Future<void> _warmManagedCatalog(int profileId, String connectionKey) async {
    try {
      final cached = await _readManagedCatalogCache(profileId, connectionKey);
      final response = await _fetchManagedCatalog(
        expectedConnection: connectionKey,
        profileId: profileId,
        catalogVersion: cached?.version,
      );
      if (response['unchanged'] == true && cached != null) {
        return;
      }
      await _saveManagedCatalogCache(
        profileId,
        connectionKey,
        response,
        version: response['catalogVersion']?.toString(),
      );
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.catalog,
        'Background dashboard catalog warmup failed',
        error: error,
        stackTrace: stack,
        details: {'profileId': profileId},
      );
    }
  }

  Future<void> _warmSource(int profileId, LiveTvSource source) async {
    try {
      final cached = await _readSourceCache(profileId, source);
      if (cached != null &&
          cached.age(_now()) <= MediaCatalogCache.freshFor) {
        return;
      }
      final List<List<LiveTvMediaItem>> loaded;
      if (_lowPower()) {
        final movies = await _loadMovies(source);
        await _yieldToUi();
        loaded = [movies, await _loadSeries(source)];
      } else {
        loaded = await Future.wait([_loadMovies(source), _loadSeries(source)]);
      }
      await _saveSourceCache(
        profileId,
        source,
        movies: loaded[0],
        series: loaded[1],
      );
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.catalog,
        'Background source catalog warmup failed',
        error: error,
        stackTrace: stack,
        details: {'profileId': profileId, 'sourceId': source.id},
      );
    }
  }

  static bool _isManagedSource(LiveTvSource source) =>
      source.id.startsWith('managed:');
}
