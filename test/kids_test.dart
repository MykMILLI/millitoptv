import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/kids/kids_logic.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';

LiveTvMediaItem item(
  String title, {
  String? group,
  List<String> genres = const [],
  bool series = false,
  DateTime? addedAt,
}) => LiveTvMediaItem(
  id: title,
  title: title,
  streamUrl: 'https://example.invalid/$title',
  group: group,
  genres: genres,
  series: series,
  addedAt: addedAt,
);

KidsTitle kt(
  String title, {
  String? group,
  List<String> genres = const [],
  bool series = false,
  DateTime? addedAt,
}) => KidsTitle(
  sourceId: 's1',
  item: item(
    title,
    group: group,
    genres: genres,
    series: series,
    addedAt: addedAt,
  ),
);

void main() {
  group('ratings', () {
    test('reads ratings from category and genre labels', () {
      expect(KidsRules.ratingLevel(item('a', group: 'Movies | TV-Y7')), 1);
      expect(KidsRules.ratingLevel(item('a', genres: ['Animation', 'G'])), 2);
      expect(KidsRules.ratingLevel(item('a', genres: ['PG-13'])), 4);
      expect(KidsRules.ratingLevel(item('a', group: 'TV-MA Drama')), 5);
      expect(KidsRules.ratingLevel(item('a', group: 'Comedy')), isNull);
      expect(KidsRules.ratingLevel(item('a', group: 'Gangster')), isNull);
    });

    test('the highest written rating wins', () {
      expect(KidsRules.ratingLevel(item('a', genres: ['G', 'PG'])), 3);
    });
  });

  group('filter', () {
    const config = KidsConfig();

    test('adult titles never pass, even when tagged family', () {
      expect(
        KidsRules.allows(item('XXX - Bad', genres: ['Family']), config),
        isFalse,
      );
    });

    test('a rating above the cap is blocked', () {
      expect(
        KidsRules.allows(item('Jaws', genres: ['PG', 'Family']), config),
        isFalse,
      );
      expect(
        KidsRules.allows(
          item('Jaws', genres: ['PG', 'Family']),
          config.copyWith(maxRating: KidsRating.pg),
        ),
        isTrue,
      );
    });

    test('untagged titles are hidden when asked', () {
      expect(KidsRules.allows(item('Heat', group: 'Action'), config), isFalse);
      expect(
        KidsRules.allows(item('Moana', genres: ['Animation']), config),
        isTrue,
      );
      expect(
        KidsRules.allows(item('Bluey', group: 'Kids Shows'), config),
        isTrue,
      );
    });

    test('with both kid filters off only rating and adult rules apply', () {
      final open = config.copyWith(familyOnly: false, hideUntagged: false);
      expect(KidsRules.allows(item('Heat', group: 'Action'), open), isTrue);
      expect(KidsRules.allows(item('Alien', genres: ['R']), open), isFalse);
    });

    test('Movies and Shows toggles remove whole shelves', () {
      final all = [
        kt('Moana', genres: ['Animation']),
        kt('Bluey', genres: ['Kids'], series: true),
      ];
      final noShows = config.copyWith(showShows: false);
      expect(KidsPicker.allowed(all, noShows).map((t) => t.title), ['Moana']);
    });
  });

  group('turns', () {
    const config = KidsConfig();

    test('starts with the chosen first picker', () {
      expect(KidsTurn.start(config).currentName, 'Harley');
      expect(
        KidsTurn.start(config.copyWith(firstPicker: 0)).currentName,
        'Avery',
      );
    });

    test('a pick is recorded and the turn flips automatically', () {
      final turn = KidsTurn.start(config);
      final next = turn.recordPick(
        kt('Moana'),
        alternate: true,
        now: DateTime(2026, 12, 13),
      );
      expect(next.picks.single.who, 'Harley');
      expect(next.picks.single.title, 'Moana');
      expect(next.currentName, 'Avery');
    });

    test('with alternate off the turn stays', () {
      final next = KidsTurn.start(config).recordPick(
        kt('Moana'),
        alternate: false,
        now: DateTime(2026, 12, 13),
      );
      expect(next.currentName, 'Harley');
    });

    test('swap changes whose turn it is without touching picks', () {
      final turn = KidsTurn.start(config).recordPick(
        kt('Moana'),
        alternate: true,
        now: DateTime(2026, 12, 13),
      );
      final swapped = turn.swap();
      expect(swapped.currentName, 'Harley');
      expect(swapped.picks, hasLength(1));
    });

    test('last pick by the other child and the last-four summary', () {
      var turn = KidsTurn.start(config);
      for (final name in ['Paw Patrol', 'Frozen', 'Bluey', 'Moana']) {
        turn = turn.recordPick(
          kt(name),
          alternate: true,
          now: DateTime(2026, 12, 13),
        );
      }
      // Harley, Avery, Harley, Avery picked; Harley is up again.
      expect(turn.currentName, 'Harley');
      expect(turn.lastPickByOther?.title, 'Moana');
      expect(turn.lastFourSummary, 'Avery 2, Harley 2');
    });

    test('history is capped', () {
      var turn = KidsTurn.start(config);
      for (var i = 0; i < 40; i++) {
        turn = turn.recordPick(
          kt('T$i'),
          alternate: true,
          now: DateTime(2026, 12, 13),
        );
      }
      expect(turn.picks, hasLength(KidsTurn.maxPicks));
      expect(turn.picks.first.title, 'T39');
    });

    test('turn state survives a JSON round trip', () {
      final turn = KidsTurn.start(config).recordPick(
        kt('Moana', series: false),
        alternate: true,
        now: DateTime(2026, 12, 13, 18),
      );
      final back = KidsTurn.fromJson(turn.toJson(), config);
      expect(back.currentName, turn.currentName);
      expect(back.picks.single.title, 'Moana');
    });
  });

  group('auto picker', () {
    final titles = [
      kt('Moana', addedAt: DateTime(2026, 1, 1)),
      kt('Frozen', addedAt: DateTime(2026, 6, 1)),
      kt('Encanto', addedAt: DateTime(2026, 12, 1)),
    ];

    test('favorites pool, with fallback to everything', () {
      final fav = KidsPicker.pool(
        titles,
        KidsAutoSource.favorites,
        favoriteKeys: {'s1|movie|Frozen'},
      );
      expect(fav.map((t) => t.title), ['Frozen']);
      expect(KidsPicker.pool(titles, KidsAutoSource.favorites), hasLength(3));
    });

    test('new pool is newest first', () {
      final fresh = KidsPicker.pool(
        titles,
        KidsAutoSource.fresh,
        freshCount: 2,
      );
      expect(fresh.map((t) => t.title), ['Encanto', 'Frozen']);
    });

    test('avoids the last picks when there is a choice', () {
      var turn = KidsTurn.start(const KidsConfig());
      for (final t in ['Moana', 'Frozen']) {
        turn = turn.recordPick(
          kt(t),
          alternate: true,
          now: DateTime(2026, 12, 13),
        );
      }
      for (var seed = 0; seed < 20; seed++) {
        final chosen = KidsPicker.choose(titles, turn.picks, Random(seed));
        expect(chosen?.title, 'Encanto');
      }
    });

    test('an empty pool picks nothing', () {
      expect(KidsPicker.choose(const [], const [], Random(1)), isNull);
    });
  });

  group('config and PIN', () {
    test('config survives JSON and ignores bad data', () {
      final config = const KidsConfig().copyWith(
        maxRating: KidsRating.pg,
        autoSource: KidsAutoSource.all,
        firstPicker: 0,
        hideAfterBedtime: true,
      );
      final back = KidsConfig.fromJson(config.toJson());
      expect(back.maxRating, KidsRating.pg);
      expect(back.autoSource, KidsAutoSource.all);
      expect(back.firstPicker, 0);
      expect(back.hideAfterBedtime, isTrue);
      expect(KidsConfig.fromJson('nope').names, ['Avery', 'Harley']);
      expect(KidsConfig.fromJson({'maxRating': 'zzz'}).maxRating,
          KidsRating.g);
    });

    test('PIN is salted, checked, and never stored in clear', () {
      final config = KidsPin.set(const KidsConfig(), '4821', Random(3));
      expect(config.pinHash, isNot(contains('4821')));
      expect(KidsPin.matches(config, '4821'), isTrue);
      expect(KidsPin.matches(config, '1234'), isFalse);
      expect(KidsPin.matches(const KidsConfig(), '4821'), isFalse);
    });

    test('PIN validation', () {
      expect(KidsPin.isValid('1234'), isTrue);
      expect(KidsPin.isValid('123'), isFalse);
      expect(KidsPin.isValid('12ab'), isFalse);
      expect(KidsPin.isValid('123456789'), isFalse);
    });

    test('bedtime window is 8 PM to 6 AM', () {
      expect(KidsConfig.isBedtime(DateTime(2026, 1, 1, 19, 59)), isFalse);
      expect(KidsConfig.isBedtime(DateTime(2026, 1, 1, 20)), isTrue);
      expect(KidsConfig.isBedtime(DateTime(2026, 1, 1, 5, 59)), isTrue);
      expect(KidsConfig.isBedtime(DateTime(2026, 1, 1, 6)), isFalse);
    });
  });

  group('watch break', () {
    test('a movie asks right away', () {
      final (_, ask) = const KidsWatchBreak().finished(isSeries: false);
      expect(ask, isTrue);
    });

    test('episodes ask on the second', () {
      final (first, askFirst) = const KidsWatchBreak().finished(isSeries: true);
      expect(askFirst, isFalse);
      final (second, askSecond) = first.finished(isSeries: true);
      expect(askSecond, isTrue);
      expect(second.episodes, 0);
    });
  });

  group('prefilter', () {
    test('keeps only kid-safe items and returns indices', () async {
      final items = [
        item('Frozen', group: 'Kids | Disney', genres: const ['TV-G']),
        item('Die Hard', group: 'Action', genres: const ['R']),
        item('Bluey', group: 'Kids', genres: const ['TV-Y'], series: true),
      ];
      final keep = await kidsPrefilterAsync(items, const KidsConfig());
      expect(keep, contains(0));
      expect(keep, isNot(contains(1)));
    });

    test('caps the working set', () async {
      final items = [
        for (var i = 0; i < kidsMaxTitles + 50; i++)
          item('Kid $i', group: 'Kids', genres: const ['TV-Y']),
      ];
      final keep = await kidsPrefilterAsync(items, const KidsConfig());
      expect(keep.length, lessThanOrEqualTo(kidsMaxTitles));
    });
  });

  group('queue', () {
    test('plays in order and lets each child add', () {
      var q = const KidsQueue();
      q = q.add(kt('Moana'), 'Avery');
      q = q.add(kt('Cars'), 'Harley');
      expect(q.entries.map((e) => e.title.title), ['Moana', 'Cars']);
      expect(q.entries.map((e) => e.who), ['Avery', 'Harley']);
      final (first, rest) = q.takeNext();
      expect(first!.title.title, 'Moana');
      expect(rest.length, 1);
    });

    test('play next goes to the front and nothing is queued twice', () {
      var q = const KidsQueue();
      q = q.add(kt('Moana'), 'Avery').add(kt('Cars'), 'Harley');
      q = q.add(kt('Cars'), 'Harley', next: true);
      expect(q.entries.map((e) => e.title.title), ['Cars', 'Moana']);
      expect(q.contains(kt('Moana')), isTrue);
    });

    test('remove, clear and empty take', () {
      var q = const KidsQueue().add(kt('Moana'), 'Avery');
      expect(q.removeAt(5).length, 1);
      expect(q.removeAt(0).isEmpty, isTrue);
      expect(q.clear().isEmpty, isTrue);
      final (none, same) = const KidsQueue().takeNext();
      expect(none, isNull);
      expect(same.isEmpty, isTrue);
    });
  });

  group('search and shuffle', () {
    final titles = [
      kt('Finding Nemo'),
      kt('Nemo and Friends'),
      kt('Moana'),
      kt('101 Dalmatians'),
    ];

    test('finds every word, names starting with it first', () {
      final found = kidsSearch(titles, 'nemo');
      expect(found.map((t) => t.title), ['Nemo and Friends', 'Finding Nemo']);
      expect(kidsSearch(titles, 'finding nemo').length, 1);
      expect(kidsSearch(titles, 'zzz'), isEmpty);
    });

    test('letter strip', () {
      expect(kidsSearch(titles, '', letter: 'M').map((t) => t.title), [
        'Moana',
      ]);
      expect(kidsSearch(titles, '', letter: '#').map((t) => t.title), [
        '101 Dalmatians',
      ]);
    });

    test('shuffle gives different titles, capped', () {
      final pool = [for (var i = 0; i < 25; i++) kt('Movie $i')];
      final mix = KidsPicker.shuffled(pool, const [], Random(1), count: 10);
      expect(mix.length, 10);
      expect(mix.map((t) => t.title).toSet().length, 10);
      expect(KidsPicker.shuffled(const [], const [], Random(1)), isEmpty);
    });
  });

  group('verification', () {
    test('a title TMDB has no rating for falls back to its labels', () {
      final plain = kt('Obscure Cartoon', group: 'Kids');
      final asked = plain.withMeta(checked: true);
      const config = KidsConfig();
      expect(
        KidsPicker.allowed([plain], config, requireVerified: true),
        isEmpty,
      );
      expect(
        KidsPicker.allowed([asked], config, requireVerified: true),
        hasLength(1),
      );
    });

    test('a known rating over the cap is still hidden', () {
      final adultish = kt('Die Hard', group: 'Disney+').withMeta(
        level: KidsRating.g.level + 5,
        checked: true,
      );
      expect(
        KidsPicker.allowed([adultish], const KidsConfig(), requireVerified: true),
        isEmpty,
      );
    });
  });
}
