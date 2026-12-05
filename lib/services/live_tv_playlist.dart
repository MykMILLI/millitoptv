import 'dart:async';
import 'dart:convert';
import 'dart:io' hide Platform, HttpClient, HttpClientRequest, HttpClientResponse;
import 'package:millitop_tv/services/io_compat.dart';
import 'package:flutter/foundation.dart' show compute;
import 'app_log.dart';
import 'live_tv_epg.dart';
import 'live_tv_source.dart';
import 'media_title_parser.dart';

class LiveTvChannel {
  final String title;
  final String streamUrl;
  final String? group;
  final String? logo;
  final String? tvgId;
  final String? streamId;
  final String? sourceId;
  final String? sourceName;
  const LiveTvChannel({
    required this.title,
    required this.streamUrl,
    this.group,
    this.logo,
    this.tvgId,
    this.streamId,
    this.sourceId,
    this.sourceName,
  });
}

class LiveTvPlaylist {
  final List<LiveTvChannel> channels;
  const LiveTvPlaylist(this.channels);

  static LiveTvPlaylist parse(String text) {
    final channels = <LiveTvChannel>[];
    final lines = const LineSplitter().convert(text);
    String? pendingTitle;
    Map<String, String>? pendingAttrs;
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith('#EXTINF:')) {
        final comma = line.indexOf(',');
        final metadata = comma < 0
            ? line.substring(8).trim()
            : line.substring(8, comma).trim();
        final title = comma < 0 ? '' : line.substring(comma + 1).trim();
        pendingTitle = title;
        pendingAttrs = _attributes(metadata);
        continue;
      }
      if (line.startsWith('#')) {
        continue;
      }
      final uri = Uri.tryParse(line);
      final absolute = uri?.isAbsolute == true;
      final allowedScheme =
          uri != null &&
          const {
            'http',
            'https',
            'rtsp',
            'rtmp',
            'udp',
            'rtp',
          }.contains(uri.scheme.toLowerCase());
      if (!absolute || !allowedScheme) {
        pendingTitle = null;
        pendingAttrs = null;
        continue;
      }
      final title = (pendingTitle?.trim().isNotEmpty ?? false)
          ? pendingTitle!.trim()
          : 'Channel ${channels.length + 1}';
      channels.add(
        LiveTvChannel(
          title: title,
          streamUrl: uri.toString(),
          group: pendingAttrs?['group-title'],
          logo: pendingAttrs?['tvg-logo'],
          tvgId: pendingAttrs?['tvg-id'],
          streamId: null,
        ),
      );
      pendingTitle = null;
      pendingAttrs = null;
    }
    if (channels.isEmpty) {
      throw const FormatException(
        'No playable channels were found in this playlist.',
      );
    }
    return LiveTvPlaylist(channels);
  }

  static Map<String, String> _attributes(String text) {
    final values = <String, String>{};
    final match = RegExp(r'([a-zA-Z0-9_-]+)\s*=\s*"([^"]*)"').allMatches(text);
    for (final entry in match) {
      values[entry.group(1)!.toLowerCase()] = entry.group(2)!.trim();
    }
    return values;
  }
}

class LiveTvMediaItem {
  final String id;
  final String title;
  final String streamUrl;
  final String? posterUrl;
  final String? description;
  final String? backdropUrl;
  final String? group;
  final bool series;
  final String? seriesId;
  final int? year;
  final List<String> genres;
  final DateTime? releaseDate;
  final DateTime? addedAt;
  const LiveTvMediaItem({
    required this.id,
    required this.title,
    required this.streamUrl,
    this.posterUrl,
    this.description,
    this.backdropUrl,
    this.group,
    this.series = false,
    this.seriesId,
    this.year,
    this.genres = const [],
    this.releaseDate,
    this.addedAt,
  });
}

class LiveTvSeriesEpisode {
  final String id;
  final String title;
  final String streamUrl;
  final int season;
  final int episode;
  final String? posterUrl;
  final String? description;
  const LiveTvSeriesEpisode({
    required this.id,
    required this.title,
    required this.streamUrl,
    required this.season,
    required this.episode,
    this.posterUrl,
    this.description,
  });
}

class LiveTvSeriesDetails {
  final String seriesId;
  final String title;
  final String? description;
  final String? posterUrl;
  final String? backdropUrl;
  final List<LiveTvSeriesEpisode> episodes;
  const LiveTvSeriesDetails({
    required this.seriesId,
    required this.title,
    this.description,
    this.posterUrl,
    this.backdropUrl,
    required this.episodes,
  });
}

class LiveTvMetadataDetails {
  final String? posterUrl;
  final String? backdropUrl;
  final String? overview;
  final int? year;
  final int? runtimeMinutes;
  final String? status;
  final String? ratingSystem;
  final String? contentRating;
  final List<String> advisories;
  final List<String> genres;
  final List<String> cast;
  final List<String> crew;
  final List<String> relatedTitles;
  final List<LiveTvPersonCredit> castCredits;
  final List<LiveTvPersonCredit> crewCredits;
  final List<LiveTvRelatedTitle> relatedItems;
  final List<LiveTvMediaExtraLink> extras;
  final String? trailerUrl;
  const LiveTvMetadataDetails({
    this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.year,
    this.runtimeMinutes,
    this.status,
    this.ratingSystem,
    this.contentRating,
    this.advisories = const [],
    this.genres = const [],
    this.cast = const [],
    this.crew = const [],
    this.relatedTitles = const [],
    this.castCredits = const [],
    this.crewCredits = const [],
    this.relatedItems = const [],
    this.extras = const [],
    this.trailerUrl,
  });
}

class LiveTvPersonCredit {
  final String name;
  final String? role;
  final String? photoUrl;
  const LiveTvPersonCredit({required this.name, this.role, this.photoUrl});
}

class LiveTvRelatedTitle {
  final String title;
  final int? year;
  final String? posterUrl;
  const LiveTvRelatedTitle({required this.title, this.year, this.posterUrl});
}

class LiveTvMediaExtraLink {
  final String label;
  final String url;
  const LiveTvMediaExtraLink({required this.label, required this.url});
}

class LiveTvTmdbSearchCandidate {
  final int mediaId;
  final bool series;
  final String title;
  final String? posterUrl;
  final String? backdropUrl;
  final String? overview;
  final int? year;
  final DateTime? releaseDate;
  const LiveTvTmdbSearchCandidate({
    required this.mediaId,
    required this.series,
    required this.title,
    this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.year,
    this.releaseDate,
  });
}

class _ParsedM3uEntry {
  final String title;
  final String streamUrl;
  final Map<String, String> attrs;
  const _ParsedM3uEntry({
    required this.title,
    required this.streamUrl,
    required this.attrs,
  });
}

class _XtreamParseArgs {
  const _XtreamParseArgs({
    required this.body,
    required this.base,
    required this.username,
    required this.password,
    required this.categories,
  });
  final String body;
  final String base;
  final String username;
  final String password;
  final Map<String, String> categories;
}

