import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';

class _LocalTmdbClient implements HttpClient {
  final HttpClient actual;
  final int port;
  _LocalTmdbClient(this.actual, this.port);
  @override
  Future<HttpClientRequest> getUrl(Uri uri) {
    if (uri.host != 'api.themoviedb.org') {
      throw StateError('Unexpected test destination');
    }
    return actual.getUrl(
      uri.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  void close({bool force = false}) => actual.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<HttpServer> fixtureServer(List<String> searches) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    req.response.headers.contentType = ContentType.json;
    if (req.uri.queryParameters['api_key'] == 'invalid-fixture-key') {
      req.response.statusCode = 401;
      req.response.write('{}');
    } else if (req.uri.path.startsWith('/3/search/')) {
      final query = req.uri.queryParameters['query'] ?? '';
      searches.add(query);
      req.response.write(
        jsonEncode({
          'results': [
            {
              'id': 90177,
              'title': query,
              'name': query,
              'poster_path': '/fixture-poster.jpg',
              'overview': 'A fixture synopsis.',
              'release_date': '2025-01-01',
              'first_air_date': '2025-01-01',
            },
          ],
        }),
      );
    } else if (RegExp(r'^/3/(?:tv|movie)/90177$').hasMatch(req.uri.path)) {
      req.response.write(
        jsonEncode({
          'id': 90177,
          'poster_path': '/fixture-poster.jpg',
          'overview': 'A fixture synopsis.',
          'genres': [
            {'id': 1, 'name': 'Comedy'},
          ],
        }),
      );
    } else {
      req.response.write('{"results":[],"cast":[],"crew":[]}');
    }
    await req.response.close();
  });
  return server;
}

void main() {
  test('failed search does not poison later valid-key lookup', () async {
    final searches = <String>[];
    final server = await fixtureServer(searches);
    addTearDown(() => server.close(force: true));
    final clients = [HttpClient(), HttpClient()];
    addTearDown(() {
      for (final client in clients) {
        client.close(force: true);
      }
    });
    var index = 0;
    await HttpOverrides.runZoned(
      () async {
        const service = LiveTvPlaylistService();
        final failed = await service.loadTmdbMetadataDetails(
          title: 'Cache Retry Fixture 9173',
          series: false,
          tmdbApiKey: 'invalid-fixture-key',
        );
        expect(failed, isNull);
        final retry = await service.loadTmdbMetadataDetails(
          title: 'Cache Retry Fixture 9173',
          series: false,
          tmdbApiKey: 'valid-fixture-key',
        );
        expect(retry, isNotNull);
        expect(retry!.posterUrl, contains('/fixture-poster.jpg'));
      },
      createHttpClient: (_) => _LocalTmdbClient(clients[index++], server.port),
    );
    expect(searches, contains('Cache Retry Fixture 9173'));
  });

  test(
    'one show lookup backfills every episode without changing identity',
    () async {
      final searches = <String>[];
      final server = await fixtureServer(searches);
      addTearDown(() => server.close(force: true));
      final actual = HttpClient();
      addTearDown(() => actual.close(force: true));
      final items = [
        const LiveTvMediaItem(
          id: 'one',
          title: 'Backfill Fixture S01 E01',
          streamUrl: 'https://fixture.invalid/one',
          series: true,
        ),
        const LiveTvMediaItem(
          id: 'two',
          title: 'Backfill Fixture S01 E02',
          streamUrl: 'https://fixture.invalid/two',
          series: true,
        ),
      ];
      await HttpOverrides.runZoned(() async {
        final result = await const LiveTvPlaylistService().enrichM3uMetadata(
          items: items,
          series: true,
          tmdbApiKey: 'valid-fixture-key',
          maxItems: 1,
        );
        expect(result.length, 2);
        for (var i = 0; i < result.length; i++) {
          expect(result[i].id, items[i].id);
          expect(result[i].streamUrl, items[i].streamUrl);
          expect(result[i].posterUrl, contains('/fixture-poster.jpg'));
          expect(result[i].genres, contains('Comedy'));
        }
      }, createHttpClient: (_) => _LocalTmdbClient(actual, server.port));
      expect(searches, ['Backfill Fixture']);
    },
  );
}
