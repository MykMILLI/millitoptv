import 'dart:math';

import '../../services/adult_content.dart';
import '../../services/device_connection.dart';
import '../../services/home_preferences.dart';
import '../../services/jellyfin_client.dart';
import '../../services/live_tv_playlist.dart';
import '../../services/m3u_series_grouping.dart';
import '../../services/live_tv_source.dart';
import '../../services/media_catalog_cache.dart';
import 'ai_models.dart';
import 'ai_service.dart';

String? mavaeTitleQuery(String input) {
  final text = input.trim();
  final patterns = [
    RegExp(
      r'^is\s+(?:the\s+)?(?:movie|film|show|series)?\s*(.+?)\s+(?:in\s+my\s+catalog|in\s+my\s+library|available(?:\s+to\s+(?:watch|stream))?)[?.!]*$',
      caseSensitive: false,
    ),
    RegExp(
      r'^(?:do i have|can i watch|where can i watch)\s+(.+?)(?:\s+in\s+my\s+(?:catalog|library))?[?.!]*$',
      caseSensitive: false,
    ),
    RegExp(
      r'^(?:find|search for|look for)\s+(.+?)[?.!]*$',
      caseSensitive: false,
    ),
    RegExp(
      r'''^(?:i\s+gave\s+you\s+a\s+title\s*(?:it(?:'s|s|\s+is))?|the\s+title\s+is)\s+(.+?)[?.!]*$''',
      caseSensitive: false,
    ),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(text);
    if (match == null) continue;
    final title = _cleanQuery(match.group(1)!);
    if (title.length >= 2 && title.length <= 200) return title;
  }
  return null;
}

String mavaeNormalizeTitle(String text) => _mavaeCanonicalFractionTitle(text)
    .toLowerCase()
    .replaceAll('&', ' and ')
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool mavaeMatchesTitle(String title, String query) {
  final score = _matchScore(title, query);
  return score >= 70;
}

/// Words people add to a channel name that providers often leave out
/// ("food network" is listed as "US: FOOD HD").
const _channelFiller = {
  'the', 'network', 'networks', 'channel', 'channels', 'tv', 'hd', 'fhd',
  'uhd', '4k', 'sd', 'east', 'west', 'us', 'usa', 'live', 'station',
};

/// How well a channel name fits what someone typed (0 = no match). Accepts
/// bare names ("food network"), run-together provider names
/// ("FOODNETWORK"), and names without the generic words.
int mavaeChannelScore(String channelTitle, String query) {
  final strict = _matchScore(channelTitle, query);
  if (strict >= 70) return strict;
  final t = mavaeNormalizeTitle(channelTitle);
  final q = mavaeNormalizeTitle(_cleanQuery(query));
  if (t.isEmpty || q.isEmpty) return 0;
  final titleTokens = t.split(' ').toSet();
  final allQuery = q.split(' ').where((w) => w.isNotEmpty).toList();
  var core = allQuery.where((w) => !_channelFiller.contains(w)).toList();
  if (core.isEmpty) core = allQuery;
  final compactTitle = t.replaceAll(' ', '');
  // "FOODNETWORK" / "FoodNetworkHD": the whole name run together.
  final compactQuery = allQuery.join();
  if (compactQuery.length >= 5 && compactTitle.contains(compactQuery)) return 75;
  // Distinguishing words all present ("food" in "US: FOOD HD").
  if (core.every(titleTokens.contains)) {
    return core.join().length >= 3 ? 70 : 0;
  }
  final compactCore = core.join();
  if (compactCore.length >= 5 && compactTitle.contains(compactCore)) return 65;
  return 0;
}

bool mavaeMatchesChannel(String channelTitle, String query) =>
    mavaeChannelScore(channelTitle, query) >= 65;

enum CatalogIntentType { explicitAvailability, catalogSearch, ambiguous, none }

class CatalogIntent {
  const CatalogIntent({
    required this.type,
    this.query = '',
    this.mediaType = 'all',
  });

  final CatalogIntentType type;
  final String query;
  final String mediaType;
}

