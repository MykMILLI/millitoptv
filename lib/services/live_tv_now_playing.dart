import 'dart:async';

import 'live_tv_epg.dart';
import 'live_tv_playlist.dart';
import 'live_tv_source.dart';

typedef XtreamShortEpgLoader =
    Future<List<LiveTvProgram>> Function(LiveTvSource source, String streamId);
typedef LiveTvChannelListLoader =
    Future<LiveTvPlaylist> Function(LiveTvSource source);
typedef XmltvGuideLoader = Future<LiveTvEpg> Function(String url);

class _Cached<T> {
  _Cached(this.value, this.at);
  final T value;
  final DateTime at;
}

/// One place to answer "what's on this channel?" for any source.
///
/// Xtream sources use the provider's quick per-channel guide first (small and
/// fast), then fall back to the full XMLTV guide. M3U sources use their XMLTV
/// guide. Results are cached briefly so Home, Live TV and Mavae share them.
class LiveTvNowPlayingService {
  LiveTvNowPlayingService({
    XtreamShortEpgLoader? shortEpg,
    LiveTvChannelListLoader? channels,
    XmltvGuideLoader? xmltv,
    DateTime Function()? clock,
  }) : _shortEpg =
           shortEpg ?? const LiveTvPlaylistService().loadXtreamShortEpg,
       _channels = channels ?? const LiveTvPlaylistService().loadFromSource,
       _xmltv = xmltv ?? const LiveTvEpgService().loadFromUrl,
       _clock = clock ?? DateTime.now;

  static final LiveTvNowPlayingService instance = LiveTvNowPlayingService();

  static const _shortTtl = Duration(minutes: 10);
  static const _guideTtl = Duration(hours: 2);
  static const _channelsTtl = Duration(minutes: 30);

  final XtreamShortEpgLoader _shortEpg;
  final LiveTvChannelListLoader _channels;
  final XmltvGuideLoader _xmltv;
  final DateTime Function() _clock;

  final _short = <String, _Cached<List<LiveTvProgram>>>{};
  final _shortRequests = <String, Future<List<LiveTvProgram>>>{};
  final _guides = <String, _Cached<LiveTvEpg>>{};
  final _guideRequests = <String, Future<LiveTvEpg?>>{};
  final _channelLists = <String, _Cached<LiveTvPlaylist>>{};

  bool _fresh(DateTime at, Duration ttl) => _clock().difference(at) < ttl;

  /// The guide address for a source: its saved EPG URL, or for Xtream the
  /// provider's standard xmltv.php address.
  static String? guideUrlFor(LiveTvSource source) {
    final saved = source.epgUrl?.trim() ?? '';
    if (saved.isNotEmpty) return saved;
    if (!source.isXtream) return null;
    final server = source.serverUrl?.trim() ?? '';
    final username = source.username?.trim() ?? '';
    final password = source.password?.trim() ?? '';
    if (server.isEmpty || username.isEmpty || password.isEmpty) return null;
    final parsed = Uri.tryParse(server);
    if (parsed == null || !parsed.isAbsolute) return null;
    return parsed
        .replace(
          path: '/xmltv.php',
          queryParameters: {'username': username, 'password': password},
        )
        .toString();
  }

  /// The source's channel list, cached for a short while.
  Future<List<LiveTvChannel>> channelsFor(LiveTvSource source) async {
    final cached = _channelLists[source.id];
    if (cached != null && _fresh(cached.at, _channelsTtl)) {
      return cached.value.channels;
    }
    final list = await _channels(source);
    _channelLists[source.id] = _Cached(list, _clock());
    return list.channels;
  }

  /// Finds a channel from a saved key such as `tvg:espn.us` or `name:espn hd`.
  Future<LiveTvChannel?> channelForKey(LiveTvSource source, String key) async {
    final channels = await channelsFor(source);
    if (key.startsWith('tvg:')) {
      final tvg = key.substring(4).trim().toLowerCase();
      for (final channel in channels) {
        if ((channel.tvgId ?? '').trim().toLowerCase() == tvg) return channel;
      }
    } else if (key.startsWith('name:')) {
      final name = key.substring(5).trim().toLowerCase();
      for (final channel in channels) {
        if (channel.title.trim().toLowerCase() == name) return channel;
      }
    }
    return null;
  }

  /// Quick per-channel guide only (no full XMLTV download). Used when many
  /// channels need checking, for example by Mavae's game finder.
  Future<List<LiveTvProgram>> quickProgramsFor(
    LiveTvSource source,
    LiveTvChannel channel,
  ) async {
    final streamId = channel.streamId?.trim() ?? '';
    if (!source.isXtream || streamId.isEmpty) return const [];
    final key = '${source.id}|$streamId';
    final cached = _short[key];
    if (cached != null && _fresh(cached.at, _shortTtl)) return cached.value;
    // Searches typed quickly overlap; share one request per channel.
    return _shortRequests.putIfAbsent(key, () async {
      try {
        final values = await _shortEpg(source, streamId);
        _short[key] = _Cached(values, _clock());
        return values;
      } catch (_) {
        return const <LiveTvProgram>[];
      } finally {
        unawaited(Future<void>(() => _shortRequests.remove(key)));
      }
    });
  }

  /// Everything known about what's on [channel]: the quick guide first, then
  /// the full guide.
  Future<List<LiveTvProgram>> programsFor(
    LiveTvSource source,
    LiveTvChannel channel,
  ) async {
    final quick = await quickProgramsFor(source, channel);
    if (quick.isNotEmpty) return quick;
    final url = guideUrlFor(source);
    if (url == null) return const [];
    final guide = await _guide(url);
    if (guide == null) return const [];
    final id = guide.resolveChannelId(
      tvgId: channel.tvgId,
      channelTitle: channel.title,
    );
    if (id == null) return const [];
    return guide.byChannelId[id] ?? const [];
  }

  Future<LiveTvEpg?> _guide(String url) {
    final cached = _guides[url];
    if (cached != null && _fresh(cached.at, _guideTtl)) {
      return Future.value(cached.value);
    }
    return _guideRequests.putIfAbsent(url, () async {
      try {
        final guide = await _xmltv(url).timeout(const Duration(seconds: 90));
        _guides[url] = _Cached(guide, _clock());
        return guide;
      } catch (_) {
        return null;
      } finally {
        unawaited(Future<void>(() => _guideRequests.remove(url)));
      }
    });
  }

  /// The programme on now and the one after it.
  static ({LiveTvProgram? now, LiveTvProgram? next}) nowAndNext(
    List<LiveTvProgram> programs,
    DateTime at,
  ) {
    LiveTvProgram? current;
    LiveTvProgram? upcoming;
    for (final program in programs) {
      if (current == null && program.contains(at)) {
        current = program;
      } else if (upcoming == null && program.start.isAfter(at)) {
        upcoming = program;
      }
      if (current != null && upcoming != null) break;
    }
    return (now: current, next: upcoming);
  }
}
