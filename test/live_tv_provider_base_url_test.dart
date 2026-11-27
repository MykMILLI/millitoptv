import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_source.dart';

LiveTvProviderDefinition xcProvider() {
  return LiveTvProviderDefinition.fromJson({
    'id': 'xtream',
    'name': 'XC',
    'type': 'xtream_api',
    'enabled': true,
    'order': 1,
    'hosts': [
      'http://provider.example:8080/CaseSensitive',
      'https://other.example/OtherPath',
    ],
    'templates': {'host': 'https://{host}'},
    'defaults': {
      'epgTemplate':
          'https://{host}/xmltv.php?username={username}&password={password}',
    },
  });
}

LiveTvSource buildSource(String host) {
  return buildManagedProviderSource(
    provider: xcProvider(),
    providerRevision: 1,
    sourceId: 'fixture-source',
    sourceName: 'Fixture',
    host: host,
    username: 'alice',
    password: 'p@ss/word',
  );
}

void main() {
  test('explicit HTTP base preserves scheme port and path case', () {
    final source = buildSource('http://provider.example:8080/CaseSensitive/');
    expect(source.serverUrl, 'http://provider.example:8080/CaseSensitive');

    final epg = Uri.parse(source.epgUrl!);
    expect(epg.scheme, 'http');
    expect(epg.port, 8080);
    expect(epg.path, '/CaseSensitive/xmltv.php');
    expect(epg.queryParameters['username'], 'alice');
    expect(epg.queryParameters['password'], 'p@ss/word');
  });

  test('explicit HTTPS base remains HTTPS', () {
    final source = buildSource('https://provider.example/CaseSensitive');
    expect(source.serverUrl, 'https://provider.example/CaseSensitive');
    expect(Uri.parse(source.epgUrl!).path, '/CaseSensitive/xmltv.php');
  });

  test('legacy bare host still follows template scheme', () {
    final source = buildSource('provider.example:8443');
    expect(source.serverUrl, 'https://provider.example:8443');
    expect(Uri.parse(source.epgUrl!).scheme, 'https');
    expect(Uri.parse(source.epgUrl!).port, 8443);
  });

  test('XC imported URL survives parsing building and serialization', () {
    final imported = parseLiveTvProviderImportUrl(
      'http://provider.example:8080/CaseSensitive/get.php'
      '?username=alice&password=p%40ss%2Fword&type=m3u_plus',
    );
    expect(imported, isNotNull);

    final source = buildManagedProviderSource(
      provider: xcProvider(),
      providerRevision: 1,
      sourceId: 'imported',
      sourceName: 'Imported',
      host: imported!.baseUrl,
      username: imported.username,
      password: imported.password,
    );

    final restored = LiveTvSource.fromJson(source.toJson());
    expect(restored.serverUrl, 'http://provider.example:8080/CaseSensitive');
    expect(restored.providerHost, 'http://provider.example:8080/CaseSensitive');
    expect(Uri.parse(restored.epgUrl!).path, '/CaseSensitive/xmltv.php');
    expect(
      Uri.parse(restored.epgUrl!).queryParameters['password'],
      'p@ss/word',
    );
  });

  test('provider catalog preserves host path case', () {
    expect(
      xcProvider().hosts.first,
      'http://provider.example:8080/CaseSensitive',
    );
  });

  test('base URLs reject embedded credentials query and fragment', () {
    for (final host in [
      'http://user:password@provider.example',
      'https://provider.example?password=secret',
      'https://provider.example#fragment',
      'ftp://provider.example',
    ]) {
      expect(() => buildSource(host), throwsFormatException);
    }
  });

  test('external EPG override is not moved to the selected provider', () {
    final provider = LiveTvProviderDefinition.fromJson({
      'id': 'xtream',
      'name': 'XC',
      'type': 'xtream_api',
      'enabled': true,
      'order': 1,
      'hosts': [],
      'templates': {'host': 'https://{host}'},
      'defaults': {'epgTemplate': 'https://guide.example/guide.xml.gz'},
    });

    final source = buildManagedProviderSource(
      provider: provider,
      providerRevision: 1,
      sourceId: 'external-guide',
      sourceName: 'External guide',
      host: 'http://provider.example:8080/CaseSensitive',
      username: 'alice',
      password: 'secret',
    );

    expect(source.epgUrl, 'https://guide.example/guide.xml.gz');
  });
}
