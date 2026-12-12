import 'device_connection.dart';
import 'subtitle_query.dart';

/// No subtitle provider has been set up (no API key on this profile or on
/// the server).
class SubtitleKeysMissing implements Exception {
  const SubtitleKeysMissing();

  @override
  String toString() =>
      'No subtitle provider is set up. Add a free OpenSubtitles or SubDL API key.';
}

/// How far the dashboard has got copying Jellyfin's subtitles into the library.
class JellyfinImportStatus {
  const JellyfinImportStatus({
    required this.running,
    required this.error,
    required this.total,
    required this.scanned,
    required this.imported,
    required this.skipped,
    required this.failed,
  });

  factory JellyfinImportStatus.fromJson(Map<String, dynamic> json) {
    int number(String name) => (json[name] as num?)?.toInt() ?? 0;
    return JellyfinImportStatus(
      running: json['running'] == true,
      error: json['error']?.toString() ?? '',
      total: number('total'),
      scanned: number('scanned'),
      imported: number('imported'),
      skipped: number('skipped'),
      failed: number('failed'),
    );
  }

  final bool running;
  final String error;
  final int total;
  final int scanned;
  final int imported;
  final int skipped;
  final int failed;

  String get progress =>
      'Checked $scanned of $total videos · $imported subtitles added';

  String get summary =>
      'Done: $imported subtitles added from Jellyfin'
      '${skipped > 0 ? ', $skipped already in the library or without text' : ''}'
      '${failed > 0 ? ', $failed could not be read' : ''}.';
}

/// A subtitle the dashboard found on its own for the video being played.
class AutoSubtitle {
  const AutoSubtitle({
    required this.text,
    required this.exact,
    required this.source,
    this.release = '',
  });

  final String text;

  /// Made for this exact file (matched by its hash), not just this title.
  final bool exact;

  /// 'library' (kept from an earlier download), 'opensubtitles' or 'subdl'.
  final String source;
  final String release;

  /// What the player shows after loading it.
  String get label {
    final how = exact ? 'matched to this file' : 'best guess';
    final name = release.isNotEmpty ? '$release · ' : '';
    return '$name$how';
  }
}

/// Finds and downloads subtitles through the dashboard, which talks to
/// OpenSubtitles and SubDL for every kind of device (see
/// `tmp_remote_dashboard/server/subtitle-routes.mjs`).
class OnlineSubtitles {
  OnlineSubtitles({DeviceConnection? connection})
    : connection = connection ?? DeviceConnection.instance;

  final DeviceConnection connection;

  /// The provider credentials the viewer saved, in the shape the server wants.
  static Map<String, String> keysFrom(Map<String, dynamic> prefs) => {
    for (final name in const [
      'openSubtitlesApiKey',
      'openSubtitlesUsername',
      'openSubtitlesPassword',
      'subdlApiKey',
    ])
      if ((prefs[name]?.toString().trim() ?? '').isNotEmpty)
        name: prefs[name].toString().trim(),
  };

  Future<Map<String, dynamic>> _post(
    String route,
    Map<String, dynamic> body,
  ) async {
    try {
      return await connection.postDevice(
        route,
        body,
        expectedConnection: connection.connectionKey,
      );
    } on DeviceRequestFailure catch (error) {
      if (error.statusCode == 400 && error.message.contains('No subtitle')) {
        throw const SubtitleKeysMissing();
      }
      rethrow;
    }
  }

  Future<List<OnlineSubtitle>> search(
    SubtitleQuery query, {
    required String language,
    Map<String, String> keys = const {},
  }) async {
    final data = await _post('/api/device/subtitles/search', {
      'query': query.title,
      'season': query.season,
      'episode': query.episode,
      if (query.year > 0) 'year': query.year,
      'language': language,
      if (keys.isNotEmpty) 'keys': keys,
    });
    final rows = data['results'];
    return [
      if (rows is List)
        for (final row in rows)
          if (row is Map) OnlineSubtitle.fromJson(Map<String, dynamic>.from(row)),
    ];
  }

  /// Starts copying the subtitles Jellyfin already has into the library. The
  /// dashboard does the work in the background; poll [jellyfinImportStatus].
  Future<JellyfinImportStatus> startJellyfinImport({
    required String url,
    required String apiKey,
  }) async {
    final data = await _post('/api/device/subtitles/import/jellyfin', {
      'jellyfin': {'url': url, 'apiKey': apiKey},
    });
    return JellyfinImportStatus.fromJson(data);
  }

  Future<JellyfinImportStatus> jellyfinImportStatus() async {
    final data = await _post(
      '/api/device/subtitles/import/jellyfin/status',
      const {},
    );
    return JellyfinImportStatus.fromJson(data);
  }

  /// What a media server does on its own: the dashboard checks its library,
  /// then looks for the subtitle made for this exact file ([streamUrl] lets
  /// it work out the file's hash), keeps what it finds, and returns it.
  /// Null when nothing suitable is available.
  Future<AutoSubtitle?> auto(
    SubtitleQuery query, {
    required String language,
    String? streamUrl,
    Map<String, String> keys = const {},
  }) async {
    final data = await _post('/api/device/subtitles/auto', {
      'query': query.title,
      'season': query.season,
      'episode': query.episode,
      if (query.year > 0) 'year': query.year,
      'language': language,
      if (streamUrl != null && streamUrl.startsWith('http'))
        'streamUrl': streamUrl,
      if (keys.isNotEmpty) 'keys': keys,
    });
    final text = data['text'];
    if (data['found'] != true || text is! String || text.trim().isEmpty) {
      if (data['reason'] == 'no-provider') throw const SubtitleKeysMissing();
      return null;
    }
    return AutoSubtitle(
      text: text,
      exact: data['exact'] == true,
      source: data['source']?.toString() ?? '',
      release: data['release']?.toString() ?? '',
    );
  }

  Future<String> download(
    OnlineSubtitle item, {
    Map<String, String> keys = const {},
    SubtitleQuery? context,
    String language = 'en',
  }) async {
    final data = await _post('/api/device/subtitles/download', {
      'provider': item.provider,
      'id': item.id,
      if (keys.isNotEmpty) 'keys': keys,
      // Lets the dashboard keep the viewer's pick for every device.
      if (context != null)
        'context': {
          'title': context.title,
          'season': context.season,
          'episode': context.episode,
          if (context.year > 0) 'year': context.year,
          'language': language,
          'release': item.release,
        },
    });
    final text = data['text'];
    if (text is! String || text.trim().isEmpty) {
      throw StateError('The provider returned an empty subtitle file.');
    }
    return text;
  }
}
