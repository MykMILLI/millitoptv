import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/screens/live_tv_media_screen.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';
import 'package:millitop_tv/services/playlist_playback.dart';
import 'package:millitop_tv/theme/millitop_visual_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _good = LiveTvSource(
  id: 'good',
  name: 'Good library',
  type: 'm3u',
  m3uUrl: 'https://example.invalid/good.m3u',
);
const _broken = LiveTvSource(
  id: 'broken',
  name: 'Broken library',
  type: 'm3u',
  m3uUrl: 'https://example.invalid/broken.m3u',
);

LiveTvMediaItem _movie(String id, String title, List<String> genres) =>
    LiveTvMediaItem(
      id: id,
      title: title,
      streamUrl: 'https://example.invalid/$id.mp4',
      genres: genres,
      year: 2020,
    );

class _Service extends LiveTvPlaylistService {
  bool brokenFails = true;
  int brokenCalls = 0;

  @override
  Future<List<LiveTvMediaItem>> loadMovies(LiveTvSource source) async {
    if (source.id == 'broken') {
      brokenCalls++;
      if (brokenFails) {
        throw StateError('offline');
      }
      return [
        _movie('late', 'Late Arrival', const ['Drama']),
      ];
    }
    return [
      _movie('xmas-1', 'A Christmas Story', const ['Comedy']),
      _movie('xmas-2', 'Holiday Inn', const ['Musical']),
      _movie('other', 'Space Trip', const ['Sci-Fi', 'Comedy']),
    ];
  }

  @override
  Future<List<LiveTvMediaItem>> loadSeries(LiveTvSource source) async =>
      const [];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Service> open(
    WidgetTester tester, {
    PlaylistSegmentOpener? opener,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final service = _Service();
    await tester.pumpWidget(
      MaterialApp(
        theme: MillitopThemeController.instance.materialTheme,
        home: LiveTvMediaScreen(
          catalogCache: MediaCatalogCache.disabled(),
          profileId: 1,
          loadConfiguredSources: (_) async => [_good, _broken],
          playlistService: service,
          now: () => DateTime(2026, 12, 1),
          playlistSegmentOpener: opener,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return service;
  }

  testWidgets('Home features the season and shuffles its titles', (
    tester,
  ) async {
    String? name;
    List<String> ids = const [];
    await open(
      tester,
      opener: (_, session, __) async {
        name = session.playlistName;
        ids = session.entries.map((entry) => entry.item.id).toList();
        return const PlaylistPlaybackExit.explicitStop();
      },
    );

    expect(find.byKey(const ValueKey('media-seasonal-banner')), findsOneWidget);
    expect(find.text('Christmas & Holiday'), findsWidgets);
    await tester.tap(find.text('Shuffle a christmas movie'));
    await tester.pumpAndSettle();
    expect(name, 'Christmas');
    expect(ids.toSet(), {'xmas-1', 'xmas-2'});

    // Most common genre first; tapping it shuffles that genre.
    expect(find.byKey(const ValueKey('media-genre-shuffle')), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('media-genre-shuffle')),
        matching: find.text('Comedy'),
      ),
    );
    await tester.pumpAndSettle();
    expect(name, 'Comedy');
    expect(ids.toSet(), {'xmas-1', 'other'});
  });

  testWidgets('one unreachable source shows Retry and reloads only itself', (
    tester,
  ) async {
    final service = await open(tester);
    final strip = find.byKey(const ValueKey('media-source-status'));
    expect(strip, findsOneWidget);
    expect(find.text('Good library · Ready'), findsOneWidget);
    expect(find.text('Broken library · Can’t reach · Retry'), findsOneWidget);
    expect(find.text('A Christmas Story'), findsWidgets);

    service.brokenFails = false;
    final callsBefore = service.brokenCalls;
    await tester.tap(find.text('Broken library · Can’t reach · Retry'));
    await tester.pumpAndSettle();
    expect(service.brokenCalls, callsBefore + 1);
    expect(find.text('Broken library · Ready'), findsOneWidget);
    expect(find.byKey(const Key('catalog-loading-modal')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('redesigned Home fits a phone with the banner showing', (
    tester,
  ) async {
    await open(tester);
    tester.view.physicalSize = const Size(360, 740);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('media-seasonal-banner')), findsOneWidget);
    expect(find.text('Shuffle'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1440, 1400), Size(390, 844)]) {
    testWidgets('title detail shows metadata, collections and more like this '
        'at $size', (tester) async {
      await open(tester);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final home = find
          .descendant(
            of: find.byKey(const ValueKey('media-home')),
            matching: find.byType(Scrollable),
          )
          .first;
      for (
        var i = 0;
        i < 20 && find.text('A Christmas Story').evaluate().isEmpty;
        i++
      ) {
        await tester.drag(home, const Offset(0, -300));
        await tester.pumpAndSettle();
      }
      final card = find.text('A Christmas Story').first;
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(card);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('media-detail-hero')), findsOneWidget);
      expect(find.byKey(const ValueKey('media-detail-play')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('media-detail-meta')))
            .data,
        contains('2020'),
      );
      final panel = find.byKey(const ValueKey('media-detail-metadata'));
      await tester.ensureVisible(panel);
      expect(
        find.descendant(of: panel, matching: find.text('Comedy')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panel, matching: find.text('Good library')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('media-detail-collections')),
          matching: find.text('Christmas & Holiday'),
        ),
        findsOneWidget,
      );
      final more = find.byKey(const ValueKey('media-detail-more-like-this'));
      for (var i = 0; i < 20 && more.evaluate().isEmpty; i++) {
        await tester.drag(
          find.byKey(const ValueKey('media-detail-metadata')),
          const Offset(0, -300),
        );
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: more, matching: find.text('Space Trip')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.descendant(of: more, matching: find.text('Space Trip')),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('media-detail-hero')),
          matching: find.text('Space Trip'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Change theme can hide the banner and it stays hidden', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Change theme'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('seasonal-choice-off')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('media-seasonal-banner')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('media.seasonal_theme.1'), 'off');

    await tester.pumpWidget(const SizedBox.shrink());
    await open(tester);
    expect(find.byKey(const ValueKey('media-seasonal-banner')), findsNothing);
    expect(
      find.byKey(const ValueKey('media-seasonal-restore')),
      findsOneWidget,
    );
  });
}
