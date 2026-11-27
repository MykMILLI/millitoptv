import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/live_tv_viewport_layout.dart';

void main() {
  test(
    'Shield 960x540 logical viewport bounds filters and narrows channel rail',
    () {
      final layout = LiveTvViewportLayout.resolve(
        const Size(960, 540),
        isAndroidTv: true,
      );
      expect(layout.controlsMaxHeight, closeTo(118.8, 0.01));
      expect(layout.channelRailWidth, closeTo(288, 0.01));
      expect(layout.controlsMaxHeight.isFinite, isTrue);
      expect(540 - 98 - layout.controlsMaxHeight, greaterThan(300));
      expect(960 - layout.channelRailWidth, greaterThan(650));
    },
  );
  test('large TV viewport still bounds discovery chrome', () {
    final layout = LiveTvViewportLayout.resolve(
      const Size(1920, 1080),
      isAndroidTv: true,
    );
    expect(layout.controlsMaxHeight, 144);
    expect(layout.channelRailWidth, 340);
  });
  test('phone portrait keeps previous discovery height', () {
    final layout = LiveTvViewportLayout.resolve(
      const Size(412, 915),
      isAndroidTv: false,
    );
    expect(layout.controlsMaxHeight, 160);
    expect(layout.channelRailWidth, 470);
  });
  test('short phone landscape keeps previous discovery height', () {
    final layout = LiveTvViewportLayout.resolve(
      const Size(740, 360),
      isAndroidTv: false,
    );
    expect(layout.controlsMaxHeight, 80);
  });
  test('non-TV desktop layout remains unchanged', () {
    final layout = LiveTvViewportLayout.resolve(
      const Size(960, 540),
      isAndroidTv: false,
    );
    expect(layout.controlsMaxHeight, double.infinity);
    expect(layout.channelRailWidth, 470);
  });
}
