import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/widgets/global_pip_overlay.dart';
import 'package:millitop_tv/widgets/tv_input_scope.dart';
import 'package:millitop_tv/screens/playlists_screen.dart';
import 'package:millitop_tv/services/global_playlists.dart';
import 'package:millitop_tv/services/playlist_hub.dart';

class PreviewProbe extends StatefulWidget {
  const PreviewProbe({super.key, required this.created});
  final VoidCallback created;
  @override
  State<PreviewProbe> createState() => _PreviewProbeState();
}

class _PreviewProbeState extends State<PreviewProbe> {
  @override
  void initState() {
    super.initState();
    widget.created();
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}

class PipHarness extends StatefulWidget {
  const PipHarness({super.key});
  @override
  State<PipHarness> createState() => PipHarnessState();
}

class PipHarnessState extends State<PipHarness> {
  final navigator = GlobalKey<NavigatorState>();
  bool visible = true, expanded = false;
  int created = 0, closed = 0, paused = 0;
  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    builder: (_, child) => TvInputScope(
      enabled: true,
      child: CornerPipOverlay(
        title: 'Playing channel',
        preview: visible && !expanded
            ? PreviewProbe(
                key: const ValueKey('probe'),
                created: () => created++,
              )
            : null,
        onPlayPause: () async {
          paused++;
        },
        onClose: () async {
          setState(() {
            visible = false;
            closed++;
          });
        },
        onExpand: () async {
          setState(() => expanded = true);
          try {
            await navigator.currentState!.push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Expanded playback')),
              ),
            );
          } finally {
            if (mounted) {
              setState(() => expanded = false);
            }
          }
        },
        child: child!,
      ),
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: FilledButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Other app screen')),
            ),
          ),
          child: const Text('Navigate'),
        ),
      ),
    ),
  );
}

const item = HubItem(
  type: HubMediaType.movie,
  sourceId: 'source',
  id: 'movie',
  title: 'Discovery title',
  sourceName: 'Library',
  payload: {},
);

class SnapshotRepository extends PlaylistHubRepository {
  @override
  Future<HubSnapshot> load(int profile) async => HubSnapshot(
    favorites: const [item],
    recent: const [item],
    playlists: [
      HubPlaylist(
        id: 'saved',
        name: 'Saved test collection',
        items: const [item],
        updatedAtUtc: DateTime.utc(2026),
      ),
    ],
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  Future<GlobalKey<PipHarnessState>> mount(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey<PipHarnessState>();
    await tester.pumpWidget(PipHarness(key: key));
    await tester.pumpAndSettle();
    return key;
  }

  Future<void> controls(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
  }

  testWidgets('PiP survives app route navigation without recreating preview', (
    tester,
  ) async {
    final key = await mount(tester);
    expect(key.currentState!.created, 1);
    await tester.tap(find.text('Navigate'));
    await tester.pumpAndSettle();
    expect(find.text('Other app screen'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-pip-position')), findsOneWidget);
    expect(key.currentState!.created, 1);
    await controls(tester);
    await tester.tap(find.byKey(const ValueKey('pip-close')));
    await tester.pumpAndSettle();
    expect(key.currentState!.closed, 1);
    expect(find.byKey(const ValueKey('global-pip-position')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('all four corners retain the same compact preview', (
    tester,
  ) async {
    final key = await mount(tester);
    for (final corner in PipCorner.values) {
      await controls(tester);
      await tester.tap(find.byKey(const ValueKey('pip-move')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('pip-corner-${corner.name}')));
      await tester.pumpAndSettle();
      final bounds = tester.getRect(
        find.byKey(const ValueKey('global-pip-position')),
      );
      expect(bounds.width, lessThanOrEqualTo(300));
      expect(bounds.height, lessThanOrEqualTo(170));
      expect(
        bounds.left < 480,
        corner == PipCorner.topLeft || corner == PipCorner.bottomLeft,
      );
      expect(
        bounds.top < 270,
        corner == PipCorner.topLeft || corner == PipCorner.topRight,
      );
      expect(key.currentState!.created, 1);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'PiP expansion returns to the selected corner and Close stays closed',
    (tester) async {
      final key = await mount(tester);
      await controls(tester);
      await tester.tap(find.byKey(const ValueKey('pip-expand')));
      await tester.pumpAndSettle();
      expect(find.text('Expanded playback'), findsOneWidget);
      expect(find.byKey(const ValueKey('global-pip-position')), findsNothing);
      key.currentState!.navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global-pip-position')), findsOneWidget);
      await controls(tester);
      await tester.tap(find.byKey(const ValueKey('pip-close')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Navigate'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('global-pip-position')), findsNothing);
      expect(key.currentState!.closed, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final view in [PlaylistHubView.discover, PlaylistHubView.playlists]) {
    testWidgets('$view separates discovery items from playlist collections', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: PlaylistsScreen(
            profileId: 1,
            view: view,
            repository: SnapshotRepository(),
            onOpenItem: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (view == PlaylistHubView.discover) {
        expect(find.text('Discover'), findsWidgets);
        expect(find.text('Saved playlists'), findsNothing);
        expect(find.text('Saved test collection'), findsNothing);
        expect(find.text('New playlist'), findsNothing);
        expect(find.text('Recently enjoyed'), findsOneWidget);
      } else {
        expect(find.text('Playlist'), findsWidgets);
        expect(find.text('Saved playlists'), findsOneWidget);
        expect(find.text('Saved test collection'), findsOneWidget);
        expect(find.text('For you'), findsNothing);
        expect(find.text('Recently enjoyed'), findsNothing);
        expect(find.textContaining('Favorites ('), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
