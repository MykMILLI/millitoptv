import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'app_log.dart';
// ignore: unused_import
import 'mpv_property_access.dart';

/// Detailed, reviewable playback logging: one session per opened stream.
///
/// Everything is sent as `playback.diag.*` analytics events, which the
/// dashboard's Playback diagnostics page shows live. Problems (buffering,
/// player errors, stream ended, reconnects) trigger a quick upload so they
/// appear within seconds.
class PlaybackDiagnostics {
  PlaybackDiagnostics._(this._player, this._base);

  final Player _player;
  final Map<String, Object?> _base;
  final _subscriptions = <StreamSubscription<Object?>>[];
  final _opened = DateTime.now();
  Timer? _sampler;

  DateTime? _firstFrameAt;
  DateTime? _bufferingSince;
  int _bufferingEpisodes = 0;
  int _bufferingMs = 0;
  int _reconnects = 0;
  int _mpvMessages = 0;
  double? _minCacheSec;
  double _speedSum = 0;
  int _speedSamples = 0;
  int _sampleCount = 0;
  bool _closed = false;

  /// Starts recording for [player]. [kind] is e.g. `live`, `movie`, `episode`.
  static PlaybackDiagnostics attach(
    Player player, {
    required String kind,
    required String title,
    required String url,
    String sourceId = '',
  }) {
    final uri = Uri.tryParse(url);
    final proxied = url.contains('/api/proxy/stream');
    final target = proxied ? Uri.tryParse(uri?.queryParameters['u'] ?? '') : uri;
    final diagnostics = PlaybackDiagnostics._(player, {
      'session': '${DateTime.now().millisecondsSinceEpoch}',
      'kind': kind,
      'title': title,
      'sourceId': sourceId,
      'host': target?.host ?? '',
      'format': (target?.path ?? '').split('.').last.toLowerCase(),
      'route': proxied ? 'web-relay' : 'direct',
      'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
    });
    diagnostics._start();
    return diagnostics;
  }

  void _event(String name, [Map<String, Object?> props = const {}, bool urgent = false]) {
    AppLog.event('playback.diag.$name', props: {..._base, ...props});
    if (urgent) AppLog.instance.uploadSoon();
  }

  int get _ageMs => DateTime.now().difference(_opened).inMilliseconds;

  void _start() {
    _event('open');
    _subscriptions.add(_player.stream.playing.listen((playing) {
      if (playing && _firstFrameAt == null) {
        _firstFrameAt = DateTime.now();
        _event('started', {'startupMs': _ageMs}, true);
      }
    }));
    _subscriptions.add(_player.stream.buffering.listen((buffering) {
      if (buffering) {
        _bufferingSince ??= DateTime.now();
        return;
      }
      final since = _bufferingSince;
      if (since == null) return;
      _bufferingSince = null;
      final ms = DateTime.now().difference(since).inMilliseconds;
      // Ignore the initial load and blips under half a second.
      if (_firstFrameAt == null || ms < 500) return;
      _bufferingEpisodes++;
      _bufferingMs += ms;
      _event('buffering', {'durationMs': ms, 'episode': _bufferingEpisodes, 'atMs': _ageMs}, true);
    }));
    _subscriptions.add(_player.stream.completed.listen((done) {
      if (done) _event('ended', {'atMs': _ageMs, 'playedMs': _playedMs}, true);
    }));
    _subscriptions.add(_player.stream.error.listen((message) {
      _event('error', {'message': message, 'atMs': _ageMs}, true);
    }));
    // libmpv/ffmpeg network messages (connection reset, HTTP 403/509, EOF...).
    _subscriptions.add(_player.stream.log.listen((log) {
      if (_mpvMessages >= 40) return;
      final level = log.level.toLowerCase();
      if (level != 'warn' && level != 'error' && level != 'fatal') return;
      _mpvMessages++;
      _event('mpv', {'level': level, 'module': log.prefix, 'text': log.text.trim(), 'atMs': _ageMs},
          level != 'warn');
    }));
    if (_player.platform is NativePlayer) {
      _sampler = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_sample()));
    }
  }

  int get _playedMs => _firstFrameAt == null
      ? 0
      : DateTime.now().difference(_firstFrameAt!).inMilliseconds - _bufferingMs;

  Future<double?> _number(String property) async {
    try {
      final platform = _player.platform;
      if (platform is! NativePlayer) return null;
      return double.tryParse((await platform.getProperty(property)).trim());
    } catch (_) {
      return null;
    }
  }

  /// Every 5 s: how many seconds are buffered ahead and how fast data
  /// arrives. Logged every 30 s, or right away when the buffer runs low.
  Future<void> _sample() async {
    if (_closed || _firstFrameAt == null) return;
    final cacheSec = await _number('demuxer-cache-duration');
    final speed = await _number('cache-speed'); // bytes per second
    final bitrate = await _number('video-bitrate');
    if (cacheSec != null) {
      _minCacheSec = _minCacheSec == null ? cacheSec : (cacheSec < _minCacheSec! ? cacheSec : _minCacheSec);
    }
    if (speed != null) {
      _speedSum += speed;
      _speedSamples++;
    }
    _sampleCount++;
    final low = cacheSec != null && cacheSec < 2;
    if (low || _sampleCount % 6 == 0) {
      _event('sample', {
        'cacheSec': cacheSec == null ? null : double.parse(cacheSec.toStringAsFixed(1)),
        'downloadKbps': speed == null ? null : (speed * 8 / 1000).round(),
        'videoKbps': bitrate == null ? null : (bitrate / 1000).round(),
        'atMs': _ageMs,
        'low': low,
      }, low);
    }
  }

  /// The app restarted the stream (after an error, end of stream or stall).
  void noteReconnect(String reason, int attempt) {
    _reconnects++;
    _event('reconnect', {'reason': reason, 'attempt': attempt, 'atMs': _ageMs}, true);
  }

  /// Something the screen decided that is worth seeing in the timeline.
  void note(String what, [Map<String, Object?> details = const {}]) {
    _event('note', {'what': what, ...details, 'atMs': _ageMs}, true);
  }

  void close([String reason = 'closed']) {
    if (_closed) return;
    _closed = true;
    _sampler?.cancel();
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _event('summary', {
      'reason': reason,
      'openMs': _ageMs,
      'startupMs': _firstFrameAt?.difference(_opened).inMilliseconds,
      'playedMs': _playedMs,
      'bufferingEpisodes': _bufferingEpisodes,
      'bufferingMs': _bufferingMs,
      'reconnects': _reconnects,
      'minCacheSec': _minCacheSec == null ? null : double.parse(_minCacheSec!.toStringAsFixed(1)),
      'avgDownloadKbps': _speedSamples == 0 ? null : (_speedSum / _speedSamples * 8 / 1000).round(),
    }, true);
  }
}
