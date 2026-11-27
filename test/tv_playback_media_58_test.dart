import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/services/android_tv_platform.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';
import 'package:millitop_tv/screens/live_tv_media_screen.dart';
import 'package:millitop_tv/widgets/tv_input_scope.dart';
import 'package:millitop_tv/widgets/tv_pip_bar.dart';
import 'package:millitop_tv/widgets/tv_media_title_dialog.dart';

const fast = LiveTvSource(
  id: 'fast',
  name: 'Fast library',
  type: 'm3u',
  m3uUrl: 'https://example.invalid/fast.m3u',
);
const slow = LiveTvSource(
  id: 'slow',
  name: 'Slow library',
  type: 'm3u',
  m3uUrl: 'https://example.invalid/slow.m3u',
);
const movie = LiveTvMediaItem(
  id: 'fast-movie',
  title: 'Fast test movie',
  streamUrl: 'https://example.invalid/movie.mp4',
);

class CatalogService extends LiveTvPlaylistService {
  final pending = Completer<List<LiveTvMediaItem>>();
  @override
  Future<List<LiveTvMediaItem>> loadMovies(LiveTvSource source) =>
      source.id == 'slow' ? pending.future : Future.value([movie]);
  @override
  Future<List<LiveTvMediaItem>> loadSeries(LiveTvSource source) =>
      Future.value([]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('millitop/android_tv'),
          (call) async => <String, Object>{'isTv': true},
        );
    await AndroidTvPlatform.instance.initialize();
    expect(AndroidTvPlatform.instance.isTv, isTrue);
  });
  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('millitop/android_tv'),
          null,
        );
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final key in [
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  ]) {
    testWidgets('${key.debugName} selects a primary TV title action', (
      tester,
    ) async {
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: TvInputScope(
            enabled: true,
            child: Builder(
              builder: (context) => Scaffold(
                body: FilledButton(
                  onPressed: () async {
                    chosen = await showDialog<String>(
                      context: context,
                      builder: (_) => const TvMediaTitleDialog(
                        title: 'Movie',
                        isSeries: false,
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(chosen, 'play');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('PiP stop and expand are labeled and remotely activatable', (
    tester,
  ) async {
    var stopped = 0;
    var expanded = 0;
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: TvInputScope(
          enabled: true,
          child: Scaffold(
            body: TvPipBar(
              title: 'Channel',
              preview: const ColoredBox(color: Colors.black),
              onExpand: () async {
                expanded++;
              },
              onStop: () async {
                stopped++;
              },
            ),
          ),
        ),
      ),
    );
    final expand = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('tv-pip-expand')),
    );
    expand.onPressed!();
    await tester.pumpAndSettle();
    expect(expanded, 1);
    final stopFocus = find
        .descendant(
          of: find.byKey(const ValueKey('tv-pip-stop')),
          matching: find.byType(Focus),
        )
        .first;
    Focus.of(
      tester.element(
        find.descendant(of: stopFocus, matching: find.byType(Text)).first,
      ),
    ).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(stopped, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'TV usable source is interactive while another source is pending',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = CatalogService();
      await tester.pumpWidget(
        MaterialApp(
          home: TvInputScope(
            enabled: true,
            child: LiveTvMediaScreen(
              profileId: 1,
              catalogCache: MediaCatalogCache.disabled(),
              playlistService: service,
              loadConfiguredSources: (_) async => [fast, slow],
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(service.pending.isCompleted, isFalse);
      expect(find.byKey(const Key('catalog-loading-modal')), findsNothing);
      final card = find
          .byKey(const ValueKey('media-home-card-item-fast-movie'))
          .first;
      expect(card, findsOneWidget);
      await tester.ensureVisible(card);
      await tester.pump();
      final focus = find
          .descendant(of: card, matching: find.byType(Focus))
          .first;
      Focus.of(
        tester.element(
          find.descendant(of: focus, matching: find.byType(Text)).first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('tv-media-title-dialog')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('tv-media-primary-action')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      service.pending.complete([]);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
