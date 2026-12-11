/// What to search subtitle providers for, worked out from the names IPTV
/// providers give videos ("EN - The Body (2026) (US)" with "S1E1 · …").
class SubtitleQuery {
  const SubtitleQuery({
    required this.title,
    this.season = 0,
    this.episode = 0,
    this.year = 0,
  });

  final String title;
  final int season;
  final int episode;
  final int year;

  bool get isEpisode => season > 0 || episode > 0;

  static final _episodeTag = RegExp(
    r'\b[Ss](\d{1,2})\s*[Ee](\d{1,3})\b|\b(\d{1,2})x(\d{2,3})\b',
  );
  static final _year = RegExp(r'[\(\[]((?:19|20)\d{2})[\)\]]');
  static final _languagePrefix = RegExp(r'^[A-Za-z]{2,3}\s*[-:|]\s+(?=\S)');
  static final _noise = RegExp(
    r'\b(4K|UHD|FHD|HD|MULTI[- ]?SUBS?|HEVC|x26[45]|H\.?26[45]|1080p|720p|2160p|WEB[- ]?DL|BluRay)\b',
    caseSensitive: false,
  );

  /// [title] and [subtitle] are the two lines the player shows.
  factory SubtitleQuery.fromMedia(String title, String subtitle) {
    final tag =
        _episodeTag.firstMatch(title) ?? _episodeTag.firstMatch(subtitle);
    var season = 0;
    var episode = 0;
    if (tag != null) {
      season = int.parse(tag.group(1) ?? tag.group(3)!);
      episode = int.parse(tag.group(2) ?? tag.group(4)!);
    }
    final yearMatch = _year.firstMatch(title) ?? _year.firstMatch(subtitle);

    var name = title;
    final inTitle = _episodeTag.firstMatch(name);
    if (inTitle != null) {
      name = name.substring(0, inTitle.start);
    }
    name = name
        .replaceFirst(_languagePrefix, '')
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
        .replaceAll(_noise, ' ')
        .replaceAll(RegExp(r'[\s\-–:|]+$'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    return SubtitleQuery(
      title: name.isEmpty ? title.trim() : name,
      season: season,
      episode: episode,
      year: yearMatch == null ? 0 : int.parse(yearMatch.group(1)!),
    );
  }
}

/// One subtitle offered by a provider.
class OnlineSubtitle {
  const OnlineSubtitle({
    required this.provider,
    required this.id,
    required this.title,
    required this.language,
    this.release = '',
    this.hearingImpaired = false,
    this.forced = false,
    this.downloads = 0,
  });

  final String provider;
  final String id;
  final String title;
  final String language;
  final String release;
  final bool hearingImpaired;
  final bool forced;
  final int downloads;

  factory OnlineSubtitle.fromJson(Map<String, dynamic> json) => OnlineSubtitle(
    provider: json['provider']?.toString() ?? '',
    id: json['id']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    language: json['language']?.toString() ?? '',
    release: json['release']?.toString() ?? '',
    hearingImpaired: json['hearingImpaired'] == true,
    forced: json['forced'] == true,
    downloads: (json['downloads'] as num?)?.toInt() ?? 0,
  );

  String get providerLabel =>
      provider == 'subdl' ? 'SubDL' : 'OpenSubtitles';

  /// The one to load without asking: the viewer's language, full dialogue
  /// (not forced-only), plain over hearing-impaired unless [preferSdh],
  /// then the most downloaded. Null when nothing is in that language.
  static OnlineSubtitle? best(
    Iterable<OnlineSubtitle> results, {
    required String language,
    bool preferSdh = false,
  }) {
    final wanted = language.trim().toLowerCase();
    final inLanguage = results
        .where(
          (item) =>
              !item.forced &&
              (wanted.isEmpty ||
                  item.language.toLowerCase().startsWith(wanted)),
        )
        .toList();
    if (inLanguage.isEmpty) return null;
    final matching = inLanguage
        .where((item) => item.hearingImpaired == preferSdh)
        .toList();
    final pool = matching.isEmpty ? inLanguage : matching;
    pool.sort((a, b) => b.downloads.compareTo(a.downloads));
    return pool.first;
  }
}
