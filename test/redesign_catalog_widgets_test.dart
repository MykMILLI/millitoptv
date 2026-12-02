import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/library/seasonal_themes.dart';
import 'package:millitop_tv/library/shuffle_pick.dart';
import 'package:millitop_tv/widgets/redesign/catalog_status.dart';
import 'package:millitop_tv/widgets/redesign/genre_shuffle_chips.dart';
import 'package:millitop_tv/widgets/redesign/seasonal_banner.dart';

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('pickShuffle', () {
    test('returns null for an empty list', () {
      expect(pickShuffle<int>([], watched: (_) => false), isNull);
    });

    test('prefers unwatched titles', () {
      final rng = math.Random(1);
      for (var i = 0; i < 50; i++) {
        final pick = pickShuffle<int>(
          [1, 2, 3, 4],
          watched: (n) => n != 3,
          random: rng,
        );
        expect(pick, 3);
      }
    });

    test('falls back to watched titles when everything is watched', () {
      final pick = pickShuffle<int>([1, 2], watched: (_) => true);
      expect([1, 2], contains(pick));
    });

    test('shuffle again never repeats the previous pick when it can avoid it', () {
      final rng = math.Random(7);
      for (var i = 0; i < 50; i++) {
        final pick = pickShuffle<int>(
          [1, 2, 3],
          watched: (_) => false,
          exclude: 2,
          random: rng,
        );
        expect(pick, isNot(2));
      }
    });

    test('a single candidate is returned even if it was excluded', () {
      expect(pickShuffle<int>([5], watched: (_) => false, exclude: 5), 5);
    });
  });

  group('SeasonalThemes', () {
    test('Christmas wraps the new year', () {
      expect(SeasonalThemes.christmas.activeOn(DateTime(2026, 12, 1)), isTrue);
      expect(SeasonalThemes.christmas.activeOn(DateTime(2027, 1, 3)), isTrue);
      expect(SeasonalThemes.christmas.activeOn(DateTime(2026, 11, 14)), isFalse);
      expect(SeasonalThemes.christmas.activeOn(DateTime(2027, 1, 6)), isFalse);
    });

    test('active picks the theme for the date and returns null otherwise', () {
      expect(SeasonalThemes.active(DateTime(2026, 10, 20))?.id, 'halloween');
      expect(SeasonalThemes.active(DateTime(2026, 12, 25))?.id, 'christmas');
      expect(SeasonalThemes.active(DateTime(2026, 4, 10)), isNull);
    });

    test('keyword matching is case-insensitive', () {
      expect(SeasonalThemes.christmas.matchesText('A Very Merry CHRISTMAS Movie'), isTrue);
      expect(SeasonalThemes.christmas.matchesText('Space Opera'), isFalse);
    });
  });

  group('formatUpdatedAgo', () {
    final now = DateTime(2026, 12, 1, 20, 0);
    test('covers each range', () {
      expect(formatUpdatedAgo(null, now), 'Not updated yet');
      expect(formatUpdatedAgo(now, now), 'Updated just now');
      expect(formatUpdatedAgo(now.subtract(const Duration(minutes: 2)), now), 'Updated 2 min ago');
      expect(formatUpdatedAgo(now.subtract(const Duration(hours: 3)), now), 'Updated 3 h ago');
      expect(formatUpdatedAgo(now.subtract(const Duration(hours: 30)), now), 'Updated yesterday');
      expect(formatUpdatedAgo(now.subtract(const Duration(days: 5)), now), 'Updated 5 days ago');
    });

    test('a timestamp in the future still reads as just now', () {
      expect(formatUpdatedAgo(now.add(const Duration(minutes: 5)), now), 'Updated just now');
    });
  });

  group('widgets', () {
    testWidgets('SourceStatusStrip shows each source and retries the unreachable one', (tester) async {
      String? retried;
      await tester.pumpWidget(
        _host(
          SourceStatusStrip(
            statuses: const [
              CatalogSourceStatus(id: 'a', name: 'Library A', state: CatalogSourceState.ready),
              CatalogSourceStatus(id: 'b', name: 'Library B', state: CatalogSourceState.updating),
              CatalogSourceStatus(id: 'c', name: 'Library C', state: CatalogSourceState.unreachable),
            ],
            onRetry: (id) => retried = id,
          ),
        ),
      );
      expect(find.textContaining('Library A'), findsOneWidget);
      expect(find.textContaining('Library B'), findsOneWidget);
      await tester.tap(find.textContaining('Library C'));
      expect(retried, 'c');
    });

    testWidgets('SeasonalBanner wires Shuffle, Open and Change theme', (tester) async {
      final calls = <String>[];
      await tester.pumpWidget(
        _host(
          SeasonalBanner(
            theme: SeasonalThemes.christmas,
            shuffleLabel: 'Shuffle a holiday movie',
            onShuffle: () => calls.add('shuffle'),
            onOpen: () => calls.add('open'),
            onChangeTheme: () => calls.add('change'),
          ),
        ),
      );
      expect(find.text('Christmas & Holiday'), findsOneWidget);
      await tester.tap(find.text('Shuffle a holiday movie'));
      await tester.tap(find.text('Open collection'));
      await tester.tap(find.text('Change theme'));
      expect(calls, ['shuffle', 'open', 'change']);
    });

    testWidgets('GenreShuffleChips reports the tapped genre', (tester) async {
      String? picked;
      await tester.pumpWidget(
        _host(
          GenreShuffleChips(
            genres: const ['Christmas', 'Horror'],
            onShuffle: (genre) => picked = genre,
          ),
        ),
      );
      await tester.tap(find.text('Horror'));
      expect(picked, 'Horror');
    });
  });
}
