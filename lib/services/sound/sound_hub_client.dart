import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../app_log.dart';
import '../audio_background_service.dart';
import '../device_connection.dart';
import '../music_mini_player.dart';
import '../music_service.dart';
import 'sound_models.dart';

/// Talks to the dashboard's rooms hub and, on this device, plays whatever the
/// hub says this device should be playing — through whatever speaker is
/// attached to it (built-in, Bluetooth, USB, HDMI, wired).
class SoundHubClient extends ChangeNotifier {
  SoundHubClient._();
  static final instance = SoundHubClient._();

  final _link = DeviceConnection.instance;
  SoundSnapshot snapshot = const SoundSnapshot();
  String error = '';
  bool get running => _running;
  String get myId => _link.deviceId;
  String get mySoloZone => 'solo:$myId';

  bool _running = false;
  int _generation = 0;
  int _clockOffsetMs = 0;
  DateTime _clockSyncedAt = DateTime.fromMillisecondsSinceEpoch(0);
  final _endpoint = _SoundEndpoint();

  int get serverNow => DateTime.now().millisecondsSinceEpoch + _clockOffsetMs;

  SoundSession? get mySession {
    final zone = snapshot.assignment[myId];
    return zone == null ? null : snapshot.sessionFor(zone);
  }

  Map<String, dynamic> get _me => {
    'name': _link.deviceName.isEmpty ? 'This device' : _link.deviceName,
    'platform': defaultTargetPlatform.name,
  };

  Future<Map<String, dynamic>> _post(
    String route,
    Map<String, dynamic> body,
  ) async {
    await _link.start();
    return _link.postDevice(
      route,
      body,
      expectedConnection: _link.connectionKey,
    );
  }

  /// Safe to call repeatedly; starts the background sync loop once.
  void start() {
    if (_running || !_link.isEnrolled) return;
    _running = true;
    final token = ++_generation;
    _endpoint.attach(this);
    unawaited(_loop(token));
  }

  void stop() {
    _running = false;
    _generation++;
    _endpoint.release();
  }

  Future<void> _syncClock() async {
    final samples = <List<int>>[];
    for (var i = 0; i < 5; i++) {
      final sent = DateTime.now().millisecondsSinceEpoch;
      try {
        final r = await _post('/api/device/sound/time', {});
        final got = DateTime.now().millisecondsSinceEpoch;
        final now = int.tryParse('${r['now']}');
        if (now != null) {
          samples.add([got - sent, now - (sent + (got - sent) ~/ 2)]);
        }
      } catch (_) {}
    }
    if (samples.isEmpty) return;
    samples.sort((a, b) => a[0].compareTo(b[0]));
    _clockOffsetMs = samples.first[1];
    _clockSyncedAt = DateTime.now();
  }

  Future<void> _loop(int token) async {
    var failures = 0;
    while (_running && token == _generation) {
      try {
        if (DateTime.now().difference(_clockSyncedAt).inMinutes >= 3) {
          await _syncClock();
        }
        final raw = await _post('/api/device/sound/state', {
          'wait': true,
          // The web build gives up on a request after about 12 s, so ask the
          // server to answer sooner there instead of failing every poll.
          if (kIsWeb) 'waitMs': 8000,
          'since': snapshot.rev,
          'player': _me,
        });
        if (token != _generation) return;
        _apply(SoundSnapshot.fromJson(raw));
        failures = 0;
        if (error.isNotEmpty) {
          error = '';
          notifyListeners();
        }
      } catch (e) {
        if (token != _generation) return;
        failures++;
        error = 'Rooms are offline. Retrying…';
        notifyListeners();
        AppLog.debug(LogCategory.sync, 'Rooms poll failed', details: {'e': '$e'});
        await Future<void>.delayed(
          Duration(seconds: math.min(30, 2 * failures)),
        );
      }
    }
  }

  void _apply(SoundSnapshot next) {
    snapshot = next;
    _endpoint.onSnapshot();
    notifyListeners();
  }

  Future<void> refresh() async {
    final raw = await _post('/api/device/sound/state', {'player': _me});
    _apply(SoundSnapshot.fromJson(raw));
  }

