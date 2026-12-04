import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'music_service.dart';

/// Every playlist Mavae makes starts with this, on the server and in the app.
const mavaeCuratedPrefix = 'Curated by Mavae';

bool isMavaeCurated(String playlistName) =>
    playlistName.trim().startsWith(mavaeCuratedPrefix);

/// The title part of a curated playlist's name ("Morning Coffee").
String mavaeCuratedTitle(String playlistName) {
  final name = playlistName.trim();
  if (!isMavaeCurated(name)) return name;
  final rest = name.substring(mavaeCuratedPrefix.length).trim();
  return rest.replaceFirst(RegExp(r'^[·:\-–—]\s*'), '').trim().isEmpty
      ? name
      : rest.replaceFirst(RegExp(r'^[·:\-–—]\s*'), '').trim();
}

enum CurationTheme {
  blend,
  morning,
  focus,
  energy,
  windDown,
  rediscover,
  deepCuts,
  freshFinds,
  heavyRotation,
  artist,
  genre,
}

class CurationRequest {
  const CurationRequest({
    this.theme = CurationTheme.blend,
    this.seedArtist,
    this.seedGenre,
    this.length = 40,
  });

  final CurationTheme theme;
  final String? seedArtist;
  final String? seedGenre;
  final int length;
}

class CuratedPlaylist {
  const CuratedPlaylist({
    required this.id,
    required this.name,
    required this.title,
    required this.blurb,
    required this.theme,
    required this.createdAtUtc,
    required this.tracks,
    required this.onServer,
  });

  final String id;
  final String name;
  final String title;
  final String blurb;
  final CurationTheme theme;
  final DateTime createdAtUtc;
  final List<MusicTrack> tracks;
  final bool onServer;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'title': title,
    'blurb': blurb,
    'theme': theme.name,
    'createdAtUtc': createdAtUtc.toIso8601String(),
    'onServer': onServer,
    'tracks': [for (final t in tracks) t.toJson()],
  };

  static CuratedPlaylist? fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final name = json['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    final raw = json['tracks'];
    return CuratedPlaylist(
      id: id,
      name: name,
      title: json['title']?.toString() ?? mavaeCuratedTitle(name),
      blurb: json['blurb']?.toString() ?? '',
      theme: CurationTheme.values.firstWhere(
        (t) => t.name == json['theme'],
        orElse: () => CurationTheme.blend,
      ),
      createdAtUtc:
          DateTime.tryParse(json['createdAtUtc']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      onServer: json['onServer'] == true,
      tracks: [
        if (raw is List)
          for (final entry in raw)
            if (entry is Map) ?_tryTrack(Map<String, dynamic>.from(entry)),
      ],
    );
  }

  static MusicTrack? _tryTrack(Map<String, dynamic> json) {
    try {
      return MusicTrack.fromJson(json);
    } catch (_) {
      return null;
    }
  }
}

/// What a listener's Navidrome history says about their taste.
class TasteProfile {
  TasteProfile(this.songs, {DateTime? now})
    : now = (now ?? DateTime.now()).toUtc() {
    for (final song in songs) {
      final weight = songWeight(song);
      if (weight <= 0) continue;
      final artist = _key(song.track.artist);
      artistWeight[artist] = (artistWeight[artist] ?? 0) + weight;
      artistNames.putIfAbsent(artist, () => song.track.artist);
      final genre = song.track.genre?.trim();
      if (genre != null && genre.isNotEmpty) {
        final key = _key(genre);
        genreWeight[key] = (genreWeight[key] ?? 0) + weight;
        genreNames.putIfAbsent(key, () => genre);
      }
      final year = song.track.year;
      if (year != null && year > 1900) {
        final decade = year ~/ 10 * 10;
        decadeWeight[decade] = (decadeWeight[decade] ?? 0) + weight;
      }
    }
  }

