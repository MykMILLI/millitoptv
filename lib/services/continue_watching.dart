import 'home_preferences.dart';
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
  const ContinueItem({
    required this.recent,
    this.progress,
    this.remaining,
    this.upNext = false,
  });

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
      leftText = 'Next episode';
    }
    return [if (base.isNotEmpty) base, if (leftText != null) leftText].join(' · ');
  }
}

class ContinueWatching {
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
    final sorted = [...history]
      ..sort((a, b) => b.watchedAtUtc.compareTo(a.watchedAtUtc));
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
      final complete =
          record?['complete'] == true ||
          (duration > 0 && position >= duration - 8000);
      if (complete && !series) {
        continue;
      }
      double? fraction;
      Duration? remaining;
      if (!complete && duration > 0 && position > 0) {
        fraction = (position / duration).clamp(0.0, 1.0);
        remaining = Duration(milliseconds: duration - position);
      }
      out.add(
        ContinueItem(
          recent: entry,
          progress: fraction,
          remaining: remaining,
          upNext: complete && series,
        ),
      );
      if (out.length >= limit) {
        break;
      }
    }
    return out;
  }

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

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
