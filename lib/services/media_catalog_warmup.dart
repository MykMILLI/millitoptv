import 'dart:async';

import 'app_log.dart';
import 'device_connection.dart';
import 'home_preferences.dart';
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
    DateTime Function()? now,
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
       _now = now ?? DateTime.now;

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
  final DateTime Function() _now;

  final Map<String, Future<void>> _inFlightByProfile = {};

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
    final task = _warmProfileInternal(profileId, state.key).whenComplete(() {
      _inFlightByProfile.remove(key);
    });
    _inFlightByProfile[key] = task;
    return task;
  }

  Future<void> _warmProfileInternal(int profileId, String connectionKey) async {
    final sources = await _loadSources(profileId);
    await _retainSources(profileId, sources.map((item) => item.id));
    await _warmManagedCatalog(profileId, connectionKey);

    await Future.wait([
      for (final source in sources)
        if (!_isManagedSource(source)) _warmSource(profileId, source),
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
      final loaded = await Future.wait([
        _loadMovies(source),
        _loadSeries(source),
      ]);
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