CatalogIntent mavaeCatalogIntent(String input) {
  final text = input.trim();
  if (text.isEmpty) {
    return const CatalogIntent(type: CatalogIntentType.none);
  }
  final lowered = text.toLowerCase();
  final mediaType = lowered.contains(RegExp(r'\b(series|show|shows)\b'))
      ? 'series'
      : lowered.contains(RegExp(r'\b(movie|movies|film|films)\b'))
      ? 'movie'
      : 'all';

  final titleAvailability = mavaeTitleQuery(text);
  if (titleAvailability != null) {
    const ambiguousQuery = {
      'it',
      'that',
      'this',
      'those',
      'something',
      'anything',
      'movie',
      'movies',
      'show',
      'shows',
      'series',
    };
    if (ambiguousQuery.contains(mavaeNormalizeTitle(titleAvailability))) {
      return const CatalogIntent(type: CatalogIntentType.ambiguous);
    }
    return CatalogIntent(
      type: CatalogIntentType.explicitAvailability,
      query: titleAvailability,
      mediaType: mediaType,
    );
  }

  final catalogish =
      lowered.contains('catalog') ||
      lowered.contains('library') ||
      lowered.contains('do i have') ||
      lowered.contains('are there any') ||
      lowered.contains('what do i have');
  if (!catalogish) {
    return const CatalogIntent(type: CatalogIntentType.none);
  }

  final anyMatch = RegExp(
    r'^(?:are there any|show me|find|search for|look for)\s+(.+?)(?:\s+in\s+my\s+(?:catalog|library))?[?.!]*$',
    caseSensitive: false,
  ).firstMatch(text);
  final haveMatch = RegExp(
    r'^(?:what\s+)?(?:do i have|which)\s+(.+?)(?:\s+in\s+my\s+(?:catalog|library))?[?.!]*$',
    caseSensitive: false,
  ).firstMatch(text);
  final raw = anyMatch?.group(1) ?? haveMatch?.group(1) ?? '';
  final query = _cleanQuery(raw);
  if (query.isEmpty) {
    return const CatalogIntent(type: CatalogIntentType.ambiguous);
  }
  final ambiguousQuery = {
    'it',
    'that',
    'this',
    'those',
    'something',
    'anything',
    'movie',
    'movies',
    'show',
    'shows',
    'series',
  };
  if (ambiguousQuery.contains(mavaeNormalizeTitle(query))) {
    return const CatalogIntent(type: CatalogIntentType.ambiguous);
  }
  return CatalogIntent(
    type: CatalogIntentType.catalogSearch,
    query: query,
    mediaType: mediaType,
  );
}

/// A catalog title plus the details used for moods and recommendations.
class CatalogPick {
  const CatalogPick({
    required this.match,
    required this.category,
    this.addedAt,
  });

  final AiMediaMatch match;

  /// The provider's category, e.g. "EN | Comedy Movies".
  final String category;
  final DateTime? addedAt;
}

class _CatalogCandidate {
  const _CatalogCandidate({
    required this.match,
    required this.score,
    required this.exact,
  });

  final AiMediaMatch match;
  final int score;
  final bool exact;
}

class _CatalogContext {
  const _CatalogContext({
    required this.horrorLikely,
    required this.recentTitles,
  });

  final bool horrorLikely;
  final List<String> recentTitles;
}

class MavaeCatalogService implements AiService {
  MavaeCatalogService({
    required this.profileId,
    required this.fallback,
    MediaCatalogCache? cache,
    Future<List<LiveTvSource>> Function(int profileId)? sourcesLoader,
    String Function()? connectionKeyProvider,
  }) : cache = cache ?? MediaCatalogCache(),
       _sourcesLoader = sourcesLoader ?? HomePreferences().liveTvSources,
       _connectionKeyProvider =
           connectionKeyProvider ??
           (() => DeviceConnection.instance.connectionKey);

  final int profileId;
  final AiService fallback;
  final MediaCatalogCache cache;
  final Future<List<LiveTvSource>> Function(int profileId) _sourcesLoader;
  final String Function() _connectionKeyProvider;

  Future<List<LiveTvSource>> _sources() async {
    final configured = await _sourcesLoader(profileId);
    final account = await JellyfinAccountStore.instance().load(profileId);
    return [
      ...configured,
      ...?account?.sources,
    ].where((source) => !AdultContent.isAdultLabel(source.name)).toList();
  }

