import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/redesign/media_player_chrome.dart';

void main() {
  for (final size in const [Size(1280, 720), Size(360, 640), Size(740, 360)]) {
    testWidgets('player chrome centres the transport at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final calls = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaPlayerChrome(
              video: const ColoredBox(color: Colors.black),
              title: 'Series title',
              metadata: 'S2 · E4 · Episode title',
              playing: true,
              position: const Duration(minutes: 31),
              duration: const Duration(minutes: 52),
              volume: 80,
              muted: false,
              speed: 1,
              onPlayPause: () => calls.add('play'),
              onSeek: (_) {},
              onSeekBack: () => calls.add('back'),
              onSeekForward: () => calls.add('forward'),
              onToggleMute: () {},
              onVolumeChanged: (_) {},
              onDescription: () {},
              onSubtitles: () => calls.add('subtitles'),
              onSpeed: () {},
              onSettings: () {},
              onFullscreen: () => calls.add('fullscreen'),
              onBack: () {},
              panel: PlayerSidePanel.none,
              onPanelChanged: (_) {},
              queuePanel: const SizedBox(),
              episodesPanel: const SizedBox(),
              onPreviousEpisode: () {},
              onNextEpisode: () => calls.add('next'),
              seekIntervalSeconds: 10,
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final pause = tester.getCenter(find.byTooltip('Pause'));
      expect((pause.dx - size.width / 2).abs(), lessThan(size.width * .1));
      final bar = tester.getRect(
        find.byKey(const ValueKey('player-bottom-bar')),
      );
      expect(bar.top, greaterThan(pause.dy));
      expect(
        tester.getCenter(find.byTooltip('Seek backward 10s')).dx,
        lessThan(pause.dx),
      );
      expect(
        tester.getCenter(find.byTooltip('Seek forward 10s')).dx,
        greaterThan(pause.dx),
      );
      await tester.tap(find.byTooltip('Pause'));
      await tester.tap(find.byTooltip('Seek backward 10s'));
      await tester.tap(find.byTooltip('Seek forward 10s'));
      await tester.tap(find.byTooltip('Next episode'));
      await tester.ensureVisible(find.byTooltip('Subtitles'));
      await tester.tap(find.byTooltip('Subtitles'));
      expect(calls, ['play', 'back', 'forward', 'next', 'subtitles']);
    });
  }
}
