import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

/// Talks to the Millitop PC Agent: a small program installed on the viewer's
/// own Windows PC that can turn the display off, lock it and keep it awake,
/// which a web page cannot do. It listens only on 127.0.0.1 and only answers
/// this app's web address. Used by the web app only; the Windows app does these
/// things itself.
class PcAgent {
  PcAgent._();
  static final PcAgent instance = PcAgent._();

  static const _base = 'http://127.0.0.1:47831';
  static const _headers = {
    'X-Millitop-Agent': '1',
    'Content-Type': 'application/json',
  };
  static const assetPath = 'assets/assets/agent/MillitopPcAgent-Windows.zip';

  /// What the agent last reported, or null when it was not reachable.
  String? version;
  bool keepAwakeOn = false;

  bool get connected => version != null;

  /// True when this build can use an agent at all.
  bool get supported => kIsWeb;

  /// Asks the agent whether it is running. Never throws.
  Future<bool> check() async {
    if (!supported) {
      return false;
    }
    try {
      final response = await http
          .get(Uri.parse('$_base/status'), headers: _headers)
          .timeout(const Duration(seconds: 2));
      if (response.statusCode != 200) {
        version = null;
        return false;
      }
      final data = jsonDecode(response.body);
      if (data is! Map || data['agent'] != 'millitop-pc-agent') {
        version = null;
        return false;
      }
      version = data['version']?.toString() ?? '1';
      keepAwakeOn = data['keepAwake'] == true;
      return true;
    } catch (_) {
      version = null;
      return false;
    }
  }

  Future<void> _post(String path, [Map<String, dynamic>? body]) async {
    final response = await http
        .post(
          Uri.parse('$_base$path'),
          headers: _headers,
          body: jsonEncode(body ?? const <String, dynamic>{}),
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      String detail = '';
      try {
        detail = (jsonDecode(response.body) as Map)['error']?.toString() ?? '';
      } catch (_) {}
      throw StateError(
        detail.isEmpty ? 'The PC agent said no (${response.statusCode}).' : detail,
      );
    }
  }

  /// Turns the display off now, or after [delay].
  Future<void> screenOff({Duration delay = Duration.zero}) =>
      _post('/screen-off', {'delaySeconds': delay.inSeconds});

  Future<void> cancelScreenOff() => _post('/cancel');

  Future<void> lock() => _post('/lock');

  Future<void> keepAwake(bool on) async {
    await _post('/keep-awake', {'on': on});
    keepAwakeOn = on;
  }
}
