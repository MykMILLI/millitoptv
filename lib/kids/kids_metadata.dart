import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'kids_logic.dart';

/// What TMDB knows about a title: a poster and its US age rating.
class KidsMeta {
  const KidsMeta({this.posterUrl, this.level, this.certification});

  final String? posterUrl;

  /// See [KidsRules.ratingLevel]; null when TMDB has no US rating.
  final int? level;
  final String? certification;

  Map<String, dynamic> toJson() => {
    if (posterUrl != null) 'p': posterUrl,
    if (level != null) 'l': level,
    if (certification != null) 'c': certification,
  };

  static KidsMeta fromJson(Object? raw) {
    if (raw is! Map) return const KidsMeta();
    return KidsMeta(
      posterUrl: raw['p']?.toString(),
      level: raw['l'] is int ? raw['l'] as int : null,
      certification: raw['c']?.toString(),
    );
  }
}

/// Looks posters and age ratings up on TMDB for the Kids profile and keeps
/// the answers on the device, so each title is only looked up once.
class KidsMetadata {
  KidsMetadata({http.Client? client}) : _client = client ?? http.Client();

  static const _cacheKey = 'kids.meta.v1';
  static const _maxCached = 4000;

  final http.Client _client;
  Map<String, KidsMeta>? _memory;
  final Set<String> _misses = {};
  bool _dirty = false;

  static String cacheKey(KidsTitle t) =>
      '${t.isSeries ? 's' : 'm'}|${t.title.toLowerCase()}|${t.year ?? ''}';

  Future<void> load() async {
    if (_memory != null) return;
    final map = <String, KidsMeta>{};
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_cacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) => map['$k'] = KidsMeta.fromJson(v));
        }
      }
    } catch (_) {}
    _memory = map;
  }

  /// The saved answer for [title], or null when it has not been looked up.
  KidsMeta? peek(KidsTitle title) => _memory?[cacheKey(title)];

  /// Titles already looked up (found or not found) this session or before.
  bool known(KidsTitle title) =>
      _memory?.containsKey(cacheKey(title)) == true ||
      _misses.contains(cacheKey(title));

  Future<void> flush() async {
    final memory = _memory;
    if (memory == null || !_dirty) return;
    _dirty = false;
    if (memory.length > _maxCached) {
      final keep = memory.keys.toList().sublist(memory.length - _maxCached);
      memory.removeWhere((k, _) => !keep.contains(k));
    }
    try {
      await (await SharedPreferences.getInstance()).setString(
        _cacheKey,
        jsonEncode({for (final e in memory.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {}
  }

  /// Looks [title] up on TMDB. Returns null when the lookup failed (it is
  /// tried again next time) and a [KidsMeta] otherwise.
  Future<KidsMeta?> resolve(KidsTitle title, String apiKey) async {
    await load();
    final key = cacheKey(title);
    final saved = _memory![key];
    if (saved != null) return saved;
    if (_misses.contains(key)) return null;
    try {
      final result = await _search(title, apiKey);
      if (result == null) {
        // TMDB does not know it: do not ask again this session.
        _misses.add(key);
        return const KidsMeta();
      }
      final certification = await _certification(
        result.id,
        title.isSeries,
        apiKey,
      );
      final meta = KidsMeta(
        posterUrl: result.poster,
        certification: certification,
        level: certification == null
            ? null
            : KidsRules.levelOfCertification(certification),
      );
      _memory![key] = meta;
      _dirty = true;
      return meta;
    } catch (_) {
      return null;
    }
  }

  Future<({int id, String? poster})?> _search(
    KidsTitle title,
    String apiKey,
  ) async {
    final year = title.year;
    final uri = Uri.https(
      'api.themoviedb.org',
      '/3/search/${title.isSeries ? 'tv' : 'movie'}',
      {
        'api_key': apiKey,
        'query': title.title,
        'include_adult': 'false',
        'language': 'en-US',
        'page': '1',
        if (year != null)
          (title.isSeries ? 'first_air_date_year' : 'year'): '$year',
      },
    );
    final response = await _client
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('TMDB ${response.statusCode}');
    }
    final decoded = jsonDecode(response.body);
    final results = decoded is Map ? decoded['results'] : null;
    if (results is! List || results.isEmpty) return null;
    final first = results.first;
    if (first is! Map) return null;
    final id = first['id'];
    final parsed = id is int ? id : int.tryParse('$id');
    if (parsed == null) return null;
    final path = first['poster_path']?.toString().trim() ?? '';
    return (
      id: parsed,
      poster: path.isEmpty ? null : 'https://image.tmdb.org/t/p/w342$path',
    );
  }

  Future<String?> _certification(int id, bool series, String apiKey) async {
    final uri = Uri.https(
      'api.themoviedb.org',
      series ? '/3/tv/$id/content_ratings' : '/3/movie/$id/release_dates',
      {'api_key': apiKey},
    );
    final response = await _client
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('TMDB ${response.statusCode}');
    }
    return parseCertification(jsonDecode(response.body), series: series);
  }

  /// The US certification in a TMDB `release_dates` / `content_ratings`
  /// payload, or null when there is none.
  static String? parseCertification(Object? payload, {required bool series}) {
    final results = payload is Map ? payload['results'] : null;
    if (results is! List) return null;
    for (final entry in results) {
      if (entry is! Map || entry['iso_3166_1'] != 'US') continue;
      if (series) {
        final rating = entry['rating']?.toString().trim() ?? '';
        return rating.isEmpty ? null : rating;
      }
      final dates = entry['release_dates'];
      if (dates is! List) return null;
      String? any;
      for (final date in dates) {
        if (date is! Map) continue;
        final cert = date['certification']?.toString().trim() ?? '';
        if (cert.isEmpty) continue;
        // Theatrical release (type 3) is the rating people know.
        if (date['type'] == 3) return cert;
        any ??= cert;
      }
      return any;
    }
    return null;
  }

  void close() => _client.close();
}