  final List<MusicSongStats> songs;
  final DateTime now;
  final artistWeight = <String, double>{};
  final artistNames = <String, String>{};
  final genreWeight = <String, double>{};
  final genreNames = <String, String>{};
  final decadeWeight = <int, double>{};

  int get playedSongs => songs.where((s) => s.playCount > 0).length;

  /// Enough listening to curate from habits rather than guesses.
  bool get hasHistory => playedSongs >= 25;

  /// How much the listener loves a song: plays (with diminishing returns),
  /// stars, ratings, and a nudge for what they're into right now.
  double songWeight(MusicSongStats song) {
    var weight = math.log(1 + song.playCount) * 1.2;
    if (song.starred) weight += 1.6;
    if (song.rating > 0) weight += (song.rating - 2.5) * 0.5;
    final last = song.lastPlayedUtc;
    if (last != null && now.difference(last).inDays <= 30) weight += 0.7;
    return weight;
  }

  List<String> topArtists([int count = 25]) {
    final sorted = artistWeight.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in sorted.take(count)) e.key];
  }

  List<String> topGenres([int count = 8]) {
    final sorted = genreWeight.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in sorted.take(count)) e.key];
  }
}

String _key(String value) => value.trim().toLowerCase();

const _calmWords = [
  'jazz',
  'soul',
  'r&b',
  'rnb',
  'acoustic',
  'folk',
  'ambient',
  'classical',
  'lo-fi',
  'lofi',
  'chill',
  'soft',
  'singer',
  'gospel',
  'blues',
  'bossa',
  'downtempo',
  'smooth',
  'easy',
  'instrumental',
  'piano',
  'quiet storm',
];
const _energyWords = [
  'hip hop',
  'hip-hop',
  'rap',
  'rock',
  'dance',
  'electronic',
  'edm',
  'house',
  'pop',
  'funk',
  'metal',
  'punk',
  'reggaeton',
  'latin',
  'afrobeat',
  'trap',
  'disco',
  'dancehall',
  'drum',
  'techno',
  'go-go',
  'grime',
];
const _focusWords = [
  'instrumental',
  'ambient',
  'classical',
  'jazz',
  'lo-fi',
  'lofi',
  'soundtrack',
  'score',
  'piano',
  'post-rock',
  'downtempo',
  'chill',
];

bool _genreHas(MusicTrack track, List<String> words) {
  final genre = track.genre?.toLowerCase() ?? '';
  return genre.isNotEmpty && words.any(genre.contains);
}

/// Mavae's music curation: thirty years of crate-digging and sequencing
/// instincts turned into rules.
///
/// * Familiar first: open with a song the listener loves.
/// * Mostly what they love, with old favorites they've drifted from, album
///   tracks from artists they already play, and a few new finds that fit.
/// * Never the same artist within four songs, at most three per artist.
/// * A smooth flow: neighbours share genre or era; no more than two
///   unfamiliar songs in a row.
/// * Land the ending on another favorite.
class MavaeMusicCurator {
  static const _titles = <CurationTheme, List<String>>{
    CurationTheme.blend: ["Mavae's Mix", 'Handpicked', 'The Blend'],
    CurationTheme.morning: [
      'Morning Coffee',
      'First Light',
      'Sunrise Sessions',
    ],
    CurationTheme.focus: ['Deep Focus', 'Heads Down', 'Quiet Hours'],
    CurationTheme.energy: ['Turn It Up', 'Full Volume', 'Get Moving'],
    CurationTheme.windDown: ['Evening Wind-Down', 'Low Light', 'After Hours'],
    CurationTheme.rediscover: [
      'Rediscovered',
      'Back in Rotation',
      'Old Friends',
    ],
    CurationTheme.deepCuts: ['Deep Cuts', 'Beneath the Hits', 'Album Sides'],
    CurationTheme.freshFinds: ['Fresh Finds', 'New to You', 'Uncharted'],
    CurationTheme.heavyRotation: [
      'Heavy Rotation',
      'Your Anthems',
      'On Repeat',
    ],
  };

