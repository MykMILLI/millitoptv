import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_log.dart';
import '../watch_party/watch_party_service.dart';
import 'cast_backend.dart';

export 'cast_models.dart';

/// What to send to the receiver: one item, or a queue starting at
/// [startIndex].
class CastRequest {
  const CastRequest({
    required this.items,
    this.startIndex = 0,
    this.position = Duration.zero,
  });

  final List<CastItem> items;
  final int startIndex;
  final Duration position;
}

/// Casting for the whole app.
///
/// Every screen shows the same [CastButton]; this service owns the session.
/// Once a receiver is connected, whatever starts playing on this device
/// (next channel, next episode, next song) follows to the receiver and the
/// local player is paused, like any other Cast sender.
class CastService extends ChangeNotifier {
  CastService._({CastBackend? backend}) : _backend = backend ?? createCastBackend();

  static final CastService instance = CastService._();

  @visibleForTesting
  factory CastService.forTesting(CastBackend backend) =>
      CastService._(backend: backend);

  static const _channel = MethodChannel('millitop/android_tv');

  final CastBackend _backend;
  Future<void>? _starting;
  String? _initError;
  bool _localNetworkDenied = false;
  bool _enabled = false;
  bool _connected = false;
  String? _deviceName;
  String? _error;
  bool _busy = false;
  List<CastItem> _queue = const [];
  int _index = 0;
  CastRemoteState _remote = const CastRemoteState();
  DateTime _loadedAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _followedIdentity;
  bool _userStopped = false;
  StreamSubscription<bool>? _connectionSub;
  StreamSubscription<CastRemoteState>? _remoteSub;
  StreamSubscription<List<CastDeviceInfo>>? _deviceSub;
  List<CastDeviceInfo> _lastDevices = const [];

  /// Position ticks live apart from the rest of the state so only the
  /// controller sheet rebuilds every second.
  final ValueNotifier<Duration> position = ValueNotifier(Duration.zero);

  /// True once the Cast service has started and can send to a receiver.
  bool get enabled => _enabled;

  /// True when this device could cast, so the button is shown. It stays
  /// visible if starting failed: tapping it tries again and says why not,
  /// instead of the button silently being missing.
  bool get supported => _backend.available;

  /// True where the platform shows its own device dialog (the browser).
  bool get usesNativePicker => _backend is NativePickerBackend;

  /// Why Cast could not start, in plain words, or null.
  String? get initError => _initError;
  bool get connected => _connected;
  String? get deviceName => _deviceName;
  String? get error => _error;

  /// True when Android refused local-network access, which stops the phone
  /// from seeing any Cast device.
  bool get localNetworkDenied => _localNetworkDenied;
  bool get busy => _busy;
  CastItem? get current =>
      _queue.isEmpty || _index < 0 || _index >= _queue.length
      ? null
      : _queue[_index];
  bool get hasNext => _index + 1 < _queue.length;
  bool get hasPrevious => _index > 0;
  CastPlayback get playback => _remote.playback;
  Stream<List<CastDeviceInfo>> get devices => _backend.devices;

  /// Devices seen by the current discovery run, so a picker opened late
  /// doesn't start empty.
  List<CastDeviceInfo> get lastDevices => _lastDevices;

  /// Call at startup, and again from the button if it failed. Never throws.
  Future<void> initialize() =>
      _starting ??= _initialize().whenComplete(() => _starting = null);

  /// Starts Cast if it is not running yet. True when it is ready to use.
  Future<bool> ensureReady() async {
    await initialize();
    return _enabled;
  }

