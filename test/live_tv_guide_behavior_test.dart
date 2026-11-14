import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/screens/live_tv_screen.dart';
import 'package:millitop_tv/services/live_tv_epg.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/theme/millitop_visual_theme.dart';

LiveTvChannel _channel(int index, {String? sourceId}) => LiveTvChannel(
  title: 'Channel $index',
  streamUrl: 'https://example.invalid/stream/$index.m3u8',
  sourceId: sourceId ?? 'source-a',
);

Future<void> _openGuideDialog(
  WidgetTester tester, {
  required List<LiveTvChannel> channels,
  required LiveTvChannel selected,
  required List<LiveTvProgram> Function(LiveTvChannel channel)
  programsForChannel,
  required bool Function(LiveTvChannel channel) isEpgLoadingForChannel,
  required String? Function(LiveTvChannel channel) epgErrorForChannel,
  ValueNotifier<LiveTvChannel?>? picked,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: MillitopThemeController.instance.materialTheme,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                final value = await showDialog<LiveTvChannel>(
                  context: context,
                  builder: (_) => LiveTvGuideDialog(
                    channels: channels,
                    selected: selected,
                    scopeLabel: 'All sources · All channels · All categories',
                    programsForChannel: programsForChannel,
                    isEpgLoadingForChannel: isEpgLoadingForChannel,
                    epgErrorForChannel: epgErrorForChannel,
                  ),
                );
                picked?.value = value;
              },
              child: const Text('Open guide'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open guide'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 320));
}

void main() {
  testWidgets('guide rows appear while EPG loading is pending', (tester) async {
    final channels = [
      _channel(1, sourceId: 'source-a'),
      _channel(2, sourceId: 'source-b'),
    ];
    await _openGuideDialog(
      tester,
      channels: channels,
      selected: channels.first,
      programsForChannel: (_) => const [],
      isEpgLoadingForChannel: (channel) => channel.sourceId == 'source-a',
      epgErrorForChannel: (_) => null,
    );

    expect(find.text('EPG Guide'), findsOneWidget);
    expect(find.text('Channel 1'), findsOneWidget);
    expect(find.text('Channel 2'), findsOneWidget);
    expect(find.text('Loading program data…'), findsOneWidget);
  });

  testWidgets('channel selection works even when EPG is missing or failed', (
    tester,
  ) async {
    final channels = [_channel(10), _channel(11)];
    final picked = ValueNotifier<LiveTvChannel?>(null);
    await _openGuideDialog(
      tester,
      channels: channels,
      selected: channels.first,
      programsForChannel: (_) => const [],
      isEpgLoadingForChannel: (_) => false,
      epgErrorForChannel: (channel) =>
          channel.title == 'Channel 10' ? 'provider failed' : null,
      picked: picked,
    );

    expect(find.textContaining('Guide unavailable:'), findsOneWidget);
    expect(find.text('No program data yet for this channel'), findsOneWidget);

    await tester.tap(find.text('Channel 11'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));

    expect(picked.value?.title, 'Channel 11');
  });

  testWidgets('guide search filters channels within current scope', (tester) async {
    final channels = [
      _channel(1, sourceId: 'source-a'),
      LiveTvChannel(
        title: 'NBA TV US',
        streamUrl: 'https://example.invalid/stream/nba-tv.m3u8',
        sourceId: 'source-b',
      ),
    ];
    await _openGuideDialog(
      tester,
      channels: channels,
      selected: channels.first,
      programsForChannel: (_) => const [],
      isEpgLoadingForChannel: (_) => false,
      epgErrorForChannel: (_) => null,
    );

    expect(find.text('Channel 1'), findsOneWidget);
    expect(find.text('NBA TV US'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'nba tv');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(find.text('Channel 1'), findsNothing);
    expect(find.text('NBA TV US'), findsOneWidget);
  });

  testWidgets('guide renders large datasets lazily', (tester) async {
    final channels = List.generate(400, _channel);
    await _openGuideDialog(
      tester,
      channels: channels,
      selected: channels.first,
      programsForChannel: (_) => const [],
      isEpgLoadingForChannel: (_) => false,
      epgErrorForChannel: (_) => null,
    );

    expect(find.text('Channel 399'), findsNothing);
    final renderedChannelLabels = find
        .byWidgetPredicate(
          (widget) =>
              widget is Text && (widget.data?.startsWith('Channel ') ?? false),
        )
        .evaluate()
        .length;
    expect(renderedChannelLabels < 80, isTrue);
  });

  test('guide rows filter programs to the active window', () {
    final channel = _channel(7);
    final windowStart = DateTime.utc(2026, 1, 1, 12);
    final windowEnd = windowStart.add(const Duration(hours: 4));
    final rows = buildLiveTvGuideRows(
      channels: [channel],
      windowStartUtc: windowStart,
      windowEndUtc: windowEnd,
      programsForChannel: (_) => [
        LiveTvProgram(
          title: 'Before',
          start: windowStart.subtract(const Duration(hours: 2)),
          end: windowStart.subtract(const Duration(minutes: 1)),
        ),
        LiveTvProgram(
          title: 'Inside',
          start: windowStart.add(const Duration(minutes: 10)),
          end: windowStart.add(const Duration(minutes: 40)),
        ),
        LiveTvProgram(
          title: 'After',
          start: windowEnd.add(const Duration(minutes: 1)),
          end: windowEnd.add(const Duration(hours: 1)),
        ),
      ],
      isEpgLoadingForChannel: (_) => false,
      epgErrorForChannel: (_) => null,
      selected: channel,
    );
    expect(rows.single.programs.map((item) => item.title).toList(), ['Inside']);
  });

  test('stale generation checks and fallback cache bounds are enforced', () {
    expect(liveTvGenerationMatches(5, 5), isTrue);
    expect(liveTvGenerationMatches(4, 5), isFalse);

    final cache = <String, List<LiveTvProgram>>{};
    for (var i = 0; i < 8; i++) {
      upsertLiveTvGuideFallback(
        cache: cache,
        key: 'channel-$i',
        programs: const [],
        maxChannels: 5,
      );
    }
    expect(cache.length, 5);
    expect(cache.containsKey('channel-0'), isFalse);
    expect(cache.containsKey('channel-7'), isTrue);
  });
}
