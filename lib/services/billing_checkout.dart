import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'billing_models.dart';
import 'device_connection.dart';

typedef BillingExternalLauncher = Future<bool> Function(Uri uri);

abstract class BillingCheckout {
  Future<bool> open(Uri uri);
  Future<void> restore();
}

class SystemBillingCheckout implements BillingCheckout {
  SystemBillingCheckout({BillingExternalLauncher? externalLauncher})
    : _externalLauncher = externalLauncher ?? _launch;
  final BillingExternalLauncher _externalLauncher;
  bool? _fullscreen, _topmost;

  static Future<bool> _launch(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);
  bool get _desktop =>
      !kIsWeb &&
      const [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);

  @override
  Future<bool> open(Uri uri) async {
    verifiedSquareCheckout(uri.toString());
    DeviceConnection.instance.setMediaActive('square-checkout', true);
    try {
      if (_desktop) {
        _fullscreen = await windowManager.isFullScreen();
        _topmost = await windowManager.isAlwaysOnTop();
        await windowManager.setAlwaysOnTop(false);
        await windowManager.setFullScreen(false);
      }
      final launched = await _externalLauncher(uri);
      if (!launched) {
        await restore();
      }
      return launched;
    } catch (_) {
      await restore();
      rethrow;
    }
  }

  @override
  Future<void> restore() async {
    final fullscreen = _fullscreen, topmost = _topmost;
    _fullscreen = null;
    _topmost = null;
    try {
      if (_desktop) {
        if (fullscreen != null) {
          await windowManager.setFullScreen(fullscreen);
        }
        if (topmost != null) {
          await windowManager.setAlwaysOnTop(topmost);
        }
      }
    } finally {
      DeviceConnection.instance.setMediaActive('square-checkout', false);
    }
  }
}
