import 'package:flutter/widgets.dart';

/// Bounds TV chrome using the logical viewport without changing display density
/// or the existing phone/desktop layout policy.
class LiveTvViewportLayout {
  const LiveTvViewportLayout({
    required this.controlsMaxHeight,
    required this.channelRailWidth,
  });

  final double controlsMaxHeight;
  final double channelRailWidth;

  factory LiveTvViewportLayout.resolve(
    Size viewport, {
    required bool isAndroidTv,
  }) {
    if (isAndroidTv) {
      return LiveTvViewportLayout(
        controlsMaxHeight: (viewport.height * 0.22)
            .clamp(88.0, 144.0)
            .toDouble(),
        channelRailWidth: (viewport.width * 0.30)
            .clamp(240.0, 340.0)
            .toDouble(),
      );
    }
    final compact = viewport.width < 900;
    final shortScreen = viewport.height < 500;
    return LiveTvViewportLayout(
      controlsMaxHeight: compact
          ? (shortScreen ? 80.0 : 160.0)
          : double.infinity,
      channelRailWidth: 470.0,
    );
  }
}
