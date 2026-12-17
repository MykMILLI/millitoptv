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

  /// Why the last check failed, in plain words, for the troubleshooting hint.
  String lastFailure = '';

  /// The address of the page asking, which the agent must allow.
  String get pageOrigin => kIsWeb ? Uri.base.origin : '';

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
      if (response.statusCode == 403) {
        version = null;
        lastFailure =
            'The agent is running but does not accept this page\'s address '
            '($pageOrigin). Add it on its own line in origins.txt in the '
            'agent\'s folder, then restart the agent.';
        return false;
      }
      if (response.statusCode != 200) {
        version = null;
        lastFailure = 'The agent answered with status ${response.statusCode}.';
        return false;
      }
      final data = jsonDecode(response.body);
      if (data is! Map || data['agent'] != 'millitop-pc-agent') {
        version = null;
        lastFailure = 'Something answered on port 47831 but it is not the agent.';
        return false;
      }
      version = data['version']?.toString() ?? '1';
      keepAwakeOn = data['keepAwake'] == true;
      lastFailure = '';
      return true;
    } catch (error) {
      version = null;
      lastFailure = error is TimeoutException
          ? 'No answer within 2 seconds.'
          : 'The browser could not reach the agent (it is not running, or the '
                'browser blocked the request).';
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
