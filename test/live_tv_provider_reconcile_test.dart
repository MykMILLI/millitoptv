import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/live_tv_provider_reconcile.dart';

LiveTvProviderDefinition provider(String epg, {int end = 10}) =>
    LiveTvProviderDefinition.fromJson({
      'id': 'infolink',
      'name': 'Fixture',
      'type': 'templated_m3u',
      'enabled': true,
      'order': 1,
      'hosts': ['provider.example'],
      'templates': {
        'live': 'https://{host}/live/{username}/{password}',
        'series': 'https://{host}/series/{username}/{password}/{page}',
      },
      'defaults': {
        'epgTemplate': epg,
        'seriesStartPage': 1,
        'seriesEndPage': end,
      },
    });

LiveTvSource sourceFor(LiveTvProviderDefinition definition) =>
    buildManagedProviderSource(
      provider: definition,
      providerRevision: 1,
      sourceId: 'keep-source-id',
      sourceName: 'Keep source name',
      host: 'https://provider.example/CaseSensitive',
      username: 'alice',
      password: 'fixture-password',
    );

void main() {
  test('managed EPG follows changed default after serialization', () {
    final old = provider('https://guide.example/old.xml');
    final source = LiveTvSource.fromJson(sourceFor(old).toJson());
    final next = reconcileManagedProviderSource(
      source: source,
      provider: provider('https://guide.example/new.xml'),
      providerRevision: 2,
    );
    expect(next.epgUrl, 'https://guide.example/new.xml');
    expect(next.id, source.id);
    expect(next.name, source.name);
    expect(next.providerHost, source.providerHost);
  });

  test('custom EPG is preserved', () {
    final old = provider('https://guide.example/old.xml');
    final source = sourceFor(
      old,
    ).copyWith(epgUrl: 'https://custom.example/guide.xml');
    final next = reconcileManagedProviderSource(
      source: source,
      provider: provider('https://guide.example/new.xml'),
      providerRevision: 2,
    );
    expect(next.epgUrl, 'https://custom.example/guide.xml');
  });

  test('legacy EPG uses matching previous provider baseline', () {
    final old = provider('https://guide.example/old.xml');
    final json = sourceFor(old).toJson()..remove('managedEpgTemplate');
    final next = reconcileManagedProviderSource(
      source: LiveTvSource.fromJson(json),
      provider: provider('https://guide.example/new.xml'),
      previousProvider: old,
      providerRevision: 2,
    );
    expect(next.epgUrl, 'https://guide.example/new.xml');
  });

  test('unknown legacy EPG remains unchanged', () {
    final old = provider('https://guide.example/old.xml');
    final json = sourceFor(old).toJson()..remove('managedEpgTemplate');
    final next = reconcileManagedProviderSource(
      source: LiveTvSource.fromJson(json),
      provider: provider('https://guide.example/new.xml'),
      providerRevision: 2,
    );
    expect(next.epgUrl, 'https://guide.example/old.xml');
  });

  test('known default series range follows administrator change', () {
    final old = provider('https://guide.example/guide.xml');
    final next = reconcileManagedProviderSource(
      source: sourceFor(old),
      provider: provider('https://guide.example/guide.xml', end: 12),
      previousProvider: old,
      providerRevision: 2,
    );
    expect(next.m3uSeriesUrls.length, 12);
  });

  test('custom series URLs are preserved', () {
    final old = provider('https://guide.example/guide.xml');
    final source = sourceFor(
      old,
    ).copyWith(m3uSeriesUrls: ['https://custom.example/series.m3u']);
    final next = reconcileManagedProviderSource(
      source: source,
      provider: provider('https://guide.example/guide.xml', end: 12),
      previousProvider: old,
      providerRevision: 2,
    );
    expect(next.m3uSeriesUrls, source.m3uSeriesUrls);
  });

  test('managed EPG can be removed by administrator', () {
    final old = provider('https://guide.example/old.xml');
    final next = reconcileManagedProviderSource(
      source: sourceFor(old),
      provider: provider(''),
      providerRevision: 2,
    );
    expect(next.epgUrl, isNull);
  });

  test('explicit migration replaces host without changing source identity', () {
    final old = provider('https://guide.example/guide.xml');
    final source = sourceFor(old);
    final migrated = LiveTvProviderDefinition.fromJson({
      'id': old.id,
      'name': old.name,
      'type': old.type,
      'enabled': true,
      'order': 1,
      'hosts': ['https://replacement.example:8443/NewPath'],
      'templates': old.templates,
      'defaults': {
        ...old.defaults,
        'hostMigrations': {
          'https://provider.example/CaseSensitive':
              'https://replacement.example:8443/NewPath',
        },
      },
    });

    final next = reconcileManagedProviderSource(
      source: source,
      provider: migrated,
      previousProvider: old,
      providerRevision: 2,
    );

    expect(next.providerHost, 'https://replacement.example:8443/NewPath');
    expect(
      next.m3uUrl,
      'https://replacement.example:8443/NewPath/live/alice/fixture-password',
    );
    expect(
      next.m3uSeriesUrls.first,
      'https://replacement.example:8443/NewPath/series/alice/fixture-password/1',
    );
    expect(next.id, source.id);
    expect(next.name, source.name);
    expect(next.username, source.username);
    expect(next.password, source.password);
  });

  test('new first host does not silently switch an account', () {
    final old = provider('https://guide.example/guide.xml');
    final source = sourceFor(old);
    final reordered = LiveTvProviderDefinition(
      id: old.id,
      name: old.name,
      type: old.type,
      enabled: true,
      order: 1,
      hosts: ['https://unrelated.example', ...old.hosts],
      templates: old.templates,
      defaults: old.defaults,
    );
    expect(resolveManagedProviderHost(source, reordered), source.providerHost);
  });

  test('migration chain supports clients that skipped a revision', () {
    final old = provider('https://guide.example/guide.xml');
    final source = sourceFor(old);
    final chained = LiveTvProviderDefinition(
      id: old.id,
      name: old.name,
      type: old.type,
      enabled: true,
      order: 1,
      hosts: [],
      templates: old.templates,
      defaults: {
        ...old.defaults,
        'hostMigrations': {
          'https://provider.example/CaseSensitive': 'https://second.example',
          'https://second.example': 'https://third.example/FinalPath',
        },
      },
    );
    expect(
      resolveManagedProviderHost(source, chained),
      'https://third.example/FinalPath',
    );
  });

  test('client refuses cyclic migration configuration', () {
    final old = provider('https://guide.example/guide.xml');
    final cyclic = LiveTvProviderDefinition(
      id: old.id,
      name: old.name,
      type: old.type,
      enabled: true,
      order: 1,
      hosts: [],
      templates: old.templates,
      defaults: {
        ...old.defaults,
        'hostMigrations': {
          'https://a.example': 'https://b.example',
          'https://b.example': 'https://a.example',
        },
      },
    );
    expect(
      () => resolveManagedProviderHost(sourceFor(old), cyclic),
      throwsFormatException,
    );
  });

  test('XC migration regenerates automatic guide and preserves HTTP choice', () {
    final old = LiveTvProviderDefinition.fromJson({
      'id': 'xtream',
      'name': 'XC',
      'type': 'xtream_api',
      'enabled': true,
      'order': 1,
      'hosts': ['http://old.example:8080/OldPath'],
      'templates': {'host': 'https://{host}'},
      'defaults': {
        'epgTemplate':
            'https://{host}/xmltv.php?username={username}&password={password}',
      },
    });

    final source = buildManagedProviderSource(
      provider: old,
      providerRevision: 1,
      sourceId: 'xc-fixture',
      sourceName: 'XC fixture',
      host: old.hosts.first,
      username: 'alice',
      password: 'fixture-password',
    );

    final updated = LiveTvProviderDefinition(
      id: old.id,
      name: old.name,
      type: old.type,
      enabled: true,
      order: 1,
      hosts: ['https://new.example:8443/NewPath'],
      templates: old.templates,
      defaults: {
        ...old.defaults,
        'hostMigrations': {
          'http://old.example:8080/OldPath': 'https://new.example:8443/NewPath',
        },
      },
    );

    final next = reconcileManagedProviderSource(
      source: source,
      provider: updated,
      previousProvider: old,
      providerRevision: 2,
    );
    expect(next.serverUrl, 'https://new.example:8443/NewPath');
    expect(
      next.epgUrl,
      'https://new.example:8443/NewPath/xmltv.php'
      '?username=alice&password=fixture-password',
    );

    final custom = reconcileManagedProviderSource(
      source: source.copyWith(epgUrl: 'https://custom.example/guide.xml'),
      provider: updated,
      previousProvider: old,
      providerRevision: 2,
    );
    expect(custom.epgUrl, 'https://custom.example/guide.xml');
  });
}