class _M3uParseArgs {
  const _M3uParseArgs({
    required this.bodies,
    required this.series,
    required this.enforceMediaTypeHeuristics,
  });
  final List<String> bodies;
  final bool series;
  final bool enforceMediaTypeHeuristics;
}

// Top-level entry points for compute().
List<LiveTvMediaItem> _xtreamVodFromBody(_XtreamParseArgs args) =>
    LiveTvPlaylistService._xtreamVodRows(args);
List<LiveTvMediaItem> _xtreamSeriesFromBody(_XtreamParseArgs args) =>
    LiveTvPlaylistService._xtreamSeriesRows(args);
List<LiveTvMediaItem> _m3uMediaFromBodies(_M3uParseArgs args) =>
    LiveTvPlaylistService._m3uMediaRows(args);

class LiveTvPlaylistService {
  static final Map<String, _TmdbSearchResult?> _tmdbCache = {};
  static final Map<String, Map<String, dynamic>?> _tmdbDetailCache = {};
  static final Map<String, Future<String?>> _xtreamHosts = {};
  const LiveTvPlaylistService();

  /// Xtream providers often answer their API on a different host from the one
  /// people type (e.g. "l7i.org" refuses with 403 while "cf.l7i.org" works, and
  /// the provider's own EPG link uses the working host). Returns [source] with
  /// the server that accepts these credentials: the typed one if it works,
  /// otherwise the EPG link's host, then the "cf." host. Checked once per
  /// session; the typed address is kept when nothing better answers.
  Future<LiveTvSource> resolveXtreamSource(LiveTvSource source) async {
    final typed = source.serverUrl?.trim() ?? '';
    final username = source.username?.trim() ?? '';
    final password = source.password?.trim() ?? '';
    if (!source.isXtream || typed.isEmpty || username.isEmpty) {
      return source;
    }
    final key = '$typed|$username';
    final working = await (_xtreamHosts[key] ??= _findXtreamHost(
      typed,
      source.epgUrl,
      username,
      password,
    ));
    if (working == null) {
      _xtreamHosts.remove(key); // try again next time (it may have been the network)
      return source;
    }
    if (working == typed) {
      return source;
    }
    return source.copyWith(serverUrl: working);
  }

  /// Hosts worth trying for an Xtream login, the typed one first.
  static List<String> xtreamHostCandidates(String typed, String? epgUrl) {
    final out = <String>[];
    void add(Uri? uri) {
      if (uri == null || !uri.hasAuthority) return;
      final value = uri
          .replace(path: uri.path.replaceAll(RegExp(r'/+$'), ''), query: null)
          .toString()
          .replaceAll(RegExp(r'\?$'), '');
      if (!out.contains(value)) out.add(value);
    }

    final base = Uri.tryParse(typed);
    add(base);
    final epg = Uri.tryParse(epgUrl?.trim() ?? '');
    if (base != null && epg != null && epg.hasAuthority) {
      add(base.replace(scheme: epg.scheme, host: epg.host, port: epg.hasPort ? epg.port : null));
    }
    if (base != null && base.host.isNotEmpty && !base.host.startsWith('cf.')) {
      add(base.replace(host: 'cf.${base.host}'));
    }
    return out;
  }

