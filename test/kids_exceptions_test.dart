import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/kids/kids_logic.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';

KidsTitle title(String name, {String? group, List<String> genres = const []}) =>
    KidsTitle(
      sourceId: 's1',
      item: LiveTvMediaItem(
        id: name,
        title: name,
        streamUrl: 'https://example.invalid/$name',
        group: group,
        genres: genres,
      ),
    );

void main() {
  group('parent exceptions', () {
    test('a title the rules block is shown once a parent allows it', () {
      final blocked = title('Jurassic Park', group: 'Movies | PG-13');
      const strict = KidsConfig();
      expect(KidsPicker.allowed([blocked], strict), isEmpty);

      final allowed = strict.copyWith(exceptions: {blocked.key: 'Jurassic Park'});
      expect(KidsPicker.allowed([blocked], allowed), [blocked]);
    });

    test('an exception does not show other titles', () {
      final a = title('Jurassic Park', group: 'Movies | PG-13');
      final b = title('Alien', group: 'Movies | R');
      final config = const KidsConfig().copyWith(exceptions: {a.key: a.title});
      expect(KidsPicker.allowed([a, b], config), [a]);
    });

    test('the Movies and Shows switches still apply to an exception', () {
      final a = title('Jurassic Park', group: 'Movies | PG-13');
      final config = const KidsConfig().copyWith(
        showMovies: false,
        exceptions: {a.key: a.title},
      );
      expect(KidsPicker.allowed([a], config), isEmpty);
    });

    test('adult material is never allowed, even as an exception', () {
      final adult = title('Adult feature', group: 'XXX Adult');
      final config = const KidsConfig().copyWith(
        exceptions: {adult.key: adult.title},
      );
      expect(KidsPicker.excepted(config, adult), isFalse);
      expect(KidsPicker.isAdult(adult), isTrue);
    });

    test('exceptions and own sources survive saving and loading', () {
      final config = const KidsConfig().copyWith(
        ownSources: true,
        exceptions: {'s1|movie|Up': 'Up', 's1|series|Bluey': 'Bluey'},
      );
      final back = KidsConfig.fromJson(config.toJson());
      expect(back.ownSources, isTrue);
      expect(back.exceptions, {'s1|movie|Up': 'Up', 's1|series|Bluey': 'Bluey'});
    });

    test('an older saved setup loads with no exceptions', () {
      final back = KidsConfig.fromJson({'names': ['A', 'B']});
      expect(back.exceptions, isEmpty);
      expect(back.ownSources, isFalse);
    });

    test('the allowed list is capped', () {
      final many = {
        for (var i = 0; i < kidsMaxExceptions + 20; i++) 'k$i': 't$i',
      };
      final back = KidsConfig.fromJson(
        const KidsConfig().copyWith(exceptions: many).toJson(),
      );
      expect(back.exceptions.length, kidsMaxExceptions);
    });
  });
}
