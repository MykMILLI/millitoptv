import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:millitop_tv/kids/kids_logic.dart';
import 'package:millitop_tv/kids/kids_metadata.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';

KidsTitle kt(String title, {bool series = false, int? year}) => KidsTitle(
  sourceId: 's1',
  item: LiveTvMediaItem(
    id: title,
    title: title,
    streamUrl: 'https://example.invalid/x',
    series: series,
    year: year,
    group: 'Disney+',
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('display titles', () {
    test('provider prefixes, years and dots are removed', () {
      expect(kidsDisplayTitle('4K-D+ - Diary of a Wimpy Kid (2021)'),
          'Diary of a Wimpy Kid');
      expect(kidsDisplayTitle('4K-D+ - Doctor.Who.The.Giggle.2023'),
          contains('Doctor Who'));
      expect(kidsDisplayTitle('4K-D+ - Frozen II (2019)'), 'Frozen II');
    });

    test('real titles that start with a number or a dash are kept', () {
      expect(kidsDisplayTitle('300 - Rise of an Empire'),
          '300 - Rise of an Empire');
      expect(kidsDisplayTitle('Finding Nemo'), 'Finding Nemo');
    });

    test('year comes from the title when the provider gives none', () {
      expect(kt('4K-D+ - Dumbo (2019)').year, 2019);
      expect(kt('Dumbo', year: 1941).year, 1941);
    });
  });

  group('ratings', () {
    test('certifications map to levels', () {
      expect(KidsRules.levelOfCertification('G'), 2);
      expect(KidsRules.levelOfCertification('PG'), 3);
      expect(KidsRules.levelOfCertification('PG-13'), 4);
      expect(KidsRules.levelOfCertification('R'), 5);
      expect(KidsRules.levelOfCertification('TV-Y7'), 1);
      expect(KidsRules.levelOfCertification('NR'), isNull);
      expect(KidsRules.levelOfCertification(''), isNull);
    });

    test('a rating from TMDB blocks a title the labels let through', () {
      const config = KidsConfig();
      final dieHard = kt('4K-D+ - Die Hard (1988)');
      // The provider category says Disney+, which looks like a kids label.
      expect(KidsRules.allows(dieHard.item, config), isTrue);
      expect(KidsRules.allows(dieHard.item, config, knownLevel: 5), isFalse);
    });

    test('unrated titles wait for a rating when verification is required', () {
      const config = KidsConfig();
      final unknown = kt('Mystery Film');
      expect(
        KidsPicker.allowed([unknown], config, requireVerified: true),
        isEmpty,
      );
      final rated = unknown.withMeta(level: 2);
      expect(
        KidsPicker.allowed([rated], config, requireVerified: true),
        hasLength(1),
      );
    });
  });

  group('TMDB payloads', () {
    test('movie certification prefers the theatrical US release', () {
      final payload = {
        'results': [
          {
            'iso_3166_1': 'GB',
            'release_dates': [
              {'certification': '12A', 'type': 3},
            ],
          },
          {
            'iso_3166_1': 'US',
            'release_dates': [
              {'certification': 'PG-13', 'type': 4},
              {'certification': 'PG', 'type': 3},
            ],
          },
        ],
      };
      expect(KidsMetadata.parseCertification(payload, series: false), 'PG');
    });

    test('tv rating and missing data', () {
      expect(
        KidsMetadata.parseCertification({
          'results': [
            {'iso_3166_1': 'US', 'rating': 'TV-Y'},
          ],
        }, series: true),
        'TV-Y',
      );
      expect(KidsMetadata.parseCertification({'results': []}, series: false),
          isNull);
      expect(KidsMetadata.parseCertification('nope', series: true), isNull);
    });
  });

  group('lookups', () {
    http.Client fake(List<Uri> seen) => MockClient((request) async {
      seen.add(request.url);
      final path = request.url.path;
      if (path == '/3/search/movie') {
        return http.Response(
          jsonEncode({
            'results': [
              {'id': 42, 'poster_path': '/moana.jpg'},
            ],
          }),
          200,
        );
      }
      if (path == '/3/movie/42/release_dates') {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'iso_3166_1': 'US',
                'release_dates': [
                  {'certification': 'PG', 'type': 3},
                ],
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    test('finds a poster and rating, then answers from the saved copy', () async {
      final seen = <Uri>[];
      final meta = KidsMetadata(client: fake(seen));
      final title = kt('4K-D+ - Moana (2016)');
      final first = await meta.resolve(title, 'key');
      expect(first?.posterUrl, 'https://image.tmdb.org/t/p/w342/moana.jpg');
      expect(first?.level, 3);
      expect(seen.first.queryParameters['query'], 'Moana');
      expect(seen.first.queryParameters['year'], '2016');
      final calls = seen.length;
      final again = await meta.resolve(title, 'key');
      expect(again?.level, 3);
      expect(seen.length, calls);
      expect(meta.peek(title)?.level, 3);
    });

    test('answers survive a restart', () async {
      final writer = KidsMetadata(client: fake([]));
      await writer.resolve(kt('Moana (2016)'), 'key');
      await writer.flush();
      final reader = KidsMetadata(client: fake([]));
      await reader.load();
      expect(reader.peek(kt('Moana (2016)'))?.level, 3);
    });

    test('a failed lookup is not remembered as an answer', () async {
      final meta = KidsMetadata(
        client: MockClient((_) async => http.Response('oops', 500)),
      );
      expect(await meta.resolve(kt('Moana'), 'key'), isNull);
      expect(meta.known(kt('Moana')), isFalse);
    });

    test('a title TMDB does not know is skipped for the session', () async {
      final meta = KidsMetadata(
        client: MockClient(
          (_) async => http.Response(jsonEncode({'results': []}), 200),
        ),
      );
      final result = await meta.resolve(kt('Nothing Here'), 'key');
      expect(result?.level, isNull);
      expect(meta.known(kt('Nothing Here')), isTrue);
    });
  });
}