  /// Whether [lowered] asks Mavae to make a playlist (not play an existing one).
  static bool isCurationRequest(String lowered) {
    final text = lowered.trim();
    if (RegExp(r'\b(curate|curated|curating)\b').hasMatch(text)) return true;
    if (RegExp(r'\badd\b.*\bto\b.*\bplaylist\b').hasMatch(text)) return false;
    return RegExp(
      r"\b(make|build|create|put together|whip up|craft|surprise me with|give me|need|want|new)\b[^.?!]*\b(playlist|mix|mixtape)\b",
    ).hasMatch(text);
  }

  /// Reads the theme and seeds from a request like "make me a chill mix" or
  /// "a playlist like Prince".
  static CurationRequest parseRequest(
    String text, {
    Iterable<String> knownArtists = const [],
    Iterable<String> knownGenres = const [],
    DateTime? now,
  }) {
    final lower = text.toLowerCase();
    bool has(String pattern) => RegExp(pattern).hasMatch(lower);
    for (final artist in knownArtists) {
      final key = _key(artist);
      if (key.length >= 3 && lower.contains(key)) {
        return CurationRequest(theme: CurationTheme.artist, seedArtist: artist);
      }
    }
    if (has(
      r"rediscover|throwback|forgot|old favou?rites|haven't heard in|nostalg|in a while",
    )) {
      return const CurationRequest(theme: CurationTheme.rediscover);
    }
    if (has(r'deep cuts?|b-sides?|album tracks?')) {
      return const CurationRequest(theme: CurationTheme.deepCuts);
    }
    if (has(r'morning|wake up|breakfast|coffee|sunrise')) {
      return const CurationRequest(theme: CurationTheme.morning);
    }
    if (has(
      r'workout|gym|\brun\b|running|energy|hype|party|pump|upbeat|dance|cleaning',
    )) {
      return const CurationRequest(theme: CurationTheme.energy);
    }
    if (has(r'focus|study|studying|concentrat|reading|homework|working')) {
      return const CurationRequest(theme: CurationTheme.focus);
    }
    if (has(
      r'relax|chill|wind down|wind-down|evening|tonight|night|sleep|calm|mellow|dinner|slow',
    )) {
      return const CurationRequest(theme: CurationTheme.windDown);
    }
    if (has(r'favou?rites|best of|heavy rotation|on repeat|anthems')) {
      return const CurationRequest(theme: CurationTheme.heavyRotation);
    }
    if (has(r'\bnew\b|discover|fresh|surprise|never heard')) {
      return const CurationRequest(theme: CurationTheme.freshFinds);
    }
    for (final genre in knownGenres) {
      final key = _key(genre);
      if (key.length >= 3 && lower.contains(key)) {
        return CurationRequest(theme: CurationTheme.genre, seedGenre: genre);
      }
    }
    return CurationRequest(theme: themeForTime(now ?? DateTime.now()));
  }

  /// The mood that suits this time of day when nothing was asked for.
  static CurationTheme themeForTime(DateTime now) {
    final hour = now.hour;
    final weekend =
        now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;
    if (hour >= 5 && hour < 11) return CurationTheme.morning;
    if (hour >= 11 && hour < 16) {
      return weekend ? CurationTheme.energy : CurationTheme.focus;
    }
    if (hour >= 16 && hour < 19) return CurationTheme.blend;
    return CurationTheme.windDown;
  }

  static String titleFor(CurationRequest request, math.Random random) {
    switch (request.theme) {
      case CurationTheme.artist:
        return 'Around ${request.seedArtist ?? 'a Favorite'}';
      case CurationTheme.genre:
        return '${request.seedGenre ?? 'Genre'} Selections';
      default:
        final options = _titles[request.theme] ?? _titles[CurationTheme.blend]!;
        return options[random.nextInt(options.length)];
    }
  }