  Future<void> command(Map<String, dynamic> cmd) async {
    try {
      final raw = await _post('/api/device/sound/command', cmd);
      _apply(SoundSnapshot.fromJson(raw));
      if (error.isNotEmpty) {
        error = '';
      }
    } on DeviceRequestFailure catch (e) {
      error = e.message.isEmpty ? 'That did not work. Try again.' : e.message;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> playIn(
    String zoneId,
    List<MusicTrack> tracks,
    int index, {
    Duration position = Duration.zero,
  }) {
    // Hand off from this phone's own player so it is not heard twice.
    final local = MusicMiniPlayerService.instance.player;
    if (local != null && local.state.playing) {
      unawaited(local.pause());
    }
    return command({
      'action': 'play',
      'zoneId': zoneId,
      'tracks': tracks.take(500).map((t) => t.toJson()).toList(),
      'index': index,
      'positionMs': position.inMilliseconds,
    });
  }

  Future<void> transfer(String toZoneId, {String? fromZoneId}) => command({
    'action': 'transfer',
    'toZoneId': toZoneId,
    if (fromZoneId != null) 'zoneId': fromZoneId,
  });

  Future<void> saveZones(List<SoundZone> zones) async {
    final raw = await _post('/api/device/sound/zones', {
      'zones': zones.where((z) => !z.solo).map((z) => z.toJson()).toList(),
    });
    _apply(SoundSnapshot.fromJson(raw));
  }

  Future<void> saveTag(NfcTagConfig tag) async {
    final raw = await _post('/api/device/sound/tags', {
      'action': 'save',
      'tag': tag.toJson(),
    });
    _apply(SoundSnapshot.fromJson(raw));
  }

  Future<void> deleteTag(String id) async {
    final raw = await _post('/api/device/sound/tags', {
      'action': 'delete',
      'id': id,
    });
    _apply(SoundSnapshot.fromJson(raw));
  }

  /// Runs a scanned tag. Room actions run on the server; the returned
  /// actions (open a screen) are for this device to perform.
  Future<TagResult> fireTag(String id) async {
    final raw = await _post('/api/device/sound/tags', {
      'action': 'fire',
      'id': id,
    });
    final tag = raw['tag'] is Map
        ? NfcTagConfig.fromJson(Map<String, dynamic>.from(raw['tag'] as Map))
        : null;
    return TagResult(
      tag?.name ?? 'Tag',
      [
        for (final v in (raw['clientActions'] as List? ?? const []))
          if (v is Map) NfcAction.fromJson(Map<String, dynamic>.from(v)),
      ],
      [for (final v in (raw['notes'] as List? ?? const [])) '$v'],
    );
  }

  /// True while this device is playing a room's music (not suppressed by a
  /// song started on the phone itself).
  bool get roomActive => _endpoint.isActive;

  /// Sends a transport command for the room this device is playing in. Used
  /// by the lock screen, notification and Android Auto buttons.
  bool roomTransport(String action, {int? positionMs}) {
    final s = mySession;
    if (s == null || !roomActive) return false;
    unawaited(
      command({
        'action': action,
        'zoneId': s.zoneId,
        if (positionMs != null) 'positionMs': positionMs,
      }).catchError((_) {}),
    );
    return true;
  }

  /// Called when the person starts something on this phone directly, so a
  /// room that included this device stops fighting with it.
  void localTookOver() => _endpoint.suppressCurrent();

  Future<void> _reportEnded(SoundSession s) async {
    try {
      await _post('/api/device/sound/command', {
        'action': 'ended',
        'zoneId': s.zoneId,
        'index': s.index,
        'token': s.token,
      });
    } catch (_) {}
  }
}

class TagResult {
  final String name;
  final List<NfcAction> clientActions;
  final List<String> notes;
  const TagResult(this.name, this.clientActions, this.notes);
}

/// Keeps this device's player on the room clock.
class _SoundEndpoint {
  SoundHubClient? _hub;
  Player? _player;
  StreamSubscription<bool>? _completedSub;
  Timer? _tick;
  Timer? _startTimer;
  String _loaded = '';
  String _suppressed = '';
  String _published = '';
  bool _reportedEnd = false;
  bool _opening = false;
  DateTime _lastCorrection = DateTime.fromMillisecondsSinceEpoch(0);

  static const _driftMs = 350;

  void attach(SoundHubClient hub) {
    _hub = hub;
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => _reconcile());
  }

  void release() {
    _tick?.cancel();
    _tick = null;
    _startTimer?.cancel();
    unawaited(_player?.pause());
    _loaded = '';
    _unpublish();
  }

  String _key(SoundSession s) => '${s.zoneId}:${s.token}';

  bool get isActive {
    final s = _hub?.mySession;
    return s != null &&
        s.track != null &&
        s.status != 'stopped' &&
        _suppressed != _key(s);
  }

  /// Shows the room's song on the lock screen, notification and car display,
  /// and keeps the phone's audio service alive while the screen is off.
  void _publish(SoundSession s, MusicTrack t, Player p) {
    final audio = AudioBackgroundService.instance;
    final key = _key(s);
    if (_published != key) {
      _published = key;
      final zone = _hub?.snapshot.zone(s.zoneId)?.name ?? '';
      audio.updateNowPlaying(
        id: t.id,
        title: t.title,
        artist: t.artist,
        album: zone.isEmpty ? t.album : '${t.album} · $zone',
        duration: Duration(seconds: t.durationSeconds),
      );
    }
    audio.updatePlayback(
      playing: s.playing && p.state.playing,
      position: p.state.position,
      duration: p.state.duration,
      buffering: s.playing && p.state.buffering,
    );
  }

  void _unpublish() {
    if (_published.isNotEmpty) {
      _published = '';
      AudioBackgroundService.instance.clear();
    }
  }

  void suppressCurrent() {
    final s = _hub?.mySession;
    if (s != null) {
      _suppressed = _key(s);
      unawaited(_player?.pause());
    }
  }

  Future<Player> _ensure() async {
    final existing = _player;
    if (existing != null) return existing;
    MediaKit.ensureInitialized();
    final p = Player();
    _player = p;
    _completedSub = p.stream.completed.listen((done) {
      final s = _hub?.mySession;
      if (done && s != null && s.playing && !_reportedEnd && _loaded == _key(s)) {
        _reportedEnd = true;
        unawaited(_hub!._reportEnded(s));
      }
    });
    return p;
  }

  void onSnapshot() => unawaited(_reconcile());

  Future<void> _reconcile() async {
    final hub = _hub;
    if (hub == null || _opening) return;
    final session = hub.mySession;
    final track = session?.track;
    if (session == null || track == null || session.status == 'stopped') {
      if (_loaded.isNotEmpty) {
        _loaded = '';
        _startTimer?.cancel();
        await _player?.pause();
      }
      _unpublish();
      return;
    }
    if (_suppressed == _key(session)) {
      _unpublish();
      return;
    }
    final player = await _ensure();
    final key = _key(session);
    final source = track.streamUrl;
    if (source == null || source.isEmpty) return;

    if (_loaded != key) {
      _opening = true;
      try {
        // A local phone song should not play over the room.
        final local = MusicMiniPlayerService.instance.player;
        if (local != null && local.state.playing) await local.pause();
        _reportedEnd = false;
        final at = session.positionAt(hub.serverNow);
        await player.open(
          Media(
            source,
            start: Duration(milliseconds: math.max(0, at)),
          ),
          play: false,
        );
        _loaded = key;
      } catch (e) {
        AppLog.warn(LogCategory.playback, 'Room playback could not open',
            error: e);
        return;
      } finally {
        _opening = false;
      }
    }

    await player.setVolume(session.volume.toDouble());
    final expected = session.positionAt(hub.serverNow);
    _publish(session, track, player);

    if (!session.playing) {
      _startTimer?.cancel();
      if (player.state.playing) await player.pause();
      if ((player.state.position.inMilliseconds - session.positionMs).abs() >
          _driftMs) {
        await player.seek(Duration(milliseconds: session.positionMs));
      }
      return;
    }

    if (expected < 0) {
      // Everyone is still loading: sit at the start and begin together.
      if (player.state.playing) await player.pause();
      _startTimer?.cancel();
      _startTimer = Timer(Duration(milliseconds: -expected), () {
        unawaited(_reconcile());
      });
      return;
    }

    if (!player.state.playing) {
      await player.seek(Duration(milliseconds: expected));
      await player.play();
      _lastCorrection = DateTime.now();
      return;
    }
    final drift = player.state.position.inMilliseconds - expected;
    if (drift.abs() > _driftMs &&
        DateTime.now().difference(_lastCorrection).inSeconds >= 3) {
      _lastCorrection = DateTime.now();
      await player.seek(Duration(milliseconds: expected));
    }
  }

  Future<void> dispose() async {
    await _completedSub?.cancel();
    await _player?.dispose();
  }
}
