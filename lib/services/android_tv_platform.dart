import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidTvPlatform {
  AndroidTvPlatform({MethodChannel? channel, bool? androidOverride})
    : _channel = channel ?? const MethodChannel('millitop/android_tv'),
      _androidOverride = androidOverride;

  static final instance = AndroidTvPlatform();
  final MethodChannel _channel;
  final bool? _androidOverride;
  bool _isTv = false;
  bool get isAndroid =>
      _androidOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  bool get isTv => isAndroid && _isTv;
  Future<void>? _initializing;

  Future<void> initialize() => _initializing ??= _initialize();
  Future<void> _initialize() async {
    if (!isAndroid) {
      return;
    }
    try {
      final data = await _channel.invokeMapMethod<String, dynamic>(
        'capabilities',
      );
      _isTv = data?['isTv'] == true;
    } on MissingPluginException {
      _isTv = false;
    } on PlatformException {
      _isTv = false;
    }
  }

  Future<bool> launchEmby() async {
    if (!isTv) {
      return false;
    }
    return await _channel.invokeMethod<bool>('launchEmby') == true;
  }

  Future<bool> openEmbyStore() async {
    if (!isTv) {
      return false;
    }
    return await _channel.invokeMethod<bool>('openEmbyStore') == true;
  }

  Future<bool> openWeb(String url) async {
    if (!isTv) {
      return false;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !const ['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Invalid web-app address.');
    }
    return await _channel.invokeMethod<bool>('openWeb', {'url': url}) == true;
  }
}

bool useNativeEmbyOnTv({required bool isAndroidTv, String? appId}) =>
    isAndroidTv && appId == 'emby';
