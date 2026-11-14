import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_epg.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';

void main() {
  test('path-based Infolink import format is recognized', () {
    final parsed = parseLiveTvProviderImportUrl(
      'https://infolink.me/api/list/demoUser/demoPass/m3u8/livetv',
    );
    expect(parsed, isNotNull);
    expect(parsed!.providerId, 'infolink');
    expect(parsed.host, 'infolink.me');
    expect(parsed.username, 'demoUser');
    expect(parsed.password, 'demoPass');
  });

  test('Infolink import requires exact livetv path format', () {
    expect(
      parseLiveTvProviderImportUrl(
        'https://infolink.me/api/list/demoUser/demoPass/m3u8/movies',
      ),
      isNull,
    );
  });

  test('Xtream get.php import support remains available', () {
    final parsed = parseLiveTvProviderImportUrl(
      'https://provider.example/get.php?username=alice&password=secret&type=m3u_plus',
    );
    expect(parsed, isNotNull);
    expect(parsed!.providerId, 'xtream');
    expect(parsed.host, 'provider.example');
    expect(parsed.username, 'alice');
    expect(parsed.password, 'secret');
  });

  test('Xtream import preserves path prefix in derived base URL', () {
    final parsed = parseLiveTvProviderImportUrl(
      'https://provider.example/prefix/get.php?username=alice&password=secret',
    );
    expect(parsed, isNotNull);
    expect(parsed!.baseUrl, 'https://provider.example/prefix');
  });

  test('Infolink managed source builds required URLs and defaults', () {
    final provider = LiveTvProviderDefinition.fromJson({
      'id': 'infolink',
      'name': 'Infolink',
      'type': 'templated_m3u',
      'enabled': true,
      'order': 10,
      'hosts': ['infolink.me'],
      'templates': {
        'live': 'https://{host}/api/list/{username}/{password}/m3u8/livetv',
        'movies': 'https://{host}/api/list/{username}/{password}/m3u8/movies',
        'series':
            'https://{host}/api/list/{username}/{password}/m3u8/tvshows/{page}',
      },
      'defaults': {
        'seriesStartPage': 1,
        'seriesEndPage': 10,
        'epgTemplate': 'https://storage.cablerebel.com/eee/files/utc.xml.gz',
      },
    });
    final source = buildManagedProviderSource(
      provider: provider,
      providerRevision: 7,
      sourceId: 'source-1',
      sourceName: 'Infolink source',
      host: 'infolink.me',
      username: 'alice',
      password: 'secret',
    );
    expect(
      source.m3uUrl,
      'https://infolink.me/api/list/alice/secret/m3u8/livetv',
    );
    expect(
      source.m3uMoviesUrl,
      'https://infolink.me/api/list/alice/secret/m3u8/movies',
    );
    expect(source.m3uSeriesUrls.length, 10);
    expect(
      source.m3uSeriesUrls.first,
      'https://infolink.me/api/list/alice/secret/m3u8/tvshows/1',
    );
    expect(
      source.m3uSeriesUrls.last,
      'https://infolink.me/api/list/alice/secret/m3u8/tvshows/10',
    );
    expect(
      source.epgUrl,
      'https://storage.cablerebel.com/eee/files/utc.xml.gz',
    );
  });

  test('Infolink managed source encodes reserved credentials once', () {
    final provider = LiveTvProviderDefinition.fromJson({
      'id': 'infolink',
      'name': 'Infolink',
      'type': 'templated_m3u',
      'enabled': true,
      'order': 10,
      'hosts': ['infolink.me'],
      'templates': {
        'live': 'https://{host}/api/list/{username}/{password}/m3u8/livetv',
      },
      'defaults': {'epgTemplate': ''},
    });
    final source = buildManagedProviderSource(
      provider: provider,
      providerRevision: 7,
      sourceId: 'source-enc',
      sourceName: 'Infolink source',
      host: 'infolink.me',
      username: 'alpha beta',
      password: 'p@ss/with?chars',
    );
    expect(
      source.m3uUrl,
      'https://infolink.me/api/list/alpha%20beta/p%40ss%2Fwith%3Fchars/m3u8/livetv',
    );
  });

  test('Infolink import keeps already-encoded credentials single-encoded', () {
    final parsed = parseLiveTvProviderImportUrl(
      'https://infolink.me/api/list/alice%2Fbob/p%40ss%2Bword/m3u8/livetv',
    );
    expect(parsed, isNotNull);
    final provider = LiveTvProviderDefinition.fromJson({
      'id': 'infolink',
      'name': 'Infolink',
      'type': 'templated_m3u',
      'enabled': true,
      'order': 10,
      'hosts': ['infolink.me'],
      'templates': {
        'live': 'https://{host}/api/list/{username}/{password}/m3u8/livetv',
      },
      'defaults': {'epgTemplate': ''},
    });
    final rebuilt = buildManagedProviderSource(
      provider: provider,
      providerRevision: 8,
      sourceId: 'source-roundtrip',
      sourceName: 'Infolink',
      host: parsed!.host,
      username: parsed.username,
      password: parsed.password,
    );
    expect(
      rebuilt.m3uUrl,
      'https://infolink.me/api/list/alice%2Fbob/p%40ss%2Bword/m3u8/livetv',
    );
  });

  test('XC managed source connects content and derived xmltv guide', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => server.close(force: true));
    server.listen((request) async {
      final action = request.uri.queryParameters['action'] ?? '';
      if (request.uri.path.endsWith('/player_api.php') &&
          action == 'get_live_categories') {
        request.response
          ..headers.contentType = ContentType.json
          ..write('[{"category_id":"10","category_name":"Sports"}]');
        await request.response.close();
        return;
      }
      if (request.uri.path.endsWith('/player_api.php') &&
          action == 'get_live_streams') {
        request.response
          ..headers.contentType = ContentType.json
          ..write(
            '[{"stream_id":"55","name":"NBA TV","container_extension":"ts","category_id":"10"}]',
          );
        await request.response.close();
        return;
      }
      if (request.uri.path.endsWith('/xmltv.php')) {
        request.response
          ..headers.contentType = ContentType('application', 'xml')
          ..write('''
<tv>
  <channel id="nba.tv"><display-name>NBA TV</display-name></channel>
  <programme channel="nba.tv" start="20261114010000 +0000" stop="20261114020000 +0000">
    <title>Tip Off</title>
  </programme>
</tv>
''');
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });

    final baseHost = '127.0.0.1:${server.port}';
    final provider = LiveTvProviderDefinition.fromJson({
      'id': 'xtream',
      'name': 'Xtream',
      'type': 'xtream_api',
      'enabled': true,
      'order': 20,
      'hosts': [baseHost],
      'templates': {'host': 'http://{host}'},
      'defaults': {
        'epgTemplate':
            'http://{host}/xmltv.php?username={username}&password={password}',
      },
    });

    final source = buildManagedProviderSource(
      provider: provider,
      providerRevision: 3,
      sourceId: 'xc-1',
      sourceName: 'XC',
      host: baseHost,
      username: 'user',
      password: 'pass',
    );
    expect(source.serverUrl, 'http://$baseHost');
    expect(
      source.epgUrl,
      'http://$baseHost/xmltv.php?username=user&password=pass',
    );

    final playlist = await const LiveTvPlaylistService().loadFromSource(source);
    expect(playlist.channels.length, 1);
    expect(playlist.channels.first.title, 'NBA TV');

    final epg = await const LiveTvEpgService().loadFromUrl(source.epgUrl!);
    final channelId = epg.resolveChannelId(channelTitle: 'NBA TV');
    expect(channelId, 'nba.tv');
  });
}
