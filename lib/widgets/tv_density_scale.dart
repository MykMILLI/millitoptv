import 'package:flutter/material.dart';

import '../services/android_tv_platform.dart';

/// Keeps the layout the same size on every TV.
///
/// Android TV reports a 1080p screen as 960 x 540 logical pixels (it counts it
/// at 2x density), so a layout built for roughly 1280 to 1920 pixels wide comes
/// out about twice too large and covers things. This lays the app out at a
/// sensible width instead and scales the result to the real screen, so
/// everything keeps its proportions. 4K screens that report a very wide area
/// are scaled the other way. Phones, tablets, the web and desktop are not
/// touched.
class TvDensityScale extends StatelessWidget {
  const TvDensityScale({
    super.key,
    required this.child,
    this.enabled,
    this.minLayoutWidth = defaultMinLayoutWidth,
    this.maxLayoutWidth = defaultMaxLayoutWidth,
  });

  static const double defaultMinLayoutWidth = 1280;
  static const double defaultMaxLayoutWidth = 1920;

  final Widget child;

  /// Forces the scale on or off. Null follows whether this is an Android TV.
  final bool? enabled;
  final double minLayoutWidth;
  final double maxLayoutWidth;

  /// How much the laid-out UI is scaled to fit a screen [width] logical pixels
  /// wide. Below 1 shrinks the UI, above 1 grows it, 1 leaves it alone.
  static double scaleFor(
    double width, {
    double minLayoutWidth = defaultMinLayoutWidth,
    double maxLayoutWidth = defaultMaxLayoutWidth,
  }) {
    if (!width.isFinite || width <= 0) return 1;
    final target = width.clamp(minLayoutWidth, maxLayoutWidth).toDouble();
    return width / target;
  }

  @override
  Widget build(BuildContext context) {
    if (!(enabled ?? AndroidTvPlatform.instance.isTv)) return child;
    final media = MediaQuery.of(context);
    final scale = scaleFor(
      media.size.width,
      minLayoutWidth: minLayoutWidth,
      maxLayoutWidth: maxLayoutWidth,
    );
    if ((scale - 1).abs() < 0.02) return child;
    final inner = Size(media.size.width / scale, media.size.height / scale);
    return SizedBox(
      width: media.size.width,
      height: media.size.height,
      child: Transform.scale(
        scale: scale,
        alignment: Alignment.topLeft,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: inner.width,
          maxWidth: inner.width,
          minHeight: inner.height,
          maxHeight: inner.height,
          child: MediaQuery(
            data: media.copyWith(
              size: inner,
              devicePixelRatio: media.devicePixelRatio * scale,
              padding: media.padding / scale,
              viewPadding: media.viewPadding / scale,
              viewInsets: media.viewInsets / scale,
              systemGestureInsets: media.systemGestureInsets / scale,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
