import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_source.dart';

void main() {
  test('LiveTvSource preserves managed provider metadata', () {
    final source = LiveTvSource.fromJson({
      'id': 'source-1',
      'name': 'Managed provider',
      'type': 'xtream',
      'serverUrl': 'https://provider.example.com',
      'username': 'user',
      'password': 'pass',
      'epgUrl': 'https://provider.example.com/xmltv.php',
      'providerId': 'xtream',
      'providerRevision': 4,
      'providerHost': 'provider.example.com',
      'managed': true,
    });

    expect(source.managed, isTrue);
    expect(source.providerId, 'xtream');
    expect(source.providerRevision, 4);
    expect(source.providerHost, 'provider.example.com');
    expect(source.toJson()['managed'], isTrue);
  });

  test(
    'LiveTvProviderCatalog keeps only enabled providers ordered by rank',
    () {
      final catalog = LiveTvProviderCatalog.fromJson({
        'revision': 3,
        'providers': [
          {
            'id': 'b',
            'name': 'B',
            'type': 'xtream_api',
            'enabled': true,
            'order': 20,
          },
          {
            'id': 'a',
            'name': 'A',
            'type': 'templated_m3u',
            'enabled': true,
            'order': 10,
          },
          {
            'id': 'disabled',
            'name': 'Disabled',
            'type': 'templated_m3u',
            'enabled': false,
            'order': 1,
          },
        ],
      });

      expect(catalog.revision, 3);
      expect(catalog.providers.map((item) => item.id).toList(), ['a', 'b']);
    },
  );
}
