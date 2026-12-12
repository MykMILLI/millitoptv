import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'continue_watching.dart';
import 'home_preferences.dart';
import 'jellyfin_client.dart';
import 'sync_merge.dart';

/// One episode, kept small: just what is needed to start playback and to
/// know what comes next.
class CachedEpisode {
  final String id;
  final String title;
  final String streamUrl;
  final int season;
  final int episode;
  final String? posterUrl;
  const CachedEpisode({
    required this.id,
    required this.title,
    required this.streamUrl,
    required this.season,
    required this.episode,
    this.posterUrl,
  });

  /// "S2E5 · Title", the same shape the history subtitle uses.
  String get label => 'S${season}E$episode · $title';

  QueuedEpisode toQueued() => QueuedEpisode(
    id: id,
    title: title,
    streamUrl: streamUrl,
    season: season,
    episode: episode,
  );

  static CachedEpisode fromQueued(QueuedEpisode queued) => CachedEpisode(
    id: queued.id,
    title: queued.title,
    streamUrl: queued.streamUrl,
    season: queued.season,
    episode: queued.episode,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'streamUrl': streamUrl,
    'season': season,
    'episode': episode,
    if (posterUrl != null && posterUrl!.isNotEmpty) 'posterUrl': posterUrl,
  };

  static CachedEpisode? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final streamUrl = raw['streamUrl']?.toString() ?? '';
    if (streamUrl.isEmpty) {
      return null;
    }
    return CachedEpisode(
      id: raw['id']?.toString() ?? '',
      title: raw['title']?.toString() ?? '',
      streamUrl: streamUrl,
      season: raw['season'] is num ? (raw['season'] as num).toInt() : 0,
      episode: raw['episode'] is num ? (raw['episode'] as num).toInt() : 0,
      posterUrl: raw['posterUrl']?.toString(),
    );
  }
}

/// What a Continue Watching tap should play.
class ContinueTarget {
  /// The episode to start.
  final CachedEpisode episode;

  /// Every episode in order, and the position of [episode] in it, so the
  /// player can offer previous/next and autoplay.
  final List<CachedEpisode> all;
  final int index;

  /// True when the last episode was finished and [episode] is the one after.
  final bool advanced;
  const ContinueTarget({
    required this.episode,
    required this.all,
    required this.index,
    required this.advanced,
  });

  CachedEpisode? get next => index + 1 < all.length ? all[index + 1] : null;
}

/// The one rule for "what is up next".
class UpNext {
  /// The episode at [index] and the ones after it, as they travel with the
  /// watch history.
  static List<QueuedEpisode> queueFrom(List<CachedEpisode> ordered, int index) {
    if (index < 0 || index >= ordered.length) {
      return const <QueuedEpisode>[];
    }
    return [
      for (final entry in ordered.skip(index).take(LiveTvRecentMedia.queueLimit))
        entry.toQueued(),
    ];
  }

  /// The episode after [currentUrl] in [queue], or null at its end.
  static QueuedEpisode? after(List<QueuedEpisode> queue, String? currentUrl) =>
      ContinueWatching.nextQueued(queue, currentUrl);
}

class SeriesEpisodeCache {
  static const int _maxSeries = 30;
  static const int _maxEpisodes = 800;

  /// Season, then episode number.
  static List<CachedEpisode> order(Iterable<CachedEpisode> episodes) {
    final sorted = [...episodes]
      ..sort((a, b) {
        final bySeason = a.season.compareTo(b.season);
        return bySeason != 0 ? bySeason : a.episode.compareTo(b.episode);
      });
    return sorted;
  }

  /// Pure: picks the episode a Continue Watching entry should play, or null
  /// when it cannot be worked out from [episodes] (unknown episode, or the
  /// series is finished), in which case the caller uses the detail page.
  static ContinueTarget? resolve(
    ContinueItem item,
    List<CachedEpisode> episodes,
  ) {
    final url = item.recent.streamUrl;
    if (url == null || url.isEmpty || episodes.isEmpty) {
      return null;
    }
    final all = order(episodes);
    final at = all.indexWhere((entry) => entry.streamUrl == url);
    if (at < 0) {
      return null;
    }
    final target = item.upNext ? at + 1 : at;
    if (target >= all.length) {
      return null;
    }
    return ContinueTarget(
      episode: all[target],
      all: all,
      index: target,
      advanced: item.upNext,
    );
  }