  /// Picks and orders the songs. [library] is everything the server has (for
  /// album tracks and new finds); [extra] adds songs such as new arrivals.
  static List<MusicTrack> curate({
    required TasteProfile taste,
    required List<MusicTrack> library,
    required CurationRequest request,
    List<MusicTrack> extra = const [],
    math.Random? random,
  }) {
    final rng = random ?? math.Random();
    final stats = {for (final s in taste.songs) s.track.id: s};
    final seedArtist = _key(request.seedArtist ?? '');
    final seedArtistGenres = {
      for (final s in taste.songs)
        if (_key(s.track.artist) == seedArtist && s.track.genre != null)
          _key(s.track.genre!),
    };
    final all = <String, MusicTrack>{
      for (final t in library) t.id: t,
      for (final t in extra) t.id: t,
      for (final s in taste.songs) s.track.id: s.track,
    };
    bool mood(MusicTrack t) => switch (request.theme) {
      CurationTheme.windDown => _genreHas(t, _calmWords),
      CurationTheme.focus => _genreHas(t, _focusWords),
      CurationTheme.energy => _genreHas(t, _energyWords),
      CurationTheme.morning =>
        _genreHas(t, _calmWords) ||
            _genreHas(t, const ['pop', 'soul', 'funk', 'reggae', 'gospel']),
      CurationTheme.artist =>
        _key(t.artist) == seedArtist ||
            seedArtistGenres.contains(_key(t.genre ?? '')),
      CurationTheme.genre => _key(
        t.genre ?? '',
      ).contains(_key(request.seedGenre ?? '~')),
      _ => true,
    };
    final topArtists = taste.topArtists().toSet();
    final topGenres = taste.topGenres().toSet();
    final recentCut = taste.now.subtract(const Duration(days: 90));
    bool familiar(MusicTrack t) {
      final s = stats[t.id];
      return s != null && (s.playCount > 0 || s.starred || s.rating >= 4);
    }

    final favorites = <MusicTrack>[];
    final rediscover = <MusicTrack>[];
    final deep = <MusicTrack>[];
    final fresh = <MusicTrack>[];
    for (final track in all.values) {
      if (!mood(track)) continue;
      final s = stats[track.id];
      if (s != null && s.rating == 1) continue; // they told us: no.
      if (familiar(track)) {
        final last = s!.lastPlayedUtc;
        if (s.playCount >= 2 && last != null && last.isBefore(recentCut)) {
          rediscover.add(track);
        } else {
          favorites.add(track);
        }
      } else if (topArtists.contains(_key(track.artist))) {
        deep.add(track);
      } else if (topGenres.contains(_key(track.genre ?? '')) ||
          topGenres.isEmpty) {
        fresh.add(track);
      }
    }
    // Mood themes fall back to the whole collection when it is too narrow.
    final total =
        favorites.length + rediscover.length + deep.length + fresh.length;
    if (total < request.length ~/ 2 &&
        request.theme != CurationTheme.artist &&
        request.theme != CurationTheme.genre &&
        request.theme != CurationTheme.blend) {
      return curate(
        taste: taste,
        library: library,
        extra: extra,
        request: CurationRequest(length: request.length),
        random: rng,
      );
    }

    double weightOf(MusicTrack t) {
      final s = stats[t.id];
      final base = s == null ? 0.4 : taste.songWeight(s).clamp(0.2, 20.0);
      final artistBonus = (taste.artistWeight[_key(t.artist)] ?? 0) * 0.02;
      return base + artistBonus + rng.nextDouble() * 0.9;
    }

    List<MusicTrack> pick(List<MusicTrack> pool, int count) {
      final scored = [for (final t in pool) (track: t, score: weightOf(t))]
        ..sort((a, b) => b.score.compareTo(a.score));
      return [for (final e in scored.take(count)) e.track];
    }

    final n = request.length.clamp(8, 120);
    final ratios = switch (request.theme) {
      CurationTheme.heavyRotation => (0.85, 0.0, 0.15, 0.0),
      CurationTheme.rediscover => (0.15, 0.7, 0.15, 0.0),
      CurationTheme.deepCuts => (0.2, 0.0, 0.7, 0.1),
      CurationTheme.freshFinds => (0.15, 0.0, 0.25, 0.6),
      CurationTheme.artist => (0.55, 0.1, 0.35, 0.0),
      _ => (0.5, 0.2, 0.15, 0.15),
    };
    final chosen = <String, MusicTrack>{};
    final maxPerArtist = request.theme == CurationTheme.artist ? n : 3;
    final perArtist = <String, int>{};
    void take(List<MusicTrack> pool, int count) {
      for (final t in pick(pool, pool.length)) {
        if (chosen.length >= n || count <= 0) break;
        final artist = _key(t.artist);
        if ((perArtist[artist] ?? 0) >= maxPerArtist) continue;
        final dupe = chosen.values.any(
          (c) =>
              _key(c.title) == _key(t.title) &&
              _key(c.artist) == _key(t.artist),
        );
        if (dupe || chosen.containsKey(t.id)) continue;
        chosen[t.id] = t;
        perArtist[artist] = (perArtist[artist] ?? 0) + 1;
        count--;
      }
    }

    take(favorites, (n * ratios.$1).round());
    take(rediscover, (n * ratios.$2).round());
    take(deep, (n * ratios.$3).round());
    take(fresh, (n * ratios.$4).round());
    // Fill any gap from whatever pool still has songs, favorites first.
    for (final pool in [favorites, rediscover, deep, fresh]) {
      if (chosen.length >= n) break;
      take(pool, n - chosen.length);
    }
    final capped = chosen.values.toList();
    return sequence(capped, familiar: familiar, weight: weightOf, random: rng);
  }