  Future<bool> stillListed(AiMediaMatch match) async {
    final sources = await _sources();
    for (final source in sources) {
      if (source.id != match.sourceId) continue;
      final entry = await cache.source(profileId, source);
      if (entry == null) return false;
      final items = match.mediaType == 'series'
          ? (source.isM3u
                ? groupM3uSeries(source.id, entry.series).items
                : entry.series)
          : entry.movies;
      return items.any(
        (item) => item.id == match.mediaId && !AdultContent.isAdult(item),
      );
    }
    return false;
  }

  @override
  Future<AiReply> reply(AiRequest request) async {
    if (request.profileId != profileId.toString()) {
      throw StateError('Profile changed.');
    }
    final intent = mavaeCatalogIntent(request.messages.last.text);
    switch (intent.type) {
      case CatalogIntentType.explicitAvailability:
      case CatalogIntentType.catalogSearch:
        return search(
          intent.query,
          mediaType: intent.mediaType,
          messages: request.messages,
          allowAssumptionPreamble: true,
        );
      case CatalogIntentType.ambiguous:
        return const AiReply(
          text:
              'I can search your catalog, but I need a specific title or franchise first.',
        );
      case CatalogIntentType.none:
        return fallback.reply(request);
    }
  }

  Future<AiReply> search(
    String query, {
    String mediaType = 'all',
    List<AiMessage> messages = const [],
    bool allowAssumptionPreamble = false,
    bool keyword = false,
    int limit = 12,
  }) async {
    final cleanedQuery = _cleanQuery(query);
    if (cleanedQuery.isEmpty) {
      return const AiReply(
        text:
            'Please share a specific title, franchise, or character to search.',
      );
    }
    final context = _conversationContext(messages);
    final preamble = _assumptionPreamble(
      cleanedQuery,
      mediaType,
      context,
      allowAssumptionPreamble: allowAssumptionPreamble,
    );
    final probes = _queryCandidates(cleanedQuery, mediaType, context);
    final connection = _connectionKeyProvider();
    final sources = await _sources();
    final checked = <String>{};
    final missing = <String>{};
    final candidates = <_CatalogCandidate>[];

    for (final source in sources) {
      try {
        final entry = await cache.source(profileId, source);
        if (entry == null) {
          missing.add(source.name);
          continue;
        }
        checked.add(source.name);
        final list = <AiMediaMatch>[
          ..._matchesFromItems(
            source: source,
            items: entry.movies,
            mediaTypeFilter: mediaType,
            cachedAt: entry.savedAt,
          ),
          ..._matchesFromItems(
            source: source,
            items: entry.series,
            mediaTypeFilter: mediaType,
            cachedAt: entry.savedAt,
          ),
        ];
        for (final match in list) {
          final score = probes.fold<int>(
            0,
            (best, probe) => _max(
              best,
              keyword
                  ? mediaSearchScore(match.title, probe)
                  : _matchScore(match.title, probe),
            ),
          );
          if (score < 55) {
            continue;
          }
          final exact = probes.any(
            (probe) =>
                mavaeNormalizeTitle(match.title) == mavaeNormalizeTitle(probe),
          );
          candidates.add(
            _CatalogCandidate(match: match, score: score, exact: exact),
          );
        }
      } catch (_) {
        missing.add(source.name);
      }
    }

    final managed = await cache.managedCatalog(profileId, connection);
    if (managed != null) {
      checked.add('Dashboard managed libraries');
      for (final candidate in _matchesFromManagedCatalog(
        managed.response,
        probes: probes,
        mediaTypeFilter: mediaType,
        keyword: keyword,
      )) {
        candidates.add(candidate);
      }
    } else {
      missing.add('Dashboard managed libraries');
    }

    if (_connectionKeyProvider() != connection) {
      throw StateError('Device connection changed.');
    }

    final unique = _dedupeCandidates(candidates);
    unique.sort((a, b) {
      if (a.exact != b.exact) return a.exact ? -1 : 1;
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byYear = (b.match.year ?? -1).compareTo(a.match.year ?? -1);
      if (byYear != 0) return byYear;
      return a.match.title.toLowerCase().compareTo(b.match.title.toLowerCase());
    });
    final top = unique
        .take(limit)
        .map((entry) => entry.match)
        .toList(growable: false);
    final checkedAny = checked.isNotEmpty;

    String summary;
    if (top.isNotEmpty) {
      summary =
          'Found ${top.length} catalog match(es) for "$cleanedQuery". Results below are from your accessible cached catalogs.';
    } else if (checkedAny) {
      summary =
          'I checked your accessible cached catalogs and did not find a match for "$cleanedQuery".';
    } else {
      summary =
          'I could not search your catalog yet because no readable catalog cache is available for this profile.';
    }

    final details = [
      if (checked.isNotEmpty) 'Checked: ${checked.join(', ')}.',
      if (missing.isNotEmpty)
        'Not currently searchable: ${missing.join(', ')}. Open Movies & Series and let sources finish loading, then retry.',
      if (top.isNotEmpty)
        'Matches: ${top.map((item) => '${item.title}${item.year == null ? '' : ' (${item.year})'} [${item.mediaType}]').join('; ')}.',
    ].join('\n\n');

    return AiReply(
      text: [
        if (preamble != null) preamble,
        summary,
        if (details.isNotEmpty) details,
      ].join('\n\n'),
      media: top,
    );
  }

