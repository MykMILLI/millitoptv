import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import 'web_fullscreen.dart';

/// Whether the app window (desktop) or page (web) is fullscreen right now.
///
/// The desktop app starts fullscreen, so players read this when they open
/// instead of assuming a windowed start; otherwise the first Fullscreen press
/// does nothing and closing the player drops the app out of fullscreen.
Future<bool> currentWindowFullscreen() async {
  if (kIsWeb) {
    return isBrowserFullscreen();
  }
  if (defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS) {
    try {
      return await windowManager.isFullScreen();
    } catch (_) {}
  }
  return false;
}