  /// Orders songs like a DJ would: a loved opener, a loved closer, and in
  /// between each next song close in genre and era to the last one, with
  /// artists spread out and new songs never bunched together.
  static List<MusicTrack> sequence(
    List<MusicTrack> songs, {
    required bool Function(MusicTrack) familiar,
    required double Function(MusicTrack) weight,
    math.Random? random,
  }) {
    if (songs.length < 3) return songs;
    final rng = random ?? math.Random();
    final remaining = [...songs]
      ..sort((a, b) => weight(b).compareTo(weight(a)));
    final opener = remaining.firstWhere(
      familiar,
      orElse: () => remaining.first,
    );
    remaining.remove(opener);
    final closerIndex = remaining.indexWhere(familiar);
    final closer = remaining.removeAt(closerIndex < 0 ? 0 : closerIndex);
    final order = <MusicTrack>[opener];
    var unfamiliarRun = 0;
    while (remaining.isNotEmpty) {
      final current = order.last;
      final recentArtists = {
        for (final t in order.reversed.take(4)) _key(t.artist),
      };
      MusicTrack? best;
      var bestCost = double.infinity;
      for (final candidate in remaining) {
        var cost = 0.0;
        if (_key(candidate.genre ?? '') != _key(current.genre ?? '')) cost += 1;
        final a = current.year, b = candidate.year;
        cost += a == null || b == null ? 0.5 : ((a - b).abs() / 10).clamp(0, 3);
        if (recentArtists.contains(_key(candidate.artist))) cost += 8;
        if (!familiar(candidate) && unfamiliarRun >= 2) cost += 4;
        cost += rng.nextDouble() * 0.6;
        if (cost < bestCost) {
          bestCost = cost;
          best = candidate;
        }
      }
      final next = best!;
      remaining.remove(next);
      unfamiliarRun = familiar(next) ? 0 : unfamiliarRun + 1;
      order.add(next);
    }
    order.add(closer);
    return order;
  }

