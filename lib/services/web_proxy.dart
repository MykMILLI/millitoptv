// Same-origin proxy client for the web build.
//
// Browsers block cross-origin requests that lack CORS headers and refuse to
// load http:// media on an https:// page. The native apps never hit either, but
// IPTV providers and their streams do. The dashboard server relays those
// requests (tmp_remote_dashboard/server/stream-proxy.mjs) for devices that
// present a valid device credential. Everything here is a no-op off the web.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

typedef ProxyTokenProvider = Future<String?> Function();

class WebProxy {
  WebProxy._();
  static final instance = WebProxy._();

  static const String _sessionPath = '/api/device/proxy/session';
  static const String _streamPath = '/api/proxy/stream';
  static const Duration _refreshMargin = Duration(minutes: 10);

  /// Supplies the paired device credential used to mint a proxy session.
  ProxyTokenProvider? tokenProvider;

  String? _session;
  DateTime _expiresAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<String?>? _minting;

  /// True when [target] lives on a different origin than the running web app.
  bool needsProxy(Uri target) {
    if (!kIsWeb) {
      return false;
    }
    if (target.scheme != 'http' && target.scheme != 'https') {
      return false;
    }
    return target.origin != Uri.base.origin;
  }

  bool get _sessionFresh =>
      _session != null && _expiresAt.isAfter(DateTime.now().add(_refreshMargin));

  /// Returns a valid proxy session token, minting one when needed.
  Future<String?> ensureSession() {
    if (_sessionFresh) {
      return Future<String?>.value(_session);
    }
    return _minting ??= _mint().whenComplete(() => _minting = null);
  }

  Future<String?> _mint() async {
    final provider = tokenProvider;
    if (provider == null) {
      return _session;
    }
    final token = await provider();
    if (token == null || token.isEmpty) {
      return null;
    }
    final client = http.Client();
    try {
      final response = await client
          .post(
            Uri.parse('${Uri.base.origin}$_sessionPath'),
            headers: <String, String>{'authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        return null;
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final session = data['token'];
      final expires = data['expiresAt'];
      if (session is! String || expires is! int) {
        return null;
      }
      _session = session;
      _expiresAt = DateTime.fromMillisecondsSinceEpoch(expires * 1000);
      return session;
    } on Object {
      return null;
    } finally {
      client.close();
    }
  }

  /// Where an HTTP request for [target] should really go, plus the headers the
  /// proxy needs. Same-origin and non-HTTP targets are returned untouched.
  Future<({Uri uri, Map<String, String> headers})> route(Uri target) async {
    const direct = <String, String>{};
    if (!needsProxy(target)) {
      return (uri: target, headers: direct);
    }
    final session = await ensureSession();
    if (session == null) {
      return (uri: target, headers: direct);
    }
    final uri = Uri.parse(
      '${Uri.base.origin}$_streamPath',
    ).replace(queryParameters: <String, String>{'u': target.toString()});
    return (uri: uri, headers: <String, String>{'x-proxy-session': session});
  }

  /// True while a proxy session is ready to use without waiting.
  bool get hasFreshSession => _sessionFresh;

  /// A URL the browser can load a picture from. Posters and cover art live on
  /// other sites (often plain http), which a web page may not load directly,
  /// so they take the same route as streams. Marked as a picture so a screen
  /// full of posters does not use up the simultaneous-stream limit. Returns
  /// [url] unchanged off the web, for same-origin pictures, or before a
  /// session exists.
  String image(String url) {
    if (!kIsWeb) {
      return url;
    }
    final target = Uri.tryParse(url);
    if (target == null || !needsProxy(target)) {
      return url;
    }
    unawaited(ensureSession());
    final session = _sessionFresh ? _session : null;
    if (session == null) {
      return url;
    }
    return Uri.parse('${Uri.base.origin}$_streamPath')
        .replace(
          queryParameters: <String, String>{
            't': session,
            'u': target.toString(),
            'k': 'img',
          },
        )
        .toString();
  }

  /// A URL the browser's media player can load for [url].
  ///
  /// Media elements cannot send headers, so the session rides in the query.
  /// Xtream-style MPEG-TS live URLs are switched to HLS because browsers cannot
  /// play raw MPEG-TS. Returns [url] unchanged off the web.
  String media(String url) {
    if (!kIsWeb) {
      return url;
    }
    var target = Uri.tryParse(url);
    if (target == null || !needsProxy(target)) {
      return url;
    }
    final liveTs = RegExp(r'^(/live)?/[^/]+/[^/]+/\d+\.ts$');
    if (liveTs.hasMatch(target.path)) {
      target = target.replace(
        path: '${target.path.substring(0, target.path.length - 3)}.m3u8',
      );
    }
    unawaited(ensureSession());
    final session = _session;
    if (session == null) {
      return target.toString();
    }
    return Uri.parse('${Uri.base.origin}$_streamPath')
        .replace(
          queryParameters: <String, String>{
            't': session,
            'u': target.toString(),
          },
        )
        .toString();
  }
}
