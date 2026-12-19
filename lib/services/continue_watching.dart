import 'home_preferences.dart';
import 'jellyfin_client.dart';
import 'sync_merge.dart';
import 'video_playback_memory.dart';

/// One entry of the unified "Continue watching" list, for any source
/// (Jellyfin, Xtream, M3U, NAS): the history record plus how far in you are.
class ContinueItem {
  final LiveTvRecentMedia recent;

  /// 0..1 when a position is known, otherwise null (no bar is drawn).
  final double? progress;

  /// Time left, when both position and duration are known.
  final Duration? remaining;

  /// True for a series whose last-played episode is finished: the next
  /// episode is waiting, so the entry stays but shows no bar.
  final bool upNext;

  /// "S1E4 · Title" of the episode that is waiting, when it is known.
  final String? nextLabel;
  const ContinueItem({
    required this.recent,
    this.progress,
    this.remaining,
    this.upNext = false,
    this.nextLabel,
  });

  /// Whole percent watched, when a bar is shown.
  int? get percent {
    final value = progress;
    if (value == null) return null;
    return (value * 100).round().clamp(1, 99);
  }

  /// A show whose last episode is finished (the next one is waiting).
  bool get completed => upNext;

  bool get isSeries =>
      recent.mediaType == 'series' || recent.mediaType == 'episode';

  String get key => '${recent.sourceId}|${recent.mediaType}|${recent.mediaId}';

  /// One short line: episode label or source, plus time left.
  String get detail {
    final base = (recent.subtitle ?? '').trim().isNotEmpty
        ? recent.subtitle!.trim()
        : (recent.sourceName ?? '').trim();
    final left = remaining;
    String? leftText;
    if (left != null && left.inMinutes >= 1) {
      leftText = left.inMinutes >= 60
          ? '${left.inHours}h ${left.inMinutes % 60}m left'
          : '${left.inMinutes}m left';
    } else if (upNext) {
      leftText = nextLabel != null ? 'Next: $nextLabel' : 'Next episode';
    }
    // A finished episode's own name would only repeat what is already done.
    final showBase = base.isNotEmpty && !(upNext && nextLabel != null);
    return [if (showBase) base, if (leftText != null) leftText].join(' · ');
  }
}

class ContinueWatching {
  /// Under this share watched a movie is not "in progress" yet, and over
  /// [doneFraction] it counts as finished.
  static const double minFraction = 0.03;
  static const double doneFraction = 0.97;

  /// Pure: [progress] maps a stream URL to its saved playback record
  /// ({positionMs, durationMs, complete}). Finished movies are dropped, a
  /// finished episode keeps its series as "next episode", duplicates collapse
  /// to the most recent, and the list is newest first.
  static List<ContinueItem> build(
    List<LiveTvRecentMedia> history,
    Map<String, Map<String, dynamic>> progress, {
    int limit = 20,
    bool Function(LiveTvRecentMedia)? include,
  }) {
    // Newest first by when each title was last actually played: the later of
    // its history time and the time its position was last saved (possibly by
    // another device), not just when it was opened.
    DateTime lastPlayed(LiveTvRecentMedia entry) {
      final saved = SyncMerge.parseUtc(
        (entry.streamUrl == null ? null : progress[entry.streamUrl!])?[
            'updatedAtUtc'],
      );
      final opened = entry.watchedAtUtc.toUtc();
      return saved != null && saved.isAfter(opened) ? saved : opened;
    }

    final sorted = [...history]
      ..sort((a, b) => lastPlayed(b).compareTo(lastPlayed(a)));
    final seen = <String>{};
    final out = <ContinueItem>[];
    for (final entry in sorted) {
      if (include != null && !include(entry)) {
        continue;
      }
      final key = '${entry.sourceId}|${entry.mediaType}|${entry.mediaId}';
      if (!seen.add(key)) {
        continue;
      }
      final series =
          entry.mediaType == 'series' || entry.mediaType == 'episode';
      final record = entry.streamUrl == null ? null : progress[entry.streamUrl!];
      final position = _int(record?['positionMs']);
      final duration = _int(record?['durationMs']);
      final share = duration > 0 ? position / duration : null;
      final complete =
          record?['complete'] == true ||
          (duration > 0 && position >= duration - 8000) ||
          (share != null && share > doneFraction);
      if (complete && !series) {
        continue;
      }
      // A movie barely started is not something to "continue".
      final barelyStarted = share != null && share < minFraction;
      if (barelyStarted && !series) {
        continue;
      }
      double? fraction;
      Duration? remaining;
      if (!complete && !barelyStarted && duration > 0 && position > 0) {
        fraction = (position / duration).clamp(0.0, 1.0);
        remaining = Duration(milliseconds: duration - position);
      }
      out.add(
        ContinueItem(
          recent: entry,
          progress: fraction,
          remaining: remaining,
          upNext: complete && series,
          nextLabel: complete && series
              ? nextQueued(entry.upNext, entry.streamUrl)?.label
              : null,
        ),
      );
      if (out.length >= limit) {
        break;
      }
    }
    return out;
  }

  /// The episode after [currentUrl] in a history entry's queue, or null.
  static QueuedEpisode? nextQueued(
    List<QueuedEpisode> queue,
    String? currentUrl,
  ) {
    if (currentUrl == null) {
      return null;
    }
    final at = queue.indexWhere((entry) => entry.streamUrl == currentUrl);
    return at >= 0 && at + 1 < queue.length ? queue[at + 1] : null;
  }

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  /// Jellyfin keeps its own watched state. When something was finished on
  /// another device or in Jellyfin itself, record it here so it leaves
  /// Continue watching. Quietly does nothing without a connection.
  static Future<void> syncJellyfin(
    int profileId, {
    VideoPlaybackMemory? memory,
    int limit = 12,
  }) async {
    try {
      final account = await JellyfinAccountStore.instance().load(profileId);
      if (account == null) return;
      final history = await HomePreferences().liveTvRecentMedia(profileId);
      final mem = memory ?? VideoPlaybackMemory();
      final api = JellyfinApi.forAccount(account);
      var checked = 0;
      for (final entry in history) {
        if (checked >= limit) break;
        final url = entry.streamUrl;
        if (url == null || !isJellyfinSourceId(entry.sourceId)) continue;
        final itemId = jellyfinItemIdFromUrl(url);
        if (itemId == null) continue;
        checked++;
        try {
          final found = await api
              .item(account.userId, itemId)
              .timeout(const Duration(seconds: 6));
          if (found == null || !found.userData.played) continue;
          final local = await mem.loadProgress(url);
          if (local['complete'] != true) await mem.setWatched(url, true);
        } catch (_) {
          // Offline or the server is slow: keep what this device knows.
        }
      }
    } catch (_) {}
  }

  /// Reads history plus saved progress and builds the list.
  static Future<List<ContinueItem>> load(
    int profileId, {
    VideoPlaybackMemory? memory,
    int limit = 20,
    bool Function(LiveTvRecentMedia)? include,
  }) async {
    final history = await HomePreferences().liveTvRecentMedia(profileId);
    final mem = memory ?? VideoPlaybackMemory();
    final progress = <String, Map<String, dynamic>>{};
    for (final entry in history) {
      final url = entry.streamUrl;
      if (url == null || url.isEmpty || progress.containsKey(url)) {
        continue;
      }
      try {
        final record = await mem.loadProgress(url);
        if (record.isNotEmpty) {
          progress[url] = record;
        }
      } catch (_) {}
    }
    return build(history, progress, limit: limit, include: include);
  }
}
