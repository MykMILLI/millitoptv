import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'adult_content.dart';
import 'home_preferences.dart';
import 'jellyfin_client.dart';
import 'live_tv_now_playing.dart';
import 'live_tv_source.dart';
import 'media_catalog_cache.dart';
import 'pip_playback.dart';
import 'web_proxy.dart';

/// Where a card's preview comes from, and how many streams its provider
/// allows at once.
class PreviewStream {
  const PreviewStream({
    required this.url,
    required this.maxStreams,
    this.startAt = Duration.zero,
  });

  final String url;

  /// Simultaneous streams the provider allows (Xtream 1, M3U 5); null when
  /// there is no limit (Jellyfin).
  final int? maxStreams;
  final Duration startAt;
}

/// One muted preview at a time for Home's cards (Live TV, movies, shows).
///
/// Previews respect provider stream limits: when something is already
/// playing (the mini-player), a 1-stream Xtream provider gets no preview, so
/// the preview can never knock out what the viewer is watching.
class PreviewPlayback extends ChangeNotifier {
  PreviewPlayback._();
  static final PreviewPlayback instance = PreviewPlayback._();

  /// Turned off on platforms without a video backend.
  static bool enabled = !kIsWeb;

  /// False in automated widget tests (no video engine there).
  static bool get isAvailable =>
      enabled &&
      !WidgetsBinding.instance.runtimeType.toString().contains('Test');

  static const xtreamStreams = 1;
  static const m3uStreams = 5;

  Player? _player;
  VideoController? _video;
  String? _activeKey;
  bool _ready = false;
  int _generation = 0;

  String? get activeKey => _activeKey;
  VideoController? get video => _ready ? _video : null;

  /// True when one more stream would stay within the provider's limit.
  static bool allowed(int? maxStreams) {
    if (maxStreams == null) return true;
    final otherStreams = PipPlaybackController.instance.hasVisibleMiniPlayer
        ? 1
        : 0;
    return otherStreams + 1 <= maxStreams;
  }

  Future<void> start(String key, PreviewStream stream) async {
    if (!isAvailable || !allowed(stream.maxStreams)) return;
    if (_activeKey == key) return;
    final generation = ++_generation;
    _activeKey = key;
    _ready = false;
    notifyListeners();
    try {
      MediaKit.ensureInitialized();
      final player = _player ??= Player();
      _video ??= VideoController(player);
      await player.setVolume(0);
      await player.open(Media(WebProxy.instance.media(stream.url)), play: true);
      if (stream.startAt > Duration.zero) {
        // Seek once the stream knows its length (skips studio logos).
        final duration = await player.stream.duration
            .firstWhere((d) => d > Duration.zero)
            .timeout(const Duration(seconds: 8), onTimeout: () => Duration.zero);
        if (duration > stream.startAt * 2) await player.seek(stream.startAt);
      }
      if (generation != _generation) return;
      _ready = true;
      notifyListeners();
    } catch (error) {
      debugPrint('Preview could not start: $error');
      if (generation == _generation) await stop(key);
    }
  }

  /// Stops whatever preview is playing (frees the provider stream).
  Future<void> stopAll() async {
    final key = _activeKey;
    if (key != null) await stop(key);
  }

  /// Stops previews whenever a new screen opens, so a full player never
  /// competes with a preview for a 1-stream Xtream account.
  static final NavigatorObserver routeObserver = _PreviewRouteObserver();

  Future<void> stop(String key) async {
    if (_activeKey != key) return;
    _generation++;
    _activeKey = null;
    _ready = false;
    notifyListeners();
    try {
      await _player?.stop();
    } catch (_) {}
  }

  // ---- Finding a preview stream for Home's cards ---------------------------

  static int? _limitFor(LiveTvSource source) =>
      source.isXtream ? xtreamStreams : m3uStreams;

  /// The channel saved in "Continue watching" (key like `tvg:espn.us`).
  static Future<PreviewStream?> forChannel(
    int profileId,
    String sourceId,
    String channelKey,
  ) async {
    final sources = await HomePreferences().liveTvSources(profileId);
    final source = sources.where((s) => s.id == sourceId).firstOrNull;
    if (source == null || AdultContent.isAdultLabel(source.name)) return null;
    final channel = await LiveTvNowPlayingService.instance.channelForKey(
      source,
      channelKey,
    );
    final url = channel?.streamUrl.trim() ?? '';
    if (url.isEmpty) return null;
    return PreviewStream(url: url, maxStreams: _limitFor(source));
  }

  /// A movie or show from Movies & Series (provider VOD or Jellyfin).
  static Future<PreviewStream?> forMedia(
    int profileId, {
    required String sourceId,
    required String mediaId,
    required String mediaType,
  }) async {
    const skipIntro = Duration(minutes: 2);
    if (isJellyfinSourceId(sourceId)) {
      if (mediaType == 'series') return null; // a series id is not playable
      final account = await JellyfinAccountStore.instance().load(profileId);
      if (account == null) return null;
      return PreviewStream(
        url: JellyfinApi.forAccount(account).streamUrl(mediaId),
        maxStreams: null,
        startAt: skipIntro,
      );
    }
    final sources = await HomePreferences().liveTvSources(profileId);
    final source = sources.where((s) => s.id == sourceId).firstOrNull;
    if (source == null) return null;
    final entry = await MediaCatalogCache().source(profileId, source);
    if (entry == null) return null;
    final item = [...entry.movies, ...entry.series]
        .where((i) => i.id == mediaId)
        .firstOrNull;
    final url = item?.streamUrl.trim() ?? '';
    if (item == null || AdultContent.isAdult(item) || !url.startsWith('http')) {
      return null;
    }
    return PreviewStream(
      url: url,
      maxStreams: _limitFor(source),
      startAt: item.series ? Duration.zero : skipIntro,
    );
  }
}

class _PreviewRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    unawaited(PreviewPlayback.instance.stopAll());
  }
}
