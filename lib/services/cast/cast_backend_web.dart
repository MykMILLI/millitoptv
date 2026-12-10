import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'cast_models.dart';

/// Browser build: Cast through Chrome's built-in sender (web/cast_web.js).
CastBackend createCastBackend() => _WebCastBackend();

extension type _Shim._(JSObject _) implements JSObject {
  external JSBoolean supported();
  external JSPromise<JSBoolean> ready();
  external JSString error();
  external JSBoolean connected();
  external JSString deviceName();
  external void onConnection(JSFunction callback);
  external void onRemote(JSFunction callback);
  external JSPromise<JSString> requestSession();
  external JSPromise<JSString> load(JSObject options);
  external JSPromise<JSString> play();
  external JSPromise<JSString> pause();
  external JSPromise<JSString> stop();
  external JSPromise<JSString> seek(JSNumber seconds);
  external void setVolume(JSNumber level);
  external void end();
}

_Shim? _findShim() {
  final value = globalContext.getProperty<JSAny?>('millitopCast'.toJS);
  return value == null ? null : _Shim._(value as JSObject);
}

class _WebCastBackend implements CastBackend, NativePickerBackend {
  final _connection = StreamController<bool>.broadcast();
  final _remote = StreamController<CastRemoteState>.broadcast();
  bool _wired = false;
  bool _connected = false;
  String? _name;

  @override
  bool get available => _findShim()?.supported().toDart ?? false;

  @override
  Future<void> initialize() async {
    final shim = _findShim();
    if (shim == null) {
      throw StateError('The Cast script is missing from this page.');
    }
    // The sender script loads from Google; give it a moment, then say why not.
    final ready = await shim.ready().toDart.timeout(
      const Duration(seconds: 10),
      onTimeout: () => false.toJS,
    );
    if (!ready.toDart) {
      final reason = shim.error().toDart;
      throw StateError(reason.isEmpty ? 'The Cast service did not load.' : reason);
    }
    if (_wired) {
      return;
    }
    _wired = true;
    shim.onConnection(
      ((JSBoolean connected, JSString name) {
        _connected = connected.toDart;
        _name = _connected ? name.toDart : null;
        _connection.add(_connected);
      }).toJS,
    );
    shim.onRemote(
      ((JSString state, JSNumber seconds) {
        _remote.add(
          CastRemoteState(
            playback: _playback(state.toDart),
            position: Duration(milliseconds: (seconds.toDartDouble * 1000).round()),
          ),
        );
      }).toJS,
    );
    _connected = shim.connected().toDart;
    _name = _connected ? shim.deviceName().toDart : null;
  }

  static CastPlayback _playback(String state) => switch (state) {
    'playing' => CastPlayback.playing,
    'paused' => CastPlayback.paused,
    'buffering' => CastPlayback.buffering,
    _ => CastPlayback.idle,
  };

  // The browser shows its own device list, so there is nothing to discover.
  @override
  Stream<List<CastDeviceInfo>> get devices =>
      const Stream<List<CastDeviceInfo>>.empty();
  @override
  Future<void> startDiscovery() async {}
  @override
  Future<void> stopDiscovery() async {}

  @override
  bool get connected => _connected;
  @override
  String? get connectedName => _name;
  @override
  Stream<bool> get connectionChanges => _connection.stream;

  /// [device] is ignored: the person picks the receiver in the browser's
  /// own dialog, which has to open directly from their tap.
  @override
  Future<bool> connect(CastDeviceInfo device) async {
    final shim = _findShim();
    if (shim == null) {
      return false;
    }
    final result = (await shim.requestSession().toDart).toDart;
    // 'cancel' means the person closed the picker.
    return result.isEmpty;
  }

  @override
  Future<void> disconnect() async => _findShim()?.end();

  Future<void> _check(JSPromise<JSString>? call) async {
    if (call == null) {
      throw StateError('Cast is not available.');
    }
    final result = (await call.toDart).toDart;
    if (result.isNotEmpty) {
      throw StateError(result);
    }
  }

  @override
  Future<void> load(
    CastItem item, {
    Duration position = Duration.zero,
    bool autoPlay = true,
    String? contentType,
  }) {
    final options = <String, Object?>{
      'url': item.url,
      'contentType': contentType ?? 'video/mp4',
      'title': item.title,
      'subtitle': item.subtitle,
      'artist': item.artist,
      'album': item.album,
      'poster': item.posterUrl,
      'live': item.live,
      'audioOnly': item.audioOnly,
      'autoPlay': autoPlay,
      'positionSec': position.inMilliseconds / 1000,
      'durationSec': (item.duration?.inMilliseconds ?? 0) / 1000,
    }.jsify()! as JSObject;
    return _check(_findShim()?.load(options));
  }

  @override
  Future<void> play() => _check(_findShim()?.play());
  @override
  Future<void> pause() => _check(_findShim()?.pause());
  @override
  Future<void> stop() => _check(_findShim()?.stop());
  @override
  Future<void> seek(Duration position) =>
      _check(_findShim()?.seek((position.inMilliseconds / 1000).toJS));
  @override
  void setVolume(double volume) => _findShim()?.setVolume(volume.clamp(0.0, 1.0).toJS);

  @override
  Stream<CastRemoteState> get remoteState => _remote.stream;
}