  /// A short note in Mavae's voice about how the playlist was put together.
  static String blurbFor(
    CurationRequest request,
    List<MusicTrack> tracks,
    TasteProfile taste, {
    String? listener,
  }) {
    if (tracks.isEmpty) return '';
    final who = listener ?? 'you';
    final genres = <String>[];
    for (final t in tracks) {
      final g = t.genre?.trim();
      if (g != null && g.isNotEmpty && !genres.contains(g)) genres.add(g);
      if (genres.length == 3) break;
    }
    final through = genres.isEmpty
        ? ''
        : ' through ${genres.length == 1 ? genres.first : '${genres.sublist(0, genres.length - 1).join(', ')} and ${genres.last}'}';
    final opener = tracks.first;
    final closer = tracks.last;
    final mood = switch (request.theme) {
      CurationTheme.morning => 'an easy start to the day',
      CurationTheme.focus => 'steady music to think to',
      CurationTheme.energy => 'something with a pulse',
      CurationTheme.windDown => 'a gentle landing for the evening',
      CurationTheme.rediscover => 'old favorites $who drifted away from',
      CurationTheme.deepCuts =>
        'the album tracks behind the songs $who already love',
      CurationTheme.freshFinds => 'new finds that fit what $who already love',
      CurationTheme.heavyRotation => 'the songs $who keep coming back to',
      CurationTheme.artist => 'a set built around ${request.seedArtist}',
      CurationTheme.genre =>
        'the best of ${request.seedGenre} in the collection',
      CurationTheme.blend => 'a blend of what $who love, with a few surprises',
    };
    final basis = taste.hasHistory
        ? ' I picked from ${taste.playedSongs} songs in ${listener == null ? 'your' : "$listener's"} listening history.'
        : '';
    return '${tracks.length} songs: $mood. It opens with "${opener.title}" by ${opener.artist}, moves$through, and closes on "${closer.title}".$basis';
  }
}

/// Where Mavae keeps the playlists she made, per profile.
class MavaeCuratedStore {
  MavaeCuratedStore._();
  static final instance = MavaeCuratedStore._();

  static const _listKey = 'mavae.curated.v1.';
  static const _lastKey = 'mavae.curated.last.v1.';
  static const keep = 8;

