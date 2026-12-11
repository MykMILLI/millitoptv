import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/subtitle_query.dart';

void main() {
  group('SubtitleQuery.fromMedia', () {
    test('provider series title with season and episode', () {
      final q = SubtitleQuery.fromMedia(
        'EN - The Body (2026) (US)',
        'S1E1 · EN - The Body (2026) (US) - S01E01 - Slutty God',
      );
      expect(q.title, 'The Body');
      expect(q.season, 1);
      expect(q.episode, 1);
      expect(q.year, 2026);
      expect(q.isEpisode, isTrue);
    });

    test('a movie has no season or episode', () {
      final q = SubtitleQuery.fromMedia('EN - Heat (1995) 4K', '');
      expect(q.title, 'Heat');
      expect(q.isEpisode, isFalse);
      expect(q.year, 1995);
    });

    test('episode tag inside the title is cut off', () {
      final q = SubtitleQuery.fromMedia('Severance S02E05 - Trojan\'s Horse', '');
      expect(q.title, 'Severance');
      expect([q.season, q.episode], [2, 5]);
    });

    test('1x05 style tags work', () {
      final q = SubtitleQuery.fromMedia('Lost 1x05', '');
      expect(q.title, 'Lost');
      expect([q.season, q.episode], [1, 5]);
    });

    test('a plain title is left alone', () {
      expect(SubtitleQuery.fromMedia('Casablanca', '').title, 'Casablanca');
    });
  });

  group('OnlineSubtitle.best', () {
    OnlineSubtitle sub(String lang, int downloads,
            {bool sdh = false, bool forced = false}) =>
        OnlineSubtitle(
          provider: 'opensubtitles',
          id: '$lang$downloads$sdh$forced',
          title: 't',
          language: lang,
          downloads: downloads,
          hearingImpaired: sdh,
          forced: forced,
        );

    test('prefers the language, then plain over SDH, then downloads', () {
      final best = OnlineSubtitle.best([
        sub('fr', 900),
        sub('en', 10, sdh: true),
        sub('en', 5),
        sub('en', 50),
        sub('en', 999, forced: true),
      ], language: 'en');
      expect(best!.downloads, 50);
    });

    test('falls back to SDH when nothing else is in the language', () {
      final best = OnlineSubtitle.best([sub('en', 3, sdh: true)], language: 'en');
      expect(best!.downloads, 3);
    });

    test('returns null when nothing matches the language', () {
      expect(OnlineSubtitle.best([sub('fr', 1)], language: 'en'), isNull);
    });
  });
}