  Future<String?> _findXtreamHost(
    String typed,
    String? epgUrl,
    String username,
    String password,
  ) async {
    final client = HttpClient();
    try {
      for (final candidate in xtreamHostCandidates(typed, epgUrl)) {
        final base = Uri.parse(candidate);
        final uri = base.replace(
          path: '${base.path}/player_api.php',
          queryParameters: {'username': username, 'password': password},
        );
        try {
          final data = await _getJson(client, uri);
          final info = data is Map ? data['user_info'] : null;
          if (info is Map && '${info['auth']}' == '1') {
            if (candidate != typed) {
              AppLog.warn(
                LogCategory.catalog,
                'Xtream server refused the typed address; using the provider host that accepts the login.',
                details: {
                  'typedHost': Uri.tryParse(typed)?.host,
                  'workingHost': base.host,
                },
              );
            }
            return candidate;
          }
        } catch (_) {
          // Try the next host.
        }
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<LiveTvPlaylist> loadFromSource(LiveTvSource source) async {
    if (source.isM3u) {
      return loadFromUrl(source.m3uUrl ?? '');
    }
    if (source.isXtream) {
      return _loadFromXtream(source);
    }
    throw const FormatException('Unsupported Live TV source type.');
  }

  Future<LiveTvPlaylist> loadFromUrl(String playlistUrl) async {
    final target = Uri.parse(playlistUrl);
    if (!target.isAbsolute ||
        target.userInfo.isNotEmpty ||
        !const {'http', 'https'}.contains(target.scheme.toLowerCase())) {
      throw const FormatException(
        'Use an HTTP or HTTPS playlist URL without embedded credentials.',
      );
    }
    final client = HttpClient();
    try {
      final request = await client
          .getUrl(target)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'audio/x-mpegurl,*/*');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          'Playlist server returned HTTP ${response.statusCode}.',
        );
      }
      final body = await utf8.decoder.bind(response).join();
      return LiveTvPlaylist.parse(body);
    } on TimeoutException {
      throw StateError(
        'Playlist server timed out. Check network access and try again.',
      );
    } on SocketException {
      throw StateError(
        'Playlist server is unreachable. Check network access and try again.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<LiveTvPlaylist> _loadFromXtream(LiveTvSource source) async {
    source = await resolveXtreamSource(source);
    final server = Uri.parse(source.serverUrl!.trim());
    if (!server.isAbsolute ||
        server.userInfo.isNotEmpty ||
        !const {'http', 'https'}.contains(server.scheme.toLowerCase())) {
      throw const FormatException(
        'Xtream server must be an HTTP or HTTPS URL without embedded credentials.',
      );
    }
    final base = server.replace(
      path: server.path.replaceAll(RegExp(r'/+$'), ''),
    );
    final username = source.username!.trim();
    final password = source.password!.trim();
    final client = HttpClient();
    try {
      final categories = await _xtreamCategories(
        client: client,
        base: base,
        username: username,
        password: password,
      );
      final streamsUri = base.replace(
        path: '${base.path}/player_api.php',
        queryParameters: {
          'username': username,
          'password': password,
          'action': 'get_live_streams',
        },
      );
      final streamsRaw = await _getJson(client, streamsUri);
      if (streamsRaw is! List) {
        throw const FormatException('Xtream response is not a channel list.');
      }
      final channels = <LiveTvChannel>[];
      for (final row in streamsRaw) {
        if (row is! Map) {
          continue;
        }
        final data = Map<String, dynamic>.from(row);
        final id = data['stream_id']?.toString().trim() ?? '';
        final name = data['name']?.toString().trim() ?? '';
        if (id.isEmpty || name.isEmpty) {
          continue;
        }
        final ext =
            (data['container_extension']?.toString().trim().isNotEmpty ?? false)
            ? data['container_extension'].toString().trim()
            : 'ts';
        final streamUrl = base.replace(
          path: '${base.path}/live/$username/$password/$id.$ext',
          queryParameters: null,
        );
        final categoryId = data['category_id']?.toString().trim();
        final epgCandidates = <String>[
          data['epg_channel_id']?.toString().trim() ?? '',
          data['custom_sid']?.toString().trim() ?? '',
          data['tvg_id']?.toString().trim() ?? '',
          id,
          name,
        ].where((value) => value.isNotEmpty).toList();
        channels.add(
          LiveTvChannel(
            title: name,
            streamUrl: streamUrl.toString(),
            group: data['category_name']?.toString().trim().isNotEmpty == true
                ? data['category_name'].toString().trim()
                : (categoryId != null ? categories[categoryId] : null),
            logo: data['stream_icon']?.toString(),
            tvgId: epgCandidates.join('|'),
            streamId: id,
          ),
        );
      }
      if (channels.isEmpty) {
        throw const FormatException(
          'Xtream returned no playable live channels.',
        );
      }
      channels.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
      return LiveTvPlaylist(channels);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<LiveTvMediaItem>> loadMovies(LiveTvSource source) async {
    if (source.isXtream) {
      return _loadXtreamVod(source);
    }
    if (source.isM3u) {
      final hasDedicatedMoviesUrl =
          source.m3uMoviesUrl?.trim().isNotEmpty == true;
      return _loadM3uMedia(
        source,
        series: false,
        enforceMediaTypeHeuristics: !hasDedicatedMoviesUrl,
        playlistUrls: [
          if (hasDedicatedMoviesUrl)
            source.m3uMoviesUrl!.trim()
          else
            source.m3uUrl!.trim(),
        ],
      );
    }
    throw const FormatException('Unsupported source type for movies.');
  }

  Future<List<LiveTvProgram>> loadXtreamShortEpg(
    LiveTvSource source,
    String streamId,
  ) async {
    if (!source.isXtream) {
      return const [];
    }
    source = await resolveXtreamSource(source);
    final server = Uri.parse(source.serverUrl!.trim());
    final base = server.replace(
      path: server.path.replaceAll(RegExp(r'/+$'), ''),
    );
    final username = source.username!.trim();
    final password = source.password!.trim();
    final client = HttpClient();
    try {
      final uri = base.replace(
        path: '${base.path}/player_api.php',
        queryParameters: {
          'username': username,
          'password': password,
          'action': 'get_short_epg',
          'stream_id': streamId,
          'limit': '12',
        },
      );
      final raw = await _getJson(client, uri);
      if (raw is! Map) {
        return const [];
      }
      final data = Map<String, dynamic>.from(raw);
      final rows = data['epg_listings'];
      if (rows is! List) {
        return const [];
      }
      final values = <LiveTvProgram>[];
      for (final row in rows) {
        if (row is! Map) {
          continue;
        }
        final item = Map<String, dynamic>.from(row);
        final title = _decodeMaybeBase64(
          item['title']?.toString() ?? item['name']?.toString() ?? '',
        ).trim();
        // Prefer the Unix timestamps: the text dates are in the provider's
        // own time zone with no offset, which shifts "now" by hours.
        final start =
            _parseXtreamDate(item['start_timestamp']?.toString()) ??
            _parseXtreamDate(item['start']?.toString());
        final end =
            _parseXtreamDate(item['stop_timestamp']?.toString()) ??
            _parseXtreamDate(item['end_timestamp']?.toString()) ??
            _parseXtreamDate(item['end']?.toString()) ??
            _parseXtreamDate(item['stop']?.toString());
        if (title.isEmpty ||
            start == null ||
            end == null ||
            !end.isAfter(start)) {
          continue;
        }
        values.add(LiveTvProgram(title: title, start: start, end: end));
      }
      values.sort((a, b) => a.start.compareTo(b.start));
      return values;
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  Future<List<LiveTvMediaItem>> loadSeries(LiveTvSource source) async {
    if (source.isXtream) {
      return _loadXtreamSeries(source);
    }
    if (source.isM3u) {
      final hasDedicatedSeriesUrls = source.m3uSeriesUrls.isNotEmpty;
      final urls = hasDedicatedSeriesUrls
          ? source.m3uSeriesUrls
          : [source.m3uUrl!.trim()];
      return _loadM3uMedia(
        source,
        series: true,
        playlistUrls: urls,
        enforceMediaTypeHeuristics: !hasDedicatedSeriesUrls,
      );
    }
    throw const FormatException('Unsupported source type for series.');
  }

  Future<List<LiveTvMediaItem>> enrichM3uMetadata({
    required List<LiveTvMediaItem> items,
    required bool series,
    required String tmdbApiKey,
    int maxItems = 220,
  }) async {
    final key = tmdbApiKey.trim();
    if (key.isEmpty || items.isEmpty || maxItems <= 0) return items;
    bool missing(String? value) => value == null || value.trim().isEmpty;
    bool labelOnly(LiveTvMediaItem item) =>
        missing(item.description) ||
        normalizeLiveTvMetadataTitle(item.description!) ==
            normalizeLiveTvMetadataTitle(item.title);

    // Budget per distinct show/movie, not per episode. Apply one show's
    // successful result to every matching episode in the supplied list.
    final candidates = <String, List<int>>{};
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (!missing(item.posterUrl) &&
          !labelOnly(item) &&
          item.genres.isNotEmpty) {
        continue;
      }
      final query = _normalizeMediaLookupTitle(item.title);
      if (query.isEmpty) continue;
      if (!candidates.containsKey(query) && candidates.length >= maxItems) {
        continue;
      }
      candidates.putIfAbsent(query, () => []).add(i);
    }
    if (candidates.isEmpty) return items;
    List<LiveTvMediaItem>? updated;
    final client = HttpClient();
    try {
      for (final entry in candidates.entries) {
        final result = await _searchTmdb(
          client: client,
          apiKey: key,
          query: entry.key,
          series: series,
        );
        if (result == null) continue;
        final needsGenres = entry.value.any((i) => items[i].genres.isEmpty);
        final genres = needsGenres
            ? _genresFromTmdbPayload(
                await _loadTmdbDetailPayload(
                  client: client,
                  apiKey: key,
                  mediaId: result.mediaId,
                  series: series,
                ),
              )
            : const <String>[];
        updated ??= [...items];
        for (final index in entry.value) {
          final item = items[index];
          updated[index] = LiveTvMediaItem(
            id: item.id,
            title: item.title,
            streamUrl: item.streamUrl,
            posterUrl: missing(item.posterUrl)
                ? result.posterUrl
                : item.posterUrl,
            description: labelOnly(item) ? result.overview : item.description,
            backdropUrl: missing(item.backdropUrl)
                ? result.backdropUrl
                : item.backdropUrl,
            group: item.group,
            series: item.series,
            seriesId: item.seriesId,
            year: item.year ?? result.year,
            genres: item.genres.isEmpty ? genres : item.genres,
            releaseDate: item.releaseDate ?? result.releaseDate,
            addedAt: item.addedAt,
          );
        }
      }
    } finally {
      client.close(force: true);
    }
    return updated ?? items;
  }

  Future<LiveTvMetadataDetails?> loadTmdbMetadataDetails({
    required String title,
    required bool series,
    required String tmdbApiKey,
  }) async {
    final key = tmdbApiKey.trim();
    final query = _normalizeMediaLookupTitle(title);
    if (key.isEmpty || query.isEmpty) {
      return null;
    }
    final client = HttpClient();
    try {
      final result = await _searchTmdb(
        client: client,
        apiKey: key,
        query: query,
        series: series,
      );
      if (result == null) {
        return null;
      }
      return await _loadTmdbMetadataDetailsForId(
        client: client,
        apiKey: key,
        mediaId: result.mediaId,
        series: series,
        seed: result,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<LiveTvMetadataDetails?> loadTmdbMetadataDetailsById({
    required int mediaId,
    required bool series,
    required String tmdbApiKey,
  }) async {
    final key = tmdbApiKey.trim();
    if (key.isEmpty || mediaId <= 0) {
      return null;
    }
    final client = HttpClient();
    try {
      return await _loadTmdbMetadataDetailsForId(
        client: client,
        apiKey: key,
        mediaId: mediaId,
        series: series,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<List<LiveTvTmdbSearchCandidate>> searchTmdbTitles({
    required String query,
    required bool series,
    required String tmdbApiKey,
    int maxResults = 12,
  }) async {
    final key = tmdbApiKey.trim();
    final normalized = _normalizeMediaLookupTitle(query);
    if (key.isEmpty || normalized.isEmpty) {
      return const [];
    }
    final client = HttpClient();
    try {
      final results = await _searchTmdbMany(
        client: client,
        apiKey: key,
        query: normalized,
        series: series,
        maxResults: maxResults,
      );
      return [
        for (final result in results)
          LiveTvTmdbSearchCandidate(
            mediaId: result.mediaId,
            series: series,
            title: result.title,
            posterUrl: result.posterUrl,
            backdropUrl: result.backdropUrl,
            overview: result.overview,
            year: result.year,
            releaseDate: result.releaseDate,
          ),
      ];
    } finally {
      client.close(force: true);
    }
  }

  Future<LiveTvSeriesDetails?> loadSeriesDetails(
    LiveTvSource source,
    String seriesId,
    String fallbackTitle,
  ) async {
    if (!source.isXtream) {
      return null;
    }
    source = await resolveXtreamSource(source);
    final server = Uri.parse(source.serverUrl!.trim());
    final base = server.replace(
      path: server.path.replaceAll(RegExp(r'/+$'), ''),
    );
    final username = source.username!.trim();
    final password = source.password!.trim();
    final client = HttpClient();
    try {
      final uri = base.replace(
        path: '${base.path}/player_api.php',
        queryParameters: {
          'username': username,
          'password': password,
          'action': 'get_series_info',
          'series_id': seriesId,
        },
      );
      final raw = await _getJson(client, uri);
      if (raw is! Map) {
        return null;
      }
      final data = Map<String, dynamic>.from(raw);
      final episodes = data['episodes'];
      final info = data['info'] is Map
          ? Map<String, dynamic>.from(data['info'])
          : <String, dynamic>{};
      final cover = info['cover']?.toString();
      final description = info['plot']?.toString().trim().isNotEmpty == true
          ? info['plot'].toString().trim()
          : null;
      String? backdrop;
      final backdropRaw = info['backdrop_path'];
      if (backdropRaw is List && backdropRaw.isNotEmpty) {
        backdrop = backdropRaw.first?.toString();
      } else if (backdropRaw != null) {
        backdrop = backdropRaw.toString();
      }
      final title = info['name']?.toString().trim().isNotEmpty == true
          ? info['name'].toString().trim()
          : fallbackTitle;
      final values = <LiveTvSeriesEpisode>[];
      if (episodes is Map) {
        for (final seasonEntry in episodes.entries) {
          final season = int.tryParse(seasonEntry.key.toString()) ?? 0;
          final rows = seasonEntry.value;
          if (rows is! List) {
            continue;
          }
          for (final row in rows) {
            if (row is! Map) {
              continue;
            }
            final episodeData = Map<String, dynamic>.from(row);
            final id = episodeData['id']?.toString().trim() ?? '';
            final title = episodeData['title']?.toString().trim() ?? '';
            final episodeNum =
                int.tryParse(episodeData['episode_num']?.toString() ?? '') ?? 0;
            final ext =
                (episodeData['container_extension']
                        ?.toString()
                        .trim()
                        .isNotEmpty ??
                    false)
                ? episodeData['container_extension'].toString().trim()
                : 'mp4';
            if (id.isEmpty || title.isEmpty) {
              continue;
            }
            final streamUrl = base.replace(
              path: '${base.path}/series/$username/$password/$id.$ext',
              queryParameters: null,
            );
            final episodeInfo = episodeData['info'] is Map
                ? Map<String, dynamic>.from(episodeData['info'])
                : <String, dynamic>{};
            final episodePoster = episodeInfo['movie_image']?.toString();
            final episodeDescription =
                episodeInfo['plot']?.toString().trim().isNotEmpty == true
                ? episodeInfo['plot'].toString().trim()
                : null;
            values.add(
              LiveTvSeriesEpisode(
                id: id,
                title: title,
                streamUrl: streamUrl.toString(),
                season: season,
                episode: episodeNum,
                posterUrl: episodePoster ?? cover,
                description: episodeDescription,
              ),
            );
          }
        }
      }
      values.sort((a, b) {
        final bySeason = a.season.compareTo(b.season);
        if (bySeason != 0) {
          return bySeason;
        }
        return a.episode.compareTo(b.episode);
      });
      return LiveTvSeriesDetails(
        seriesId: seriesId,
        title: title,
        description: description,
        posterUrl: cover,
        backdropUrl: backdrop,
        episodes: values,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<List<LiveTvMediaItem>> _loadXtreamVod(LiveTvSource source) async {
    source = await resolveXtreamSource(source);
    final server = Uri.parse(source.serverUrl!.trim());
    final base = server.replace(
      path: server.path.replaceAll(RegExp(r'/+$'), ''),
    );
    final username = source.username!.trim();
    final password = source.password!.trim();
    final client = HttpClient();
    try {
      final categories = await _xtreamCategoriesByAction(
        client: client,
        base: base,
        username: username,
        password: password,
        action: 'get_vod_categories',
      );
      final uri = base.replace(
        path: '${base.path}/player_api.php',
        queryParameters: {
          'username': username,
          'password': password,
          'action': 'get_vod_streams',
        },
      );
      final body = await _getText(client, uri);
      // Large provider lists (tens of thousands of rows) are decoded and
      // mapped on a background isolate so the UI never freezes.
      return await compute(
        _xtreamVodFromBody,
        _XtreamParseArgs(
          body: body,
          base: base.toString(),
          username: username,
          password: password,
          categories: categories,
        ),
      );
    } finally {
      client.close(force: true);
    }
  }

  static List<LiveTvMediaItem> _xtreamVodRows(_XtreamParseArgs args) {
    final raw = _decodeJsonBody(args.body);
    if (raw is! List) {
      return const [];
    }
    final base = Uri.parse(args.base);
    final username = args.username;
    final password = args.password;
    final categories = args.categories;
    {
      final values = <LiveTvMediaItem>[];
      for (final row in raw) {
        if (row is! Map) {
          continue;
        }
        final data = Map<String, dynamic>.from(row);
        final id = data['stream_id']?.toString().trim() ?? '';
        final title = data['name']?.toString().trim() ?? '';
        if (id.isEmpty || title.isEmpty) {
          continue;
        }
        final ext =
            (data['container_extension']?.toString().trim().isNotEmpty ?? false)
            ? data['container_extension'].toString().trim()
            : 'mp4';
        final streamUrl = base.replace(
          path: '${base.path}/movie/$username/$password/$id.$ext',
          queryParameters: null,
        );
        final categoryId = data['category_id']?.toString().trim();
        values.add(
          LiveTvMediaItem(
            id: 'vod:$id',
            title: title,
            streamUrl: streamUrl.toString(),
            posterUrl: data['stream_icon']?.toString(),
            description: data['plot']?.toString(),
            group: categoryId == null ? null : categories[categoryId],
            addedAt: _xtreamAddedAt(data['added']),
          ),
        );
      }
      values.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
      return values;
    }
  }

  Future<List<LiveTvMediaItem>> _loadXtreamSeries(LiveTvSource source) async {
    source = await resolveXtreamSource(source);
    final server = Uri.parse(source.serverUrl!.trim());
    final base = server.replace(
      path: server.path.replaceAll(RegExp(r'/+$'), ''),
    );
    final username = source.username!.trim();
    final password = source.password!.trim();
    final client = HttpClient();
    try {
      final categories = await _xtreamCategoriesByAction(
        client: client,
        base: base,
        username: username,
        password: password,
        action: 'get_series_categories',
      );
      final uri = base.replace(
        path: '${base.path}/player_api.php',
        queryParameters: {
          'username': username,
          'password': password,
          'action': 'get_series',
        },
      );
      final body = await _getText(client, uri);
      return await compute(
        _xtreamSeriesFromBody,
        _XtreamParseArgs(
          body: body,
          base: base.toString(),
          username: username,
          password: password,
          categories: categories,
        ),
      );
    } finally {
      client.close(force: true);
    }
  }

  static List<LiveTvMediaItem> _xtreamSeriesRows(_XtreamParseArgs args) {
    final raw = _decodeJsonBody(args.body);
    if (raw is! List) {
      return const [];
    }
    final categories = args.categories;
    {
      final values = <LiveTvMediaItem>[];
      for (final row in raw) {
        if (row is! Map) {
          continue;
        }
        final data = Map<String, dynamic>.from(row);
        final id = data['series_id']?.toString().trim() ?? '';
        final title = data['name']?.toString().trim() ?? '';
        if (id.isEmpty || title.isEmpty) {
          continue;
        }
        final categoryId = data['category_id']?.toString().trim();
        values.add(
          LiveTvMediaItem(
            id: 'series:$id',
            title: title,
            streamUrl: '',
            posterUrl: data['cover']?.toString(),
            description: data['plot']?.toString(),
            backdropUrl: data['backdrop_path']?.toString(),
            group: categoryId == null ? null : categories[categoryId],
            series: true,
            seriesId: id,
            addedAt: _xtreamAddedAt(data['last_modified'] ?? data['added']),
          ),
        );
      }
      values.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
      return values;
    }
  }

  Future<List<LiveTvMediaItem>> _loadM3uMedia(
    LiveTvSource source, {
    required bool series,
    required List<String> playlistUrls,
    required bool enforceMediaTypeHeuristics,
  }) async {
    final bodies = await _downloadM3uBodies(playlistUrls);
    return compute(
      _m3uMediaFromBodies,
      _M3uParseArgs(
        bodies: bodies,
        series: series,
        enforceMediaTypeHeuristics: enforceMediaTypeHeuristics,
      ),
    );
  }

  static List<LiveTvMediaItem> _m3uMediaRows(_M3uParseArgs args) {
    final entries = _dedupeM3uEntries(args.bodies);
    final series = args.series;
    final enforceMediaTypeHeuristics = args.enforceMediaTypeHeuristics;
    final values = <LiveTvMediaItem>[];
    for (final entry in entries) {
      final group = (entry.attrs['group-title'] ?? '').toLowerCase();
      final matches = !enforceMediaTypeHeuristics
          ? true
          : series
          ? (group.contains('series') ||
                group.contains('tv show') ||
                group.contains('shows') ||
                group.contains('episode'))
          : (group.contains('movie') ||
                group.contains('vod') ||
                group.contains('film') ||
                group.contains('cinema'));
      if (!matches) {
        continue;
      }
      values.add(
        LiveTvMediaItem(
          id: 'm3u:${entry.title.toLowerCase()}',
          title: entry.title,
          streamUrl: entry.streamUrl,
          posterUrl: entry.attrs['tvg-logo'],
          description: entry.attrs['tvg-name'],
          group: entry.attrs['group-title'],
          series: series,
        ),
      );
    }
    values.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return values;
  }

  /// In-flight/recent M3U downloads keyed by URL. Movies and series usually
  /// come from the same playlist, so the second request reuses the first
  /// download instead of fetching a (often 50+ MB) file twice.
  static final Map<String, ({DateTime at, Future<String?> body})>
  _m3uDownloads = {};
  static const Duration _m3uReuseFor = Duration(minutes: 2);

  Future<List<String>> _downloadM3uBodies(List<String> urls) async {
    final now = DateTime.now();
    _m3uDownloads.removeWhere(
      (_, value) => now.difference(value.at) > _m3uReuseFor,
    );
    final bodies = await Future.wait([
      for (final raw in urls)
        if (raw.trim().isNotEmpty)
          (_m3uDownloads[raw.trim()] ??= (
            at: now,
            body: _downloadM3u(raw.trim()),
          )).body,
    ]);
    return bodies.whereType<String>().toList();
  }

  static Future<String?> _downloadM3u(String url) async {
    final client = HttpClient();
    final watch = Stopwatch()..start();
    try {
      final uri = Uri.parse(url);
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'audio/x-mpegurl,*/*');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        AppLog.warn(
          LogCategory.catalog,
          'M3U playlist returned HTTP ${response.statusCode}',
          details: {'url': url, 'status': response.statusCode},
        );
        _m3uDownloads.remove(url);
        return null;
      }
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(minutes: 3));
      AppLog.debug(
        LogCategory.catalog,
        'M3U playlist downloaded',
        details: {
          'url': url,
          'chars': body.length,
          'ms': watch.elapsedMilliseconds,
        },
      );
      return body;
    } catch (error, stack) {
      _m3uDownloads.remove(url);
      AppLog.error(
        LogCategory.catalog,
        'M3U playlist download failed',
        error: error,
        stackTrace: stack,
        details: {'url': url, 'ms': watch.elapsedMilliseconds},
      );
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  static List<_ParsedM3uEntry> _dedupeM3uEntries(List<String> bodies) {
    final values = <_ParsedM3uEntry>[];
    final seen = <String>{};
    for (final body in bodies) {
      for (final entry in _parseM3uEntries(body)) {
        final key = '${entry.title.toLowerCase()}|${entry.streamUrl}';
        if (seen.add(key)) {
          values.add(entry);
        }
      }
    }
    return values;
  }

  static List<_ParsedM3uEntry> _parseM3uEntries(String text) {
    final values = <_ParsedM3uEntry>[];
    final lines = const LineSplitter().convert(text);
    String? pendingTitle;
    Map<String, String>? pendingAttrs;
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith('#EXTINF:')) {
        final comma = line.indexOf(',');
        final metadata = comma < 0
            ? line.substring(8).trim()
            : line.substring(8, comma).trim();
        final title = comma < 0 ? '' : line.substring(comma + 1).trim();
        pendingTitle = title;
        pendingAttrs = LiveTvPlaylist._attributes(metadata);
        continue;
      }
      if (line.startsWith('#')) {
        continue;
      }
      final uri = Uri.tryParse(line);
      final absolute = uri?.isAbsolute == true;
      final allowedScheme =
          uri != null &&
          const {
            'http',
            'https',
            'rtsp',
            'rtmp',
            'udp',
            'rtp',
          }.contains(uri.scheme.toLowerCase());
      if (!absolute || !allowedScheme) {
        pendingTitle = null;
        pendingAttrs = null;
        continue;
      }
      values.add(
        _ParsedM3uEntry(
          title: (pendingTitle?.trim().isNotEmpty ?? false)
              ? pendingTitle!.trim()
              : 'Item ${values.length + 1}',
          streamUrl: uri.toString(),
          attrs: pendingAttrs ?? const {},
        ),
      );
      pendingTitle = null;
      pendingAttrs = null;
    }
    return values;
  }

  Future<Map<String, String>> _xtreamCategoriesByAction({
    required HttpClient client,
    required Uri base,
    required String username,
    required String password,
    required String action,
  }) async {
    final uri = base.replace(
      path: '${base.path}/player_api.php',
      queryParameters: {
        'username': username,
        'password': password,
        'action': action,
      },
    );
    try {
      final raw = await _getJson(client, uri);
      if (raw is! List) {
        return const {};
      }
      final map = <String, String>{};
      for (final item in raw) {
        if (item is! Map) {
          continue;
        }
        final data = Map<String, dynamic>.from(item);
        final id = data['category_id']?.toString().trim() ?? '';
        final name = data['category_name']?.toString().trim() ?? '';
        if (id.isNotEmpty && name.isNotEmpty) {
          map[id] = name;
        }
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, String>> _xtreamCategories({
    required HttpClient client,
    required Uri base,
    required String username,
    required String password,
  }) async {
    final uri = base.replace(
      path: '${base.path}/player_api.php',
      queryParameters: {
        'username': username,
        'password': password,
        'action': 'get_live_categories',
      },
    );
    try {
      final raw = await _getJson(client, uri);
      if (raw is! List) {
        return const {};
      }
      final map = <String, String>{};
      for (final item in raw) {
        if (item is! Map) {
          continue;
        }
        final data = Map<String, dynamic>.from(item);
        final id = data['category_id']?.toString().trim() ?? '';
        final name = data['category_name']?.toString().trim() ?? '';
        if (id.isNotEmpty && name.isNotEmpty) {
          map[id] = name;
        }
      }
      return map;
    } catch (_) {
      return const {};
    }
  }

  static dynamic _decodeJsonBody(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw const FormatException(
        'Source response was not valid JSON. Check the source endpoint.',
      );
    }
  }

  /// Downloads a JSON endpoint as text (decoded later, off the UI thread).
  Future<String> _getText(HttpClient client, Uri uri) async {
    final watch = Stopwatch()..start();
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json,*/*');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Source server returned HTTP ${response.statusCode}.');
      }
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(minutes: 3));
      AppLog.debug(
        LogCategory.catalog,
        'Source request finished',
        details: {
          'url': uri.toString(),
          'chars': body.length,
          'ms': watch.elapsedMilliseconds,
        },
      );
      return body;
    } on TimeoutException {
      throw StateError('Source server timed out. Check network and try again.');
    } on SocketException {
      throw StateError(
        'Source server is unreachable. Check network and try again.',
      );
    }
  }

  Future<dynamic> _getJson(HttpClient client, Uri uri) async {
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json,*/*');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Source server returned HTTP ${response.statusCode}.');
      }
      final body = await utf8.decoder.bind(response).join();
      return body.length > 256 * 1024
          ? await compute(_decodeJsonBody, body)
          : jsonDecode(body);
    } on TimeoutException {
      throw StateError('Source server timed out. Check network and try again.');
    } on SocketException {
      throw StateError(
        'Source server is unreachable. Check network and try again.',
      );
    } on FormatException {
      throw const FormatException(
        'Source response was not valid JSON. Check the source endpoint.',
      );
    }
  }

  DateTime? _parseXtreamDate(String? input) {
    final raw = (input ?? '').trim();
    if (raw.isEmpty) {
      return null;
    }
    final unix = int.tryParse(raw);
    if (unix != null) {
      return DateTime.fromMillisecondsSinceEpoch(unix * 1000, isUtc: true);
    }
    final normalized = raw.replaceFirst(' ', 'T');
    final parsed = DateTime.tryParse(normalized);
    if (parsed == null) {
      return null;
    }
    return parsed.isUtc ? parsed : parsed.toUtc();
  }

  String _decodeMaybeBase64(String value) {
    final raw = value.trim();
    if (raw.isEmpty) {
      return '';
    }
    try {
      final decoded = utf8.decode(base64.decode(raw));
      if (decoded.trim().isNotEmpty) {
        return decoded;
      }
    } catch (_) {}
    return raw;
  }

  Future<_TmdbSearchResult?> _searchTmdb({
    required HttpClient client,
    required String apiKey,
    required String query,
    required bool series,
  }) async {
    final cacheKey = '${series ? 'tv' : 'movie'}:$query';
    if (_tmdbCache.containsKey(cacheKey)) {
      return _tmdbCache[cacheKey];
    }
    final results = await _searchTmdbMany(
      client: client,
      apiKey: apiKey,
      query: query,
      series: series,
      maxResults: 1,
    );
    final first = results.isEmpty ? null : results.first;
    if (first != null) _tmdbCache[cacheKey] = first;
    return first;
  }

  Future<List<_TmdbSearchResult>> _searchTmdbMany({
    required HttpClient client,
    required String apiKey,
    required String query,
    required bool series,
    int maxResults = 12,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/search/${series ? 'tv' : 'movie'}',
      {
        'api_key': apiKey,
        'query': query,
        'include_adult': 'false',
        'language': 'en-US',
        'page': '1',
      },
    );
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        AppLog.warn(
          LogCategory.catalog,
          'TMDB search returned an HTTP error',
          details: {'status': response.statusCode, 'series': series},
        );
        return const [];
      }
      final payload = await utf8.decoder.bind(response).join();
      final decoded = jsonDecode(payload);
      if (decoded is! Map) {
        return const [];
      }
      final rawResults = decoded['results'];
      if (rawResults is! List || rawResults.isEmpty) {
        return const [];
      }
      final results = <_TmdbSearchResult>[];
      for (final rawItem in rawResults) {
        if (rawItem is! Map) {
          continue;
        }
        final item = Map<String, dynamic>.from(rawItem);
        final mediaId = item['id'];
        final parsedId = mediaId is int ? mediaId : int.tryParse('$mediaId');
        if (parsedId == null) {
          continue;
        }
        final title =
            (series
                ? item['name']?.toString().trim()
                : item['title']?.toString().trim()) ??
            '';
        if (title.isEmpty) {
          continue;
        }
        final posterPath = item['poster_path']?.toString().trim();
        final backdropPath = item['backdrop_path']?.toString().trim();
        final overview = item['overview']?.toString().trim();
        results.add(
          _TmdbSearchResult(
            mediaId: parsedId,
            title: title,
            posterUrl: (posterPath == null || posterPath.isEmpty)
                ? null
                : 'https://image.tmdb.org/t/p/w500$posterPath',
            backdropUrl: (backdropPath == null || backdropPath.isEmpty)
                ? null
                : 'https://image.tmdb.org/t/p/w780$backdropPath',
            overview: (overview == null || overview.isEmpty) ? null : overview,
            year: _extractTmdbYear(item, series),
            releaseDate: _extractTmdbReleaseDate(item, series),
          ),
        );
        if (results.length >= maxResults) {
          break;
        }
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<LiveTvMetadataDetails?> _loadTmdbMetadataDetailsForId({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
    _TmdbSearchResult? seed,
  }) async {
    final castCredits = await _loadTmdbCast(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    final crewCredits = await _loadTmdbCrew(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    final trailerUrl = await _loadTmdbTrailerUrl(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    final details = await _loadTmdbDetailPayload(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    if (details == null && seed == null) {
      return null;
    }
    final contentRating = await _loadTmdbContentRating(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    final related = await _loadTmdbRelatedTitles(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    final extras = await _loadTmdbExtras(
      client: client,
      apiKey: apiKey,
      mediaId: mediaId,
      series: series,
    );
    final advisories = _advisoriesForRating(contentRating);
    final runtime = _runtimeFromTmdbPayload(details, series);
    final genres = _genresFromTmdbPayload(details);
    final status = details?['status']?.toString().trim();
    final posterPath = details?['poster_path']?.toString().trim();
    final backdropPath = details?['backdrop_path']?.toString().trim();
    final overviewRaw = details?['overview']?.toString().trim();
    return LiveTvMetadataDetails(
      posterUrl: (posterPath == null || posterPath.isEmpty)
          ? seed?.posterUrl
          : 'https://image.tmdb.org/t/p/w500$posterPath',
      backdropUrl: (backdropPath == null || backdropPath.isEmpty)
          ? seed?.backdropUrl
          : 'https://image.tmdb.org/t/p/w780$backdropPath',
      overview: (overviewRaw == null || overviewRaw.isEmpty)
          ? seed?.overview
          : overviewRaw,
      year: details == null
          ? seed?.year
          : (_extractTmdbYear(details, series) ?? seed?.year),
      runtimeMinutes: runtime,
      status: status == null || status.isEmpty ? null : status,
      ratingSystem: contentRating == null ? null : (series ? 'TV' : 'MPA'),
      contentRating: contentRating,
      advisories: advisories,
      genres: genres,
      cast: castCredits.map((entry) => entry.name).toList(),
      crew: crewCredits.map((entry) => entry.name).toList(),
      relatedTitles: related.map((entry) => entry.title).toList(),
      castCredits: castCredits,
      crewCredits: crewCredits,
      relatedItems: related,
      extras: extras,
      trailerUrl: trailerUrl,
    );
  }

  String _normalizeMediaLookupTitle(String title) =>
      normalizeLiveTvMetadataTitle(title);

  Future<List<LiveTvPersonCredit>> _loadTmdbCast({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId/credits',
      {'api_key': apiKey, 'language': 'en-US'},
    );
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return const <LiveTvPersonCredit>[];
      }
      final body = await utf8.decoder.bind(response).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return const <LiveTvPersonCredit>[];
      }
      final rawCast = decoded['cast'];
      if (rawCast is! List) {
        return const <LiveTvPersonCredit>[];
      }
      return rawCast
          .whereType<Map>()
          .map((entry) {
            final name = entry['name']?.toString().trim() ?? '';
            if (name.isEmpty) {
              return null;
            }
            final role = entry['character']?.toString().trim();
            final profilePath = entry['profile_path']?.toString().trim();
            return LiveTvPersonCredit(
              name: name,
              role: role == null || role.isEmpty ? null : role,
              photoUrl: (profilePath == null || profilePath.isEmpty)
                  ? null
                  : 'https://image.tmdb.org/t/p/w185$profilePath',
            );
          })
          .whereType<LiveTvPersonCredit>()
          .take(10)
          .toList();
    } catch (_) {
      return const <LiveTvPersonCredit>[];
    }
  }

  Future<List<LiveTvPersonCredit>> _loadTmdbCrew({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId/credits',
      {'api_key': apiKey, 'language': 'en-US'},
    );
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return const <LiveTvPersonCredit>[];
      }
      final body = await utf8.decoder.bind(response).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return const <LiveTvPersonCredit>[];
      }
      final rawCrew = decoded['crew'];
      if (rawCrew is! List) {
        return const <LiveTvPersonCredit>[];
      }
      final wanted = {
        'director',
        'writer',
        'screenplay',
        'creator',
        'producer',
      };
      final values = <LiveTvPersonCredit>[];
      final seen = <String>{};
      for (final entry in rawCrew.whereType<Map>()) {
        final job = entry['job']?.toString().trim().toLowerCase() ?? '';
        final name = entry['name']?.toString().trim() ?? '';
        if (name.isEmpty) {
          continue;
        }
        if (wanted.contains(job)) {
          final key = '$name|$job';
          if (!seen.add(key)) {
            continue;
          }
          final profilePath = entry['profile_path']?.toString().trim();
          values.add(
            LiveTvPersonCredit(
              name: name,
              role: entry['job']?.toString().trim(),
              photoUrl: (profilePath == null || profilePath.isEmpty)
                  ? null
                  : 'https://image.tmdb.org/t/p/w185$profilePath',
            ),
          );
        }
      }
      return values.take(10).toList();
    } catch (_) {
      return const <LiveTvPersonCredit>[];
    }
  }

  Future<String?> _loadTmdbTrailerUrl({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId/videos',
      {'api_key': apiKey, 'language': 'en-US'},
    );
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final body = await utf8.decoder.bind(response).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return null;
      }
      final rawResults = decoded['results'];
      if (rawResults is! List) {
        return null;
      }
      for (final entry in rawResults.whereType<Map>()) {
        final site = entry['site']?.toString().trim().toLowerCase();
        final type = entry['type']?.toString().trim().toLowerCase();
        final key = entry['key']?.toString().trim();
        if (site == 'youtube' &&
            key != null &&
            key.isNotEmpty &&
            (type == 'trailer' || type == 'teaser')) {
          return 'https://www.youtube.com/watch?v=$key';
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _loadTmdbDetailPayload({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final cacheKey = '${series ? 'tv' : 'movie'}:$mediaId';
    if (_tmdbDetailCache.containsKey(cacheKey)) {
      return _tmdbDetailCache[cacheKey];
    }
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId',
      {'api_key': apiKey, 'language': 'en-US'},
    );
    try {
      final data = await _getJson(client, uri);
      if (data is! Map) {
        return null;
      }
      final payload = Map<String, dynamic>.from(data);
      _tmdbDetailCache[cacheKey] = payload;
      return payload;
    } catch (_) {
      // Do not cache a failed request as a permanent metadata miss.
      return null;
    }
  }

  Future<String?> _loadTmdbContentRating({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId/${series ? 'content_ratings' : 'release_dates'}',
      {'api_key': apiKey},
    );
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final body = await utf8.decoder.bind(response).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return null;
      }
      final raw = decoded['results'];
      if (raw is! List) {
        return null;
      }
      for (final entry in raw.whereType<Map>()) {
        final iso = entry['iso_3166_1']?.toString().trim().toUpperCase();
        if (iso != 'US') {
          continue;
        }
        if (series) {
          final rating = entry['rating']?.toString().trim();
          if (rating != null && rating.isNotEmpty) {
            return rating;
          }
        } else {
          final releaseDates = entry['release_dates'];
          if (releaseDates is! List) {
            continue;
          }
          for (final date in releaseDates.whereType<Map>()) {
            final cert = date['certification']?.toString().trim();
            if (cert != null && cert.isNotEmpty) {
              return cert;
            }
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<List<LiveTvRelatedTitle>> _loadTmdbRelatedTitles({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId/recommendations',
      {'api_key': apiKey, 'language': 'en-US', 'page': '1'},
    );
    try {
      final payload = await _getJson(client, uri);
      if (payload is! Map) {
        return const <LiveTvRelatedTitle>[];
      }
      final results = payload['results'];
      if (results is! List) {
        return const <LiveTvRelatedTitle>[];
      }
      return results
          .whereType<Map>()
          .map((entry) {
            final title = (entry['title'] ?? entry['name'] ?? '')
                .toString()
                .trim();
            if (title.isEmpty) {
              return null;
            }
            final posterPath = entry['poster_path']?.toString().trim();
            final releaseDate =
                entry['release_date']?.toString().trim().isNotEmpty == true
                ? entry['release_date'].toString()
                : entry['first_air_date']?.toString() ?? '';
            final year = int.tryParse(releaseDate.split('-').first);
            return LiveTvRelatedTitle(
              title: title,
              year: year,
              posterUrl: (posterPath == null || posterPath.isEmpty)
                  ? null
                  : 'https://image.tmdb.org/t/p/w342$posterPath',
            );
          })
          .whereType<LiveTvRelatedTitle>()
          .take(10)
          .toList();
    } catch (_) {
      return const <LiveTvRelatedTitle>[];
    }
  }

  Future<List<LiveTvMediaExtraLink>> _loadTmdbExtras({
    required HttpClient client,
    required String apiKey,
    required int mediaId,
    required bool series,
  }) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/${series ? 'tv' : 'movie'}/$mediaId/videos',
      {'api_key': apiKey, 'language': 'en-US'},
    );
    try {
      final payload = await _getJson(client, uri);
      if (payload is! Map) {
        return const [];
      }
      final results = payload['results'];
      if (results is! List) {
        return const [];
      }
      final extras = <LiveTvMediaExtraLink>[];
      for (final entry in results.whereType<Map>()) {
        final site = entry['site']?.toString().trim().toLowerCase();
        final key = entry['key']?.toString().trim();
        final type = entry['type']?.toString().trim();
        final name = entry['name']?.toString().trim();
        if (site != 'youtube' || key == null || key.isEmpty) {
          continue;
        }
        final label = [
          if (type != null && type.isNotEmpty) type,
          if (name != null && name.isNotEmpty) name,
        ].join(' · ');
        extras.add(
          LiveTvMediaExtraLink(
            label: label.isEmpty ? 'Extra' : label,
            url: 'https://www.youtube.com/watch?v=$key',
          ),
        );
      }
      return extras.take(8).toList();
    } catch (_) {
      return const [];
    }
  }

  int? _extractTmdbYear(Map<String, dynamic> item, bool series) {
    final primary = series
        ? item['first_air_date']?.toString()
        : item['release_date']?.toString();
    if (primary != null && primary.length >= 4) {
      final parsed = int.tryParse(primary.substring(0, 4));
      if (parsed != null) {
        return parsed;
      }
    }
    return null;
  }

  DateTime? _extractTmdbReleaseDate(Map<String, dynamic> item, bool series) {
    final primary = series
        ? item['first_air_date']?.toString()
        : item['release_date']?.toString();
    if (primary == null || primary.trim().isEmpty) {
      return null;
    }
    return DateTime.tryParse(primary.trim());
  }

  int? _runtimeFromTmdbPayload(Map<String, dynamic>? payload, bool series) {
    if (payload == null) {
      return null;
    }
    if (!series) {
      final runtime = int.tryParse(payload['runtime']?.toString() ?? '');
      if (runtime != null && runtime > 0) {
        return runtime;
      }
      return null;
    }
    final runtimes = payload['episode_run_time'];
    if (runtimes is List && runtimes.isNotEmpty) {
      final first = int.tryParse(runtimes.first.toString());
      if (first != null && first > 0) {
        return first;
      }
    }
    return null;
  }

  List<String> _genresFromTmdbPayload(Map<String, dynamic>? payload) {
    if (payload == null) {
      return const [];
    }
    final raw = payload['genres'];
    if (raw is! List) {
      return const [];
    }
    return raw
        .whereType<Map>()
        .map((entry) => entry['name']?.toString().trim() ?? '')
        .where((value) => value.isNotEmpty)
        .take(6)
        .toList();
  }

  static DateTime? _xtreamAddedAt(dynamic raw) {
    if (raw == null) {
      return null;
    }
    final epochSeconds = int.tryParse(raw.toString().trim());
    if (epochSeconds == null || epochSeconds <= 0) {
      return null;
    }
    return DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  }

  List<String> _advisoriesForRating(String? rating) {
    final value = (rating ?? '').toUpperCase();
    if (value.isEmpty) {
      return const [];
    }
    if (value.contains('R') ||
        value.contains('TV-MA') ||
        value.contains('NC-17')) {
      return const [
        'Mature themes',
        'Strong language or violence may be present',
      ];
    }
    if (value.contains('PG-13') || value.contains('TV-14')) {
      return const ['Parental guidance suggested for younger audiences'];
    }
    if (value.contains('PG') || value.contains('TV-PG')) {
      return const ['Some material may not be suitable for children'];
    }
    return const [];
  }
}

class _TmdbSearchResult {
  final int mediaId;
  final String title;
  final String? posterUrl;
  final String? backdropUrl;
  final String? overview;
  final int? year;
  final DateTime? releaseDate;
  const _TmdbSearchResult({
    required this.mediaId,
    required this.title,
    this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.year,
    this.releaseDate,
  });
}
