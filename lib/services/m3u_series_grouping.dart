import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'adult_content.dart';
import 'live_tv_playlist.dart';
import 'media_title_parser.dart';

class M3uSeriesGrouping {
  final List<LiveTvMediaItem> items;
  final Map<String, LiveTvSeriesDetails> details;
  final Map<String, String> legacyParents;
  const M3uSeriesGrouping(this.items, this.details, this.legacyParents);
}

M3uSeriesGrouping groupM3uSeries(String sourceId, List<LiveTvMediaItem> items) {
  final buckets = <String, List<(LiveTvMediaItem, M3uEpisodeLabel)>>{};
  // The id comes from the first spelling seen, so shows that were never
  // split keep the ids their favourites and history already use.
  final idKeys = <String, String>{};
  final output = <LiveTvMediaItem>[];
  for (final item in items) {
    final label = item.series && item.seriesId == null
        ? parseM3uEpisodeLabel(item.title)
        : null;
    if (label == null || item.streamUrl.trim().isEmpty) {
      output.add(item);
      continue;
    }
    List<String> parts(String title) => [
      sourceId,
      item.group ?? '',
      AdultContent.isAdult(item).toString(),
      title,
    ];
    final key = parts(showIdentity(label.showTitle)).join('\u0000');
    idKeys.putIfAbsent(
      key,
      () => parts(
        label.showTitle.toLowerCase().replaceAll(RegExp(r'\s+'), ' '),
      ).join('\u0000'),
    );
    buckets.putIfAbsent(key, () => []).add((item, label));
  }
  final details = <String, LiveTvSeriesDetails>{};
  final legacy = <String, String>{};
  for (final bucket in buckets.entries) {
    final rows = bucket.value;
    final id =
        'm3u-show:${sha256.convert(utf8.encode(idKeys[bucket.key] ?? bucket.key))}';
    final first = rows.first.$1;
    final label = rows.first.$2;
    String? firstValue(String? Function(LiveTvMediaItem) read) {
      for (final row in rows) {
        final value = read(row.$1)?.trim();
        if (value != null && value.isNotEmpty) return value;
      }
      return null;
    }

    final poster = firstValue((item) => item.posterUrl);
    final backdrop = firstValue((item) => item.backdropUrl);
    final synopsis = firstValue(
      (item) =>
          item.description == null ||
              normalizeLiveTvMetadataTitle(item.description!) ==
                  normalizeLiveTvMetadataTitle(item.title)
          ? null
          : item.description,
    );
    final episodes = <LiveTvSeriesEpisode>[];
    final seen = <String>{};
    for (final row in rows) {
      legacy[row.$1.id] = id;
      if (!seen.add('${row.$1.id}\u0000${row.$1.streamUrl}')) continue;
      episodes.add(
        LiveTvSeriesEpisode(
          id: row.$1.id,
          title: row.$2.episodeTitle,
          streamUrl: row.$1.streamUrl,
          season: row.$2.season,
          episode: row.$2.episode,
          posterUrl: row.$1.posterUrl ?? poster,
          description: row.$1.description == row.$1.title
              ? null
              : row.$1.description,
        ),
      );
    }
    episodes.sort((a, b) {
      final season = a.season.compareTo(b.season);
      if (season != 0) return season;
      final episode = a.episode.compareTo(b.episode);
      if (episode != 0) return episode;
      return a.streamUrl.compareTo(b.streamUrl);
    });
    final yearMatch = RegExp(
      r'\(((?:19|20)\d{2})\)',
    ).firstMatch(label.showTitle);
    details[id] = LiveTvSeriesDetails(
      seriesId: id,
      title: label.showTitle,
      episodes: episodes,
      posterUrl: poster,
      backdropUrl: backdrop,
      description: synopsis,
    );
    output.add(
      LiveTvMediaItem(
        id: id,
        title: label.showTitle,
        streamUrl: episodes.first.streamUrl,
        posterUrl: poster,
        backdropUrl: backdrop,
        description: synopsis,
        group: AdultContent.isAdult(first)
            ? 'Adult content • ${first.group ?? ''}'
            : first.group,
        series: true,
        seriesId: id,
        year: first.year ?? int.tryParse(yearMatch?.group(1) ?? ''),
        genres: first.genres,
        releaseDate: first.releaseDate,
        addedAt: first.addedAt,
      ),
    );
  }
  output.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  return M3uSeriesGrouping(output, details, legacy);
}