  Future<void> _initialize() async {
    if (_enabled || !_backend.available) {
      return;
    }
    try {
      await _backend.initialize();
      _enabled = true;
      _connectionSub = _backend.connectionChanges.listen(_onConnection);
      _remoteSub = _backend.remoteState.listen(_onRemote);
      WatchPartyService.instance.addListener(_followLocalPlayback);
      _initError = null;
      _onConnection(_backend.connected);
      notifyListeners();
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.playback,
        'Cast is not available on this device.',
        error: error,
        details: {'stack': stack.toString().split('\n').first},
      );
      _enabled = false;
      _initError = _describe(error);
      notifyListeners();
    }
  }

  static String _describe(Object error) {
    final text = (error is PlatformException ? error.message : null) ??
        error.toString().replaceFirst(RegExp(r'^[A-Za-z]*(Error|Exception): '), '');
    final clean = text.trim();
    return clean.length > 160 ? '${clean.substring(0, 160)}...' : clean;
  }

  Future<void> startDiscovery() async {
    if (!_enabled) {
      return;
    }
    final denied = !(await _ensureLocalNetwork());
    if (denied != _localNetworkDenied) {
      _localNetworkDenied = denied;
      notifyListeners();
    }
    if (denied) {
      return;
    }
    try {
      _deviceSub ??= _backend.devices.listen((found) => _lastDevices = found);
      await _backend.startDiscovery();
    } catch (error) {
      AppLog.warn(LogCategory.playback, 'Cast discovery failed.', error: error);
    }
  }

  /// Android 17+ asks before an app may talk to devices on the LAN. Earlier
  /// versions (and builds without the native handler) just say yes.
  Future<bool> _ensureLocalNetwork() async {
    try {
      return await _channel.invokeMethod<bool>('requestLocalNetwork') ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  Future<void> stopDiscovery() async {
    if (_enabled) {
      try {
        await _backend.stopDiscovery();
      } catch (_) {}
    }
  }

  /// Connects to [device], then hands over what is playing now (if
  /// anything). Returns false with [error] set when it could not connect.
  Future<bool> connectAndCast(CastDeviceInfo device, {CastRequest? request}) async {
    _setBusy(true);
    _error = null;
    try {
      final started = await _backend.connect(device);
      if (!started) {
        // In the browser the person may simply have closed the dialog.
        _error = usesNativePicker ? null : 'Could not start a session with ${device.name}.';
        return false;
      }
      // The session reports "connected" a moment after it is requested.
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (!_backend.connected) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('Cast session did not connect.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      _deviceName = _backend.connectedName ?? device.name;
      _connected = true;
      notifyListeners();
      return await castNow(request: request);
    } on TimeoutException {
      _error = 'Timed out connecting to ${device.name}.';
      return false;
    } catch (error) {
      AppLog.warn(LogCategory.playback, 'Cast connect failed.', error: error);
      _error = 'Could not connect to ${device.name}.';
      return false;
    } finally {
      _setBusy(false);
    }
  }

  /// Browser: opens the browser's own Cast dialog. Call straight from a tap.
  Future<bool> castWithNativePicker({CastRequest? request}) => connectAndCast(
    const CastDeviceInfo(id: 'browser', name: 'Cast device'),
    request: request,
  );

  /// Sends [request], or whatever this device is playing, to the receiver.
  Future<bool> castNow({CastRequest? request}) async {
    if (!_connected) {
      return false;
    }
    final built = request ?? _requestFromLocalPlayback();
    final playingLocally = WatchPartyService.instance.localMedia;
    if (built == null && playingLocally != null) {
      // Playing something that has no address a TV can fetch (YouTube).
      _error = '"${playingLocally.title}" can\'t be cast from here yet.';
      notifyListeners();
      return false;
    }
    if (built == null || built.items.isEmpty) {
      // Connected with nothing playing: the next thing played follows.
      _followedIdentity = WatchPartyService.instance.localMedia?.identity;
      return true;
    }
    final problem = built.items
        .skip(built.startIndex)
        .map(castabilityProblem)
        .firstWhere((issue) => issue != null, orElse: () => null);
    if (problem != null) {
      _error = problem;
      notifyListeners();
      return false;
    }
    _queue = built.items;
    _index = built.startIndex.clamp(0, built.items.length - 1);
    _followedIdentity = WatchPartyService.instance.localMedia?.identity;
    final ok = await _loadCurrent(position: built.position);
    if (ok) {
      unawaited(_pauseLocal());
    }
    return ok;
  }

  Future<bool> _loadCurrent({Duration position = Duration.zero}) async {
    final item = current;
    if (item == null) {
      return false;
    }
    _setBusy(true);
    try {
      _loadedAt = DateTime.now();
      this.position.value = position;
      await _backend.load(
        item,
        position: item.live ? Duration.zero : position,
        contentType: contentTypeFor(item),
      );
      _error = null;
      notifyListeners();
      return true;
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Cast could not load "${item.title}".',
        error: error,
      );
      _error = 'This couldn\'t be sent to $_deviceName.';
      notifyListeners();
      return false;
    } finally {
      _setBusy(false);
    }
  }

  CastRequest? _requestFromLocalPlayback() {
    final service = WatchPartyService.instance;
    final media = service.localMedia;
    final player = service.localPlayer;
    if (media == null) {
      return null;
    }
    final item = itemFromMedia(media, duration: player?.state.duration);
    if (item == null) {
      return null;
    }
    return CastRequest(
      items: [item],
      position: media.live ? Duration.zero : (player?.state.position ?? Duration.zero),
    );
  }

  /// Maps what the app registered as "playing" to a Cast item, or null when
  /// it has no address a receiver can fetch (for example a YouTube video).
  static CastItem? itemFromMedia(WatchPartyMedia media, {Duration? duration}) {
    final url = media.upstreamUrl?.trim();
    if (url == null || url.isEmpty || media.youtubeId != null) {
      return null;
    }
    return CastItem(
      url: media.live ? _liveStreamUrl(url) : url,
      title: media.title,
      subtitle: media.subtitle,
      artist: media.audioOnly ? media.subtitle : null,
      posterUrl: media.posterUrl,
      live: media.live,
      audioOnly: media.audioOnly,
      duration: media.live
          ? null
          : (media.durationMs != null && media.durationMs! > 0
                ? Duration(milliseconds: media.durationMs!)
                : (duration != null && duration > Duration.zero ? duration : null)),
    );
  }

  /// A receiver plays HLS, not raw MPEG-TS, so a panel's `.ts` live address
  /// is asked for as `.m3u8` (the same switch the browser build makes).
  static String _liveStreamUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null && RegExp(r'^(/live)?/[^/]+/[^/]+/\d+\.ts$').hasMatch(uri.path)) {
      return uri
          .replace(path: '${uri.path.substring(0, uri.path.length - 3)}.m3u8')
          .toString();
    }
    return url;
  }

  /// Why [item] can't be cast, or null when it can.
  @visibleForTesting
  static String? castabilityProblem(CastItem item) {
    final uri = Uri.tryParse(item.url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      return '"${item.title}" can\'t be cast.';
    }
    final host = uri.host.toLowerCase();
    if (host == 'localhost' || host.startsWith('127.') || host == '::1' || host.endsWith('.local')) {
      return '"${item.title}" is served from this device, so a TV can\'t reach it.';
    }
    return null;
  }

  @visibleForTesting
  static String contentTypeFor(CastItem item) {
    final path = (Uri.tryParse(item.url)?.path ?? '').toLowerCase();
    String? byExtension(String ext) => switch (ext) {
      'm3u8' => 'application/x-mpegURL',
      'mpd' => 'application/dash+xml',
      'mp4' || 'm4v' => 'video/mp4',
      'mkv' => 'video/x-matroska',
      'webm' => 'video/webm',
      'ts' => 'video/mp2t',
      'mp3' => 'audio/mpeg',
      'm4a' => 'audio/mp4',
      'aac' => 'audio/aac',
      'flac' => 'audio/flac',
      'ogg' || 'oga' || 'opus' => 'audio/ogg',
      'wav' => 'audio/wav',
      _ => null,
    };
    final dot = path.lastIndexOf('.');
    final known = dot >= 0 && dot > path.lastIndexOf('/')
        ? byExtension(path.substring(dot + 1))
        : null;
    if (known != null) {
      return known;
    }
    if (item.live) {
      return 'application/x-mpegURL';
    }
    return item.audioOnly ? 'audio/mpeg' : 'video/mp4';
  }

  // Follow-the-session ------------------------------------------------------

  void _followLocalPlayback() {
    if (!_connected) {
      return;
    }
    final media = WatchPartyService.instance.localMedia;
    if (media == null || media.identity == _followedIdentity) {
      return;
    }
    _followedIdentity = media.identity;
    final item = itemFromMedia(media);
    if (item == null) {
      return;
    }
    unawaited(() async {
      _queue = [item];
      _index = 0;
      final ok = await _loadCurrent();
      if (ok) {
        await _pauseLocal();
      }
    }());
  }

  Future<void> _pauseLocal() async {
    try {
      await WatchPartyService.instance.localPlayer?.pause();
    } catch (_) {}
  }

  void _onConnection(bool connected) {
    if (_connected == connected) {
      return;
    }
    _connected = connected;
    if (connected) {
      _deviceName = _backend.connectedName ?? _deviceName;
    } else {
      _deviceName = null;
      _queue = const [];
      _index = 0;
      _remote = const CastRemoteState();
      position.value = Duration.zero;
    }
    notifyListeners();
  }

  void _onRemote(CastRemoteState next) {
    final previous = _remote.playback;
    _remote = next;
    position.value = next.position;
    final wasPlaying =
        previous == CastPlayback.playing || previous == CastPlayback.buffering;
    final settled = DateTime.now().difference(_loadedAt) > const Duration(seconds: 4);
    if (wasPlaying &&
        next.playback == CastPlayback.idle &&
        settled &&
        !_userStopped &&
        current?.live == false) {
      // The receiver finished this item: go to the next one in the queue.
      unawaited(skipNext());
    }
    notifyListeners();
  }

  // Controls ------------------------------------------------------------------

  Future<void> togglePlayPause() async {
    try {
      if (_remote.playback == CastPlayback.playing ||
          _remote.playback == CastPlayback.buffering) {
        await _backend.pause();
      } else {
        await _backend.play();
      }
    } catch (error) {
      AppLog.warn(LogCategory.playback, 'Cast play/pause failed.', error: error);
    }
  }

  Future<void> seekTo(Duration target) async {
    try {
      await _backend.seek(target);
      position.value = target;
    } catch (error) {
      AppLog.warn(LogCategory.playback, 'Cast seek failed.', error: error);
    }
  }

  Future<void> skipNext() async {
    if (!hasNext) {
      return;
    }
    _index++;
    await _loadCurrent();
  }

  Future<void> skipPrevious() async {
    if (!hasPrevious) {
      await seekTo(Duration.zero);
      return;
    }
    _index--;
    await _loadCurrent();
  }

  void setVolume(double volume) => _backend.setVolume(volume);

  /// Ends the session. Anything that was playing continues on this device
  /// from where the receiver got to.
  Future<void> stopCasting() async {
    final resumeAt = _remote.position;
    final wasLive = current?.live ?? false;
    final hadItem = current != null;
    _userStopped = true;
    try {
      await _backend.disconnect();
    } catch (error) {
      AppLog.warn(LogCategory.playback, 'Cast disconnect failed.', error: error);
    } finally {
      _userStopped = false;
    }
    _onConnection(false);
    if (hadItem) {
      final player = WatchPartyService.instance.localPlayer;
      try {
        if (!wasLive && resumeAt > Duration.zero) {
          await player?.seek(resumeAt);
        }
        await player?.play();
      } catch (_) {}
    }
  }

  void clearError() {
    _error = null;
  }

  void _setBusy(bool value) {
    if (_busy != value) {
      _busy = value;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _connectionSub?.cancel();
    _remoteSub?.cancel();
    _deviceSub?.cancel();
    WatchPartyService.instance.removeListener(_followLocalPlayback);
    position.dispose();
    super.dispose();
  }
}