  /// Every cached movie and series this profile can see, with the extra
  /// details used for moods and recommendations.
  Future<List<CatalogPick>> allTitles() async {
    final picks = <CatalogPick>[];
    for (final source in await _sources()) {
      final entry = await cache.source(profileId, source);
      if (entry == null) continue;
      for (final series in [false, true]) {
        final raw = series ? entry.series : entry.movies;
        final items = source.isM3u && series
            ? groupM3uSeries(source.id, raw).items
            : raw;
        for (final item in items) {
          if (AdultContent.isAdult(item)) continue;
          picks.add(
            CatalogPick(
              match: AiMediaMatch(
                sourceId: source.id,
                sourceName: source.name,
                mediaId: item.id,
                title: item.title,
                mediaType: series || item.series ? 'series' : 'movie',
                cachedAt: entry.savedAt,
                year: item.year,
                posterUrl: item.posterUrl,
                overview: item.description,
                genres: item.genres,
              ),
              category: item.group ?? '',
              addedAt: item.addedAt,
            ),
          );
        }
      }
    }
    return picks;
  }

  /// Titles that fit a mood ("comedy", "horror", ...), newest additions and
  /// titles with artwork first, lightly shuffled so asking again gives
  /// something different.
  Future<List<AiMediaMatch>> pickForMood(
    List<String> moodWords, {
    String mediaType = 'all',
    Set<String> exclude = const {},
    int limit = 8,
    Random? random,
  }) async {
    final rng = random ?? Random();
    final now = DateTime.now();
    final scored = <(CatalogPick, double)>[];
    for (final pick in await allTitles()) {
      final match = pick.match;
      if (mediaType != 'all' && match.mediaType != mediaType) continue;
      if (exclude.contains(match.title.toLowerCase())) continue;
      final tags = '${match.genres.join(' ')} ${pick.category}'.toLowerCase();
      final about = (match.overview ?? '').toLowerCase();
      var score = 0.0;
      for (final word in moodWords) {
        if (_hasWord(tags, word)) score += 3;
        if (_hasWord(about, word)) score += 1;
      }
      if (score == 0) continue;
      score += _freshness(pick.addedAt, now);
      if ((match.posterUrl ?? '').isNotEmpty) score += 0.5;
      scored.add((pick, score + rng.nextDouble() * 1.5));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    return [for (final item in scored.take(limit)) item.$1.match];
  }

  /// "Picked for you": titles sharing genres/categories with what this
  /// profile watched and searched for, favouring new arrivals (the VOD
  /// catalog changes constantly) and skipping what was already watched.
  Future<List<AiMediaMatch>> recommend({
    required List<String> watchedTitles,
    List<String> searches = const [],
    int limit = 10,
    Random? random,
  }) async {
    final rng = random ?? Random();
    final now = DateTime.now();
    final all = await allTitles();
    final watched = watchedTitles.map((t) => t.toLowerCase()).toSet();
    final taste = <String, double>{};
    void learn(CatalogPick pick, double weight) {
      for (final genre in pick.match.genres) {
        final key = genre.trim().toLowerCase();
        if (key.isNotEmpty) taste[key] = (taste[key] ?? 0) + weight;
      }
      final category = pick.category.trim().toLowerCase();
      if (category.isNotEmpty) {
        taste[category] = (taste[category] ?? 0) + weight * 0.6;
      }
    }

    for (final pick in all) {
      final title = pick.match.title.toLowerCase();
      if (watched.contains(title)) learn(pick, 2);
      for (final search in searches) {
        if (mavaeMatchesTitle(pick.match.title, search)) learn(pick, 1);
      }
    }
    final scored = <(CatalogPick, double)>[];
    for (final pick in all) {
      if (watched.contains(pick.match.title.toLowerCase())) continue;
      var score = 0.0;
      for (final genre in pick.match.genres) {
        score += taste[genre.trim().toLowerCase()] ?? 0;
      }
      score += (taste[pick.category.trim().toLowerCase()] ?? 0) * 0.5;
      if (taste.isEmpty) score = 1; // no history yet: newest titles
      if (score <= 0) continue;
      score += _freshness(pick.addedAt, now) * 2;
      if ((pick.match.posterUrl ?? '').isNotEmpty) score += 0.5;
      scored.add((pick, score + rng.nextDouble()));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final seen = <String>{};
    final picks = <AiMediaMatch>[];
    for (final item in scored) {
      if (seen.add(item.$1.match.title.toLowerCase())) picks.add(item.$1.match);
      if (picks.length >= limit) break;
    }
    return picks;
  }

  static bool _hasWord(String text, String word) => RegExp(
    '(^|[^a-z])${RegExp.escape(word)}',
  ).hasMatch(text);

  static double _freshness(DateTime? addedAt, DateTime now) {
    if (addedAt == null) return 0;
    final days = now.difference(addedAt).inDays;
    if (days <= 7) return 2;
    if (days <= 30) return 1;
    return 0;
  }

  Iterable<AiMediaMatch> _matchesFromItems({
    required LiveTvSource source,
    required List<LiveTvMediaItem> items,
    required String mediaTypeFilter,
    required DateTime cachedAt,
  }) sync* {
    final searchable = source.isM3u && items.any((item) => item.series)
        ? groupM3uSeries(source.id, items).items
        : items;
    for (final item in searchable) {
      if (AdultContent.isAdult(item)) {
        continue;
      }
      final isSeries = item.series == true;
      if (mediaTypeFilter == 'movie' && isSeries) {
        continue;
      }
      if (mediaTypeFilter == 'series' && !isSeries) {
        continue;
      }
      yield AiMediaMatch(
        sourceId: source.id,
        sourceName: source.name,
        mediaId: item.id,
        title: item.title,
        mediaType: isSeries ? 'series' : 'movie',
        cachedAt: cachedAt,
        year: item.year,
        posterUrl: item.posterUrl,
        overview: item.description,
        genres: item.genres,
      );
    }
  }

  Iterable<_CatalogCandidate> _matchesFromManagedCatalog(
    Map<String, dynamic> response, {
    required List<String> probes,
    required String mediaTypeFilter,
    bool keyword = false,
  }) sync* {
    final libraries = response['libraries'];
    if (libraries is! List) {
      return;
    }
    final cachedAt = DateTime.now();
    for (final rawLibrary in libraries) {
      if (rawLibrary is! Map) {
        continue;
      }
      final library = Map<String, dynamic>.from(rawLibrary);
      final libraryId = library['id']?.toString().trim() ?? '';
      final libraryName = library['name']?.toString().trim() ?? '';
      if (libraryId.isEmpty || libraryName.isEmpty) {
        continue;
      }
      final sourceId = 'managed:$libraryId';
      if (mediaTypeFilter != 'series') {
        final items = library['items'];
        if (items is List) {
          for (final rawItem in items) {
            if (rawItem is! Map) {
              continue;
            }
            final item = Map<String, dynamic>.from(rawItem);
            final kind =
                item['mediaKind']?.toString().trim().toLowerCase() ?? '';
            if (kind == 'series') {
              continue;
            }
            final itemId = item['id']?.toString().trim() ?? '';
            final title = item['title']?.toString().trim() ?? '';
            if (itemId.isEmpty || title.isEmpty) {
              continue;
            }
            final score = probes.fold<int>(
              0,
              (best, probe) => _max(
                best,
                keyword
                    ? mediaSearchScore(title, probe)
                    : _matchScore(title, probe),
              ),
            );
            if (score < 55) {
              continue;
            }
            final exact = probes.any(
              (probe) =>
                  mavaeNormalizeTitle(title) == mavaeNormalizeTitle(probe),
            );
            yield _CatalogCandidate(
              score: score,
              exact: exact,
              match: AiMediaMatch(
                sourceId: sourceId,
                sourceName: libraryName,
                mediaId: '$sourceId:movie:$itemId',
                title: title,
                mediaType: 'movie',
                cachedAt: cachedAt,
                posterUrl: item['posterUrl']?.toString(),
                overview: item['overview']?.toString(),
              ),
            );
          }
        }
      }
      if (mediaTypeFilter == 'movie') {
        continue;
      }
      final series = library['series'];
      if (series is! List) {
        continue;
      }
      for (final rawSeries in series) {
        if (rawSeries is! Map) {
          continue;
        }
        final seriesMap = Map<String, dynamic>.from(rawSeries);
        final title = seriesMap['title']?.toString().trim() ?? '';
        if (title.isEmpty) {
          continue;
        }
        final score = probes.fold<int>(
          0,
          (best, probe) => _max(
            best,
            keyword
                ? mediaSearchScore(title, probe)
                : _matchScore(title, probe),
          ),
        );
        if (score < 55) {
          continue;
        }
        final exact = probes.any(
          (probe) => mavaeNormalizeTitle(title) == mavaeNormalizeTitle(probe),
        );
        final seriesId = '$sourceId:series:${_seriesSlug(title)}';
        yield _CatalogCandidate(
          score: score,
          exact: exact,
          match: AiMediaMatch(
            sourceId: sourceId,
            sourceName: libraryName,
            mediaId: seriesId,
            title: title,
            mediaType: 'series',
            cachedAt: cachedAt,
          ),
        );
      }
    }
  }

  List<_CatalogCandidate> _dedupeCandidates(List<_CatalogCandidate> values) {
    final byKey = <String, _CatalogCandidate>{};
    for (final item in values) {
      final key =
          '${item.match.sourceId}|${item.match.mediaType}|${item.match.mediaId}';
      final current = byKey[key];
      if (current == null || item.score > current.score) {
        byKey[key] = item;
      }
    }
    return byKey.values.toList(growable: false);
  }
}

_CatalogContext _conversationContext(List<AiMessage> messages) {
  final recent = messages.length > 6
      ? messages.sublist(messages.length - 6)
      : messages;
  final joined = recent.map((message) => message.text).join(' ').toLowerCase();
  final horrorLikely =
      joined.contains('halloween') ||
      joined.contains('horror') ||
      joined.contains('slasher') ||
      joined.contains('friday the 13th');
  final titles = <String>[];
  for (final message in recent) {
    if (message.role != AiRole.assistant || message.media.isEmpty) {
      continue;
    }
    for (final item in message.media) {
      if (titles.length >= 12) {
        break;
      }
      titles.add(item.title);
    }
  }
  return _CatalogContext(horrorLikely: horrorLikely, recentTitles: titles);
}

List<String> _queryCandidates(
  String query,
  String mediaType,
  _CatalogContext context,
) {
  final base = _cleanQuery(query);
  final expanded = <String>{
    base,
    base.replaceAll('&', 'and'),
    base.replaceAll(' and ', ' & '),
    base
        .replaceAll(
          RegExp(
            r'\b(the|movie|movies|film|films|show|shows|series)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim(),
  }..removeWhere((value) => value.isEmpty);

  final normalized = mavaeNormalizeTitle(base);
  if ((mediaType == 'movie' || mediaType == 'all') &&
      normalized.contains('jason') &&
      (context.horrorLikely || normalized.contains('movie'))) {
    expanded.addAll([
      'jason voorhees',
      'friday the 13th',
      'friday 13th',
      'camp crystal lake',
    ]);
  }

  for (final title in context.recentTitles) {
    if (expanded.length >= 12) {
      break;
    }
    final recent = _cleanQuery(title);
    if (recent.isNotEmpty && mavaeNormalizeTitle(base).contains('that')) {
      expanded.add(recent);
    }
  }
  return expanded.take(12).toList(growable: false);
}

String? _assumptionPreamble(
  String query,
  String mediaType,
  _CatalogContext context, {
  required bool allowAssumptionPreamble,
}) {
  if (!allowAssumptionPreamble) {
    return null;
  }
  final normalized = mavaeNormalizeTitle(query);
  if ((mediaType == 'movie' || mediaType == 'all') &&
      normalized.contains('jason') &&
      context.horrorLikely) {
    return 'Assuming you mean Jason Voorhees, I searched for Friday the 13th related titles in your catalog.';
  }
  return null;
}

String _cleanQuery(String value) {
  var cleaned = _normalizeFractions(
    value,
  ).replaceAll(RegExp(r'[?.!]+$'), '').trim();

  cleaned = cleaned.replaceFirst(
    RegExp(
      r'\s+(?:in|from)\s+(?:my|the)\s+(?:library|catalog|collection)\s*$',
      caseSensitive: false,
    ),
    '',
  );

  return cleaned
      .replaceAll(RegExp(r'''^["']|["']$'''), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String _normalizeFractions(String value) {
  return value
      .replaceAll(RegExp(r'\b1\s*/\s*2\b', caseSensitive: false), 'half')
      .replaceAll(RegExp(r'\bone\s+half\b', caseSensitive: false), 'half')
      .replaceAll(RegExp(r'\b1\/2\b', caseSensitive: false), 'half');
}

int _matchScore(String title, String query) {
  final t = mavaeNormalizeTitle(title);
  final q = mavaeNormalizeTitle(_cleanQuery(query));
  if (t.isEmpty || q.isEmpty) return 0;
  if (t == q) return 100;

  const ignored = {
    'the',
    'a',
    'an',
    'and',
    'of',
    'in',
    'my',
    'library',
    'catalog',
    'collection',
    'movie',
    'movies',
    'film',
    'films',
    'show',
    'shows',
    'series',
  };

  final queryTokens = q
      .split(' ')
      .where((token) => token.isNotEmpty && !ignored.contains(token))
      .toSet();

  if (queryTokens.isEmpty) return 0;

  // Match whole words, not fragments such as "it" inside "with".
  if (' $t '.contains(' $q ')) return 90;

  final titleTokens = t.split(' ').where((token) => token.isNotEmpty).toSet();

  // All distinguishing query words must be present. Common words and
  // partial overlap must never turn an unrelated title into a match.
  if (queryTokens.every(titleTokens.contains)) return 80;

  return 0;
}

/// The one title matcher behind keyword search, used by Home search and by
/// Movies & Series so they always agree. Whole-word matches score highest;
/// typing the start of each word ("key pee") and a fragment of a title also
/// match, so what you can find never depends on where you searched from.
int mediaSearchScore(String title, String query) {
  final strict = _matchScore(title, query);
  if (strict > 0) return strict;
  final t = mavaeNormalizeTitle(title);
  final q = mavaeNormalizeTitle(_cleanQuery(query));
  if (t.isEmpty || q.isEmpty) return 0;
  final queryWords = q.split(' ').where((word) => word.isNotEmpty).toList();
  if (queryWords.isEmpty) return 0;
  final titleWords = t.split(' ').where((word) => word.isNotEmpty).toList();
  if (queryWords.every(
    (word) => titleWords.any((candidate) => candidate.startsWith(word)),
  )) {
    return 70;
  }
  if (q.length >= 3 && t.contains(q)) return 60;
  return 0;
}

String _seriesSlug(String text) {
  final cleaned = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  return cleaned.isEmpty ? 'series' : cleaned;
}

int _max(int a, int b) => a > b ? a : b;

// Canonicalize equivalent fraction spellings without weakening title matching.
String _mavaeCanonicalFractionTitle(String text) {
  final fractions = text
      .replaceAll('\u00bd', ' half ')
      .replaceAll(RegExp(r'\b1\s*[/\u2044]\s*2\b'), ' half ');
  return _normalizeFractions(
    fractions,
  ).replaceAll(RegExp(r'\b(?:a|one)\s+half\b', caseSensitive: false), 'half');
}
