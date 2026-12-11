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

  Future<String> download(
    OnlineSubtitle item, {
    Map<String, String> keys = const {},
  }) async {
    final data = await _post('/api/device/subtitles/download', {
      'provider': item.provider,
      'id': item.id,
      if (keys.isNotEmpty) 'keys': keys,
    });
    final text = data['text'];
    if (text is! String || text.trim().isEmpty) {
      throw StateError('The provider returned an empty subtitle file.');
    }
    return text;
  }
}