  Future<List<CuratedPlaylist>> list(int profileId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_listKey$profileId');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is Map)
            ?CuratedPlaylist.fromJson(Map<String, dynamic>.from(entry)),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(int profileId, List<CuratedPlaylist> values) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_listKey$profileId',
      jsonEncode([for (final p in values) p.toJson()]),
    );
  }

  Future<DateTime?> lastCurated(int profileId) async {
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString('$_lastKey$profileId') ?? '');
  }

  Future<void> markCurated(int profileId, DateTime when) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_lastKey$profileId',
      when.toUtc().toIso8601String(),
    );
  }

  Future<CuratedPlaylist?> byId(int profileId, String id) async {
    for (final p in await list(profileId)) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// Runs a curation against the listener's own Navidrome account.
class MavaeCuratorRunner {
  MavaeCuratorRunner({MusicService? music}) : music = music ?? MusicService();

  final MusicService music;

  /// Makes a playlist for [profileId]'s listener and saves it to their
  /// Navidrome account (or on this device if the server refuses).
  Future<CuratedPlaylist> curate(
    int profileId, {
    String? requestText,
    CurationRequest? request,
    String? listenerName,
    math.Random? random,
    DateTime? now,
    List<MusicSongStats>? stats,
  }) async {
    final config = await music.config(profileId);
    if (config == null) {
      throw StateError(
        '${listenerName ?? 'This profile'} has not connected Music (Navidrome) on this device yet.',
      );
    }
    final client = NavidromeClient(config);
    final rng = random ?? math.Random();
    final taste = TasteProfile(
      stats ?? await client.listeningStats(),
      now: now,
    );
    var library = await music.loadLibraryCache(profileId);
    if (library.isEmpty) {
      try {
        library = await client.randomSongs(limit: 400);
      } catch (_) {}
    }
    final resolved =
        request ??
        MavaeMusicCurator.parseRequest(
          requestText ?? '',
          knownArtists: [
            for (final key in taste.topArtists(60))
              taste.artistNames[key] ?? key,
          ],
          knownGenres: [
            for (final key in taste.topGenres(20)) taste.genreNames[key] ?? key,
          ],
          now: now,
        );
    var extra = const <MusicTrack>[];
    if (resolved.theme == CurationTheme.freshFinds ||
        resolved.theme == CurationTheme.blend) {
      try {
        extra = await client.newestSongs(albums: 8);
      } catch (_) {}
    }
    final tracks = MavaeMusicCurator.curate(
      taste: taste,
      library: library,
      extra: extra,
      request: resolved,
      random: rng,
    );
    if (tracks.length < 8) {
      throw StateError(
        'There is not enough music in ${listenerName == null ? 'your' : "$listenerName's"} library for me to curate a playlist yet.',
      );
    }
    final title = MavaeMusicCurator.titleFor(resolved, rng);
    final name = '$mavaeCuratedPrefix · $title';
    final blurb = MavaeMusicCurator.blurbFor(
      resolved,
      tracks,
      taste,
      listener: listenerName,
    );
    final created = (now ?? DateTime.now()).toUtc();
    var id = 'mavae-${created.millisecondsSinceEpoch}';
    var onServer = false;
    try {
      id = await client.createPlaylist(name, [
        for (final t in tracks) t.id,
      ], comment: '$mavaeCuratedPrefix. $blurb');
      onServer = true;
    } catch (_) {
      // Kept on this device; still listed under Curated by Mavae.
    }
    await music.upsertPlaylist(
      profileId,
      MusicPlaylist(id: id, name: name, createdAtUtc: created, tracks: tracks),
    );
    final playlist = CuratedPlaylist(
      id: id,
      name: name,
      title: title,
      blurb: blurb,
      theme: resolved.theme,
      createdAtUtc: created,
      tracks: tracks,
      onServer: onServer,
    );
    final store = MavaeCuratedStore.instance;
    final all = [playlist, ...await store.list(profileId)];
    final kept = all.take(MavaeCuratedStore.keep).toList();
    for (final old in all.skip(MavaeCuratedStore.keep)) {
      try {
        if (old.onServer && isMavaeCurated(old.name)) {
          await client.deletePlaylist(old.id);
        }
        await music.removePlaylist(profileId, old.id);
      } catch (_) {}
    }
    await store.save(profileId, kept);
    await store.markCurated(profileId, created);
    return playlist;
  }

  /// Mavae curating on her own: only now and then, only with real listening
  /// history, and in a mood that suits the hour. Returns null when she
  /// decides it isn't the moment.
  Future<CuratedPlaylist?> maybeCurateOnHerOwn(
    int profileId, {
    DateTime? now,
    math.Random? random,
  }) async {
    final when = now ?? DateTime.now();
    final rng = random ?? math.Random();
    if (await music.config(profileId) == null) return null;
    final last = await MavaeCuratedStore.instance.lastCurated(profileId);
    if (last != null) {
      final days = when.toUtc().difference(last).inHours / 24;
      if (days < 3) return null;
      if (days < 7 && rng.nextDouble() > 0.35) return null;
    }
    final config = await music.config(profileId);
    final stats = await NavidromeClient(config!).listeningStats();
    final taste = TasteProfile(stats, now: when);
    if (!taste.hasHistory) return null;
    return curate(
      profileId,
      request: CurationRequest(theme: MavaeMusicCurator.themeForTime(when)),
      random: rng,
      now: when,
      stats: stats,
    );
  }
}