  static String _indexKey(int profile) => 'home.seriesEpisodes.index.v1.$profile';

  static String _entryKey(int profile, String sourceId, String mediaId) =>
      'home.seriesEpisodes.v1.$profile.${SyncMerge.urlKey('$sourceId|$mediaId')}';

  /// Remembers a series' episodes the moment they are loaded, so a later
  /// Continue Watching tap needs no catalog or provider call.
  static Future<void> save(
    int profile,
    String sourceId,
    String mediaId,
    Iterable<CachedEpisode> episodes,
  ) async {
    try {
      final list = order(episodes).take(_maxEpisodes).toList();
      if (list.isEmpty) {
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final key = _entryKey(profile, sourceId, mediaId);
      await prefs.setString(
        key,
        jsonEncode([for (final entry in list) entry.toJson()]),
      );
      final index = (prefs.getStringList(_indexKey(profile)) ?? <String>[])
          .where((value) => value != key)
          .toList()
        ..insert(0, key);
      for (final stale in index.skip(_maxSeries)) {
        await prefs.remove(stale);
      }
      await prefs.setStringList(
        _indexKey(profile),
        index.take(_maxSeries).toList(),
      );
    } catch (_) {}
  }

  static Future<List<CachedEpisode>> load(
    int profile,
    String sourceId,
    String mediaId,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_entryKey(profile, sourceId, mediaId));
      if (raw == null || raw.isEmpty) {
        return const [];
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return [
        for (final entry in decoded)
          if (CachedEpisode.fromJson(entry) case final episode?) episode,
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// Everything the player needs to start a Continue Watching entry directly.
class ContinuePlayback {
  final String title;
  final String? subtitle;
  final String streamUrl;
  final String? posterUrl;
  final List<CachedEpisode> episodes;
  final int episodeIndex;

  /// True when the last episode was finished and this is the one after it.
  final bool advanced;

  /// What to write back to the history so every device follows along: the
  /// episode being started and the ones after it.
  final List<QueuedEpisode> queue;
  const ContinuePlayback({
    required this.title,
    required this.streamUrl,
    this.subtitle,
    this.posterUrl,
    this.episodes = const <CachedEpisode>[],
    this.episodeIndex = 0,
    this.advanced = false,
    this.queue = const <QueuedEpisode>[],
  });
}

class ContinuePlanner {
  /// Pure: decides how a Continue Watching tap plays. Returns null when the
  /// entry cannot start directly (no saved address, a Jellyfin title that
  /// needs its own sign-in, or a series whose episodes were never cached or
  /// that has no episode left), and the caller then uses the library screen.
  static Future<ContinuePlayback?> plan(
    ContinueItem item,
    Future<List<CachedEpisode>> Function(String sourceId, String mediaId)
    episodesFor,
  ) async {
    final recent = item.recent;
    final url = recent.streamUrl;
    if (url == null || url.trim().isEmpty) {
      return null;
    }
    if (jellyfinItemIdFromUrl(url) != null) {
      return null;
    }
    if (!item.isSeries) {
      return ContinuePlayback(
        title: recent.title,
        subtitle: recent.subtitle,
        streamUrl: url,
        posterUrl: recent.posterUrl,
      );
    }
    // This device's full list when it has one that knows the episode;
    // otherwise the queue that travelled with the history entry, which is
    // what lets a device that never opened the series play the right episode.
    var episodes = await episodesFor(recent.sourceId, recent.mediaId);
    if (!episodes.any((entry) => entry.streamUrl == url)) {
      episodes = [for (final queued in recent.upNext) CachedEpisode.fromQueued(queued)];
    }
    final target = SeriesEpisodeCache.resolve(item, episodes);
    if (target == null || jellyfinItemIdFromUrl(target.episode.streamUrl) != null) {
      return null;
    }
    return ContinuePlayback(
      title: recent.title,
      subtitle: target.episode.label,
      streamUrl: target.episode.streamUrl,
      posterUrl: target.episode.posterUrl ?? recent.posterUrl,
      episodes: target.all,
      episodeIndex: target.index,
      advanced: target.advanced,
      queue: UpNext.queueFrom(target.all, target.index),
    );
  }
}
