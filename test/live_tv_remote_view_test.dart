import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/live_tv_remote_view.dart';

class _Probe extends StatefulWidget {
  final VoidCallback created;
  const _Probe(this.created);
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.created();
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}

class _Harness extends StatefulWidget {
  final bool empty;
  const _Harness({super.key, this.empty = false});
  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final played = <int>[];
  final fullscreen = <bool>[];
  final chrome = <bool>[];
  int builds = 0;
  int created = 0;
  int backs = 0;
  int focused = 0;
  String query = '';
  String mode = 'all';
  Object revision = Object();
  @override
  Widget build(BuildContext context) => LiveTvRemoteView(
    channelCount: widget.empty
        ? 0
        : query.isEmpty
        ? 10000
        : 1,
    initialIndex: 0,
    channelRevision: revision,
    channelAt: (index) {
      builds++;
      return TvRemoteChannel(
        query.isEmpty ? 'Channel $index' : 'HGTV',
        'Test provider',
        playing: index == 0,
      );
    },
    onChannelFocused: (index) => focused = index,
    onChannelSelected: played.add,
    query: query,
    onSearch: (value) => setState(() {
      query = value;
      revision = Object();
    }),
    filters: [
      TvRemoteFilter(
        title: 'Show',
        value: mode,
        options: const [
          (id: 'all', label: 'All channels'),
          (id: 'favorites', label: 'Favorites'),
        ],
        apply: (value) => setState(() {
          mode = value;
          revision = Object();
        }),
      ),
    ],
    moreActions: [TvRemoteAction('Test action', () {})],
    onGuide: () {},
    onBack: () => backs++,
    onPlayPause: () {},
    onFullscreen: fullscreen.add,
    onChromeVisibility: chrome.add,
    video: _Probe(() => created++),
    nowPlaying: 'ABC',
    message: '',
    loading: false,
  );
}

Future<GlobalKey<_HarnessState>> _mount(
  WidgetTester tester, {
  Size size = const Size(960, 540),
  bool empty = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey<_HarnessState>();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: _Harness(key: key, empty: empty),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  for (final size in [
    const Size(960, 540),
    const Size(800, 450),
    const Size(1920, 1080),
  ]) {
    testWidgets('TV toolbar and channel rail fit $size', (tester) async {
      await _mount(tester, size: size);
      for (final key in [
        'tv-search',
        'tv-filters',
        'tv-guide',
        'tv-more',
        'tv-channel-0',
        'tv-watch',
      ]) {
        expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'Browsing does not play; one OK press activates once despite repeats',
    (tester) async {
      final key = await _mount(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(key.currentState!.focused, 1);
      expect(key.currentState!.played, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(key.currentState!.played, [1]);
    },
  );
  testWidgets(
    'Virtual list reaches last of 10000 channels without building all rows',
    (tester) async {
      final key = await _mount(tester);
      expect(key.currentState!.builds, lessThan(100));
      await press(tester, LogicalKeyboardKey.end);
      expect(key.currentState!.focused, 9999);
      expect(
        find.byKey(const ValueKey('tv-channel-9999')).hitTestable(),
        findsOneWidget,
      );
      expect(key.currentState!.builds, lessThan(200));
      expect(key.currentState!.played, isEmpty);
    },
  );
  testWidgets('Remote reaches search and IME submission focuses first result', (
    tester,
  ) async {
    final key = await _mount(tester);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('tv-search')))
          .focusNode!
          .hasFocus,
      isTrue,
    );
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('tv-search-field')), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(
      find.byKey(const ValueKey('tv-search-field')),
      'HGTV',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(key.currentState!.query, 'HGTV');
    expect(find.text('HGTV'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.enter);
    expect(key.currentState!.played, [0]);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Search cancel restores its toolbar focus without changing playback',
    (tester) async {
      final key = await _mount(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.enter);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextButton>(find.byKey(const ValueKey('tv-search')))
            .focusNode!
            .hasFocus,
        isTrue,
      );
      expect(key.currentState!.played, isEmpty);
    },
  );
  testWidgets('Filters are reachable by D-pad and selectable without a mouse', (
    tester,
  ) async {
    final key = await _mount(tester);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('tv-filters')))
          .focusNode!
          .hasFocus,
      isTrue,
    );
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.enter);
    expect(key.currentState!.mode, 'favorites');
    expect(key.currentState!.played, isEmpty);
  });
  testWidgets(
    'Fullscreen preserves video element and returns to highlighted channel',
    (tester) async {
      final key = await _mount(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key.currentState!.fullscreen, [true]);
      final fullscreenSize = tester.getSize(find.byType(_Probe));
      expect(fullscreenSize.width, greaterThan(900));
      expect(fullscreenSize.height, greaterThan(480));
      expect(key.currentState!.created, 1);
      await press(tester, LogicalKeyboardKey.escape);
      expect(key.currentState!.fullscreen, [true, false]);
      expect(key.currentState!.created, 1);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key.currentState!.played, [1]);
    },
  );
  testWidgets('Fullscreen Back hides controls before leaving fullscreen', (
    tester,
  ) async {
    final key = await _mount(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.enter);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('tv-pause')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('tv-pause')), findsNothing);
    expect(key.currentState!.fullscreen, [true]);
    await press(tester, LogicalKeyboardKey.escape);
    expect(key.currentState!.fullscreen, [true, false]);
  });
  testWidgets('Empty catalog still allows remote access to search', (
    tester,
  ) async {
    await _mount(tester, empty: true);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('tv-search-field')), findsOneWidget);
  });
  testWidgets(
    'Fullscreen chrome hides after idle and reappears on remote input',
    (tester) async {
      final key = await _mount(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key.currentState!.chrome.last, isFalse);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key.currentState!.chrome.last, isTrue);
      expect(find.byKey(const ValueKey('tv-pause')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(key.currentState!.chrome.last, isFalse);
      expect(find.byKey(const ValueKey('tv-pause')), findsNothing);
      await press(tester, LogicalKeyboardKey.enter);
      expect(key.currentState!.chrome.last, isTrue);
      expect(key.currentState!.created, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('Back from main TV view invokes return-home once', (
    tester,
  ) async {
    final key = await _mount(tester);
    await press(tester, LogicalKeyboardKey.escape);
    expect(key.currentState!.backs, 1);
  });
}
