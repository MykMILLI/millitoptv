// Home Hub notifications and family calls inside MILLITOP TV.
//
// While a profile is open, this asks MILLITOP's dashboard (/api/device/hub-calls → Home Hub's
// /api/bridge/calls) every 2 s for the person's new Home Hub notifications and call signals.
// Notifications pop up anywhere in the app (HubAlertsLayer). Calls use Home Hub's group-call rooms,
// exactly like the browser engine (static/js/family_call.js in Home Hub): whoever answers joins the
// room and offers to everyone already in it, so each pair has its own direct connection.
// Phones, tablets and computers can answer; Android TV shows the call and says where to answer it.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../profiles/household_store.dart';
import 'android_tv_platform.dart';
import 'app_log.dart';
import 'device_connection.dart';

enum HubCallPhase { idle, ringing, connecting, inCall, ended }

class HubNote {
  final int id;
  final String title, message, kind;
  const HubNote(this.id, this.title, this.message, this.kind);
}

class HubInvite {
  final String room, from, kind;
  final List<String> people;
  const HubInvite(this.room, this.from, this.kind, this.people);
  bool get voice => kind == 'voice';
}

class HubCallPeer {
  final String name;
  RTCPeerConnection? pc;
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  final List<RTCIceCandidate> pending = [];
  bool remoteSet = false, connected = false, hasVideo = false, ready = false;
  HubCallPeer(this.name);
}

class HubCalls extends ChangeNotifier {
  HubCalls._();
  static final instance = HubCalls._();
  static const route = '/api/device/hub-calls';

  int? _profileId;
  String _profileName = '';
  Timer? _poll, _heartbeat, _inviteTimer, _noAnswer;
  bool _polling = false;
  bool _listening = false;
  int _afterSignal = 0;
  int? _afterNote;                       // null: the first look only starts the count
  final _ignored = <String>{};

  final notes = <HubNote>[];
  HubCallPhase phase = HubCallPhase.idle;
  HubInvite? invite;
  String? room;
  String kind = 'video';
  String status = '';
  List<String> people = [];
  final peers = <String, HubCallPeer>{};
  MediaStream? _local;
  RTCVideoRenderer? localRenderer;
  List<Map<String, dynamic>> _ice = [];
  bool everConnected = false, muted = false, cameraOff = false;

  /// Phones, tablets and computers answer; a TV has no camera to answer with.
  bool get canAnswer => !AndroidTvPlatform.instance.isTv;
  bool get hasVideo => (_local?.getVideoTracks().isNotEmpty ?? false);
  String get me => _profileName;
  int? get profileId => _profileId;

  Future<void> setProfile(int? profileId) async {
    if (profileId == _profileId) return;
    if (room != null) await hangUp();
    _profileId = profileId;
    String name = '';
    if (profileId != null) {
      try {
        name = (await HouseholdStore.instance.profileById(profileId))?.name ?? '';
      } catch (_) {
        name = '';                       // no household database yet (first run, tests): nothing to listen for
      }
    }
    if (_profileId != profileId) return; // the profile changed again while we looked it up
    _profileName = name;
    _afterSignal = 0;
    _afterNote = null;
    _ignored.clear();
    notes.clear();
    if (!_listening) {
      _listening = true;
      DeviceConnection.instance.homeHub.addListener(_restartPolling);
    }
    _restartPolling();
    notifyListeners();
  }

  /// Poll only while a profile is open AND this household uses Home Hub (turned on for it on the dashboard).
  void _restartPolling() {
    _poll?.cancel();
    _poll = null;
    if (_profileId == null || _profileName.isEmpty || !DeviceConnection.instance.homeHubEnabled) return;
    unawaited(_tick());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => unawaited(_tick()));
  }

  Future<Map<String, dynamic>> _post(String action, [Map<String, dynamic> body = const {}]) {
    final connection = DeviceConnection.instance;
    return connection.postDevice(route, {
      'profileId': _profileId,
      'profileName': _profileName,
      'action': action,
      ...body,
    }, expectedConnection: connection.connectionKey);
  }

  Future<void> _tick() async {
    if (_polling || _profileId == null || !DeviceConnection.instance.homeHubEnabled) return;
    _polling = true;
    try {
      final r = await _post('poll', {'after_signal': _afterSignal, if (_afterNote != null) 'after_note': _afterNote});
      if (r['found'] != true) return;
      final cursor = r['note_cursor'];
      if (cursor is num) _afterNote = cursor.toInt();
      for (final n in (r['notes'] as List? ?? const [])) {
        if (n is! Map) continue;
        final note = HubNote((n['id'] as num?)?.toInt() ?? 0, '${n['title'] ?? ''}', '${n['message'] ?? ''}', '${n['event_type'] ?? ''}');
        if (note.title.isEmpty || notes.any((x) => x.id == note.id)) continue;
        notes.add(note);
        while (notes.length > 3) {
          notes.removeAt(0);
        }
        Timer(const Duration(seconds: 12), () => dismissNote(note.id));
        notifyListeners();
      }
      for (final s in (r['signals'] as List? ?? const [])) {
        if (s is! Map) continue;
        final id = (s['id'] as num?)?.toInt() ?? 0;
        if (id > _afterSignal) _afterSignal = id;
        try {
          await _handle(Map<String, dynamic>.from(s));
        } catch (error) {
          AppLog.warn(LogCategory.sync, 'Hub call signal error', error: error);
        }
      }
    } catch (_) {
      // Home Hub or the dashboard is briefly away: try again next tick.
    } finally {
      _polling = false;
    }
  }

  void dismissNote(int id) {
    final before = notes.length;
    notes.removeWhere((n) => n.id == id);
    if (notes.length != before) notifyListeners();
  }

  // ---------------------------------------------------------------- signals
  Future<void> _handle(Map<String, dynamic> s) async {
    final type = '${s['signal_type'] ?? ''}';
    final sid = '${s['session_id'] ?? ''}';
    final from = '${s['sender'] ?? ''}';
    final payload = s['payload'] is Map ? Map<String, dynamic>.from(s['payload'] as Map) : <String, dynamic>{};
    if (!sid.startsWith('room_')) return;
    if (type == 'invite') {
      if (_ignored.contains(sid) || invite?.room == sid) return;
      if (room != null || invite != null) {                 // already on a call: they hear you're busy
        _ignored.add(sid);
        unawaited(_post('decline', {'room': sid, 'reason': 'busy'}).catchError((_) => <String, dynamic>{}));
        return;
      }
      invite = HubInvite(sid, from, '${payload['kind'] ?? 'video'}',
          [for (final p in (payload['people'] as List? ?? const [])) '$p']);
      phase = HubCallPhase.ringing;
      status = '';
      _inviteTimer?.cancel();
      _inviteTimer = Timer(const Duration(seconds: 60), () {
        if (invite?.room == sid) {
          _ignored.add(sid);
          _finish('Missed call from $from');
        }
      });
      notifyListeners();
      return;
    }
    if (type == 'room-end') {
      if (invite?.room == sid) {
        _ignored.add(sid);
        _finish('Missed call from $from');
      }
      return;
    }
    if (room != sid) return;
    if (type == 'offer') {
      final p = await _open(from);
      await p.pc!.setRemoteDescription(RTCSessionDescription('${payload['sdp'] ?? ''}', 'offer'));
      await _flush(p);
      final answer = await p.pc!.createAnswer();
      await p.pc!.setLocalDescription(answer);
      await _send(from, 'answer', {'sdp': answer.sdp, 'type': answer.type});
    } else if (type == 'answer') {
      final p = peers[from];
      if (p?.pc != null && !p!.remoteSet) {
        await p.pc!.setRemoteDescription(RTCSessionDescription('${payload['sdp'] ?? ''}', 'answer'));
        await _flush(p);
      }
    } else if (type == 'ice') {
      final c = payload['candidate'];
      if (c is! Map) return;
      final candidate = RTCIceCandidate('${c['candidate'] ?? ''}', c['sdpMid']?.toString(), (c['sdpMLineIndex'] as num?)?.toInt());
      final p = await _peer(from);
      if (p.pc != null && p.remoteSet) {
        await p.pc!.addCandidate(candidate).catchError((_) {});
      } else {
        p.pending.add(candidate);
      }
    } else if (type == 'end') {
      await _drop(from, 'left');
    } else if (type == 'decline') {
      status = payload['reason'] == 'busy' ? '$from is on another call' : '$from can\'t talk right now';
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------- answering
  Future<void> answer({bool audioOnly = false}) async {
    final inv = invite;
    if (inv == null || !canAnswer) return;
    _inviteTimer?.cancel();
    invite = null;
    kind = audioOnly || inv.voice ? 'voice' : 'video';
    phase = HubCallPhase.connecting;
    status = 'Connecting…';
    notifyListeners();
    try {
      final ice = await _post('ice');
      _ice = [for (final s in (ice['ice_servers'] as List? ?? const [])) if (s is Map) Map<String, dynamic>.from(s)];
      _local = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
        'video': kind == 'voice' ? false : {'facingMode': 'user'},
      });
      if (kind != 'voice') {
        final r = RTCVideoRenderer();
        await r.initialize();
        r.srcObject = _local;
        localRenderer = r;
      }
      room = inv.room;
      _ignored.add(inv.room);
      final joined = await _post('join', {'room': inv.room});
      people = [for (final p in (joined['people'] as List? ?? const [])) '$p'];
      final others = [for (final p in (joined['joined'] as List? ?? const [])) '$p'];
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 5), (_) => unawaited(_beat()));
      for (final name in others) {                       // newcomer offers to everyone already there
        final p = await _open(name);
        final offer = await p.pc!.createOffer();
        await p.pc!.setLocalDescription(offer);
        await _send(name, 'offer', {'sdp': offer.sdp, 'type': offer.type});
      }
      if (others.isEmpty) {
        await hangUp(message: 'They already hung up');
        return;
      }
      _noAnswer?.cancel();
      _noAnswer = Timer(const Duration(seconds: 30), () {
        if (!everConnected) unawaited(hangUp(message: 'Couldn\'t connect'));
      });
    } on DeviceRequestFailure catch (error) {
      await _cleanup();
      _finish(error.statusCode == 410 ? 'That call is over.' : (error.message.isEmpty ? 'Couldn\'t join the call.' : error.message));
    } catch (error) {
      AppLog.warn(LogCategory.sync, 'Hub call answer failed', error: error);
      if (room != null) unawaited(_post('leave', {'room': room}).catchError((_) => <String, dynamic>{}));
      await _cleanup();
      _finish('Allow the camera and microphone for MILLITOP TV to answer calls.');
    }
  }

  Future<void> decline() async {
    final inv = invite;
    if (inv == null) return;
    _inviteTimer?.cancel();
    _ignored.add(inv.room);
    invite = null;
    phase = HubCallPhase.idle;
    notifyListeners();
    await _post('decline', {'room': inv.room}).catchError((_) => <String, dynamic>{});
  }

  /// On a TV: put the ringing away without saying no (they may answer on their phone).
  void dismissRinging() {
    final inv = invite;
    if (inv == null) return;
    _inviteTimer?.cancel();
    _ignored.add(inv.room);
    invite = null;
    phase = HubCallPhase.idle;
    notifyListeners();
  }

  Future<void> hangUp({String? message}) async {
    final r = room;
    room = null;
    if (r != null) await _post('leave', {'room': r}).catchError((_) => <String, dynamic>{});
    await _cleanup();
    _finish(message ?? 'Call ended');
  }

  void toggleMute() {
    muted = !muted;
    for (final t in _local?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !muted;
    }
    notifyListeners();
  }

  void toggleCamera() {
    cameraOff = !cameraOff;
    for (final t in _local?.getVideoTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !cameraOff;
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------- connections
  Future<HubCallPeer> _peer(String name) async {
    final existing = peers[name];
    if (existing != null) return existing;
    final p = HubCallPeer(name);
    peers[name] = p;
    await p.renderer.initialize();
    p.ready = true;
    notifyListeners();
    return p;
  }

  Future<HubCallPeer> _open(String name) async {
    final p = await _peer(name);
    if (p.pc != null) return p;
    final pc = await createPeerConnection({'iceServers': _ice, 'sdpSemantics': 'unified-plan'});
    p.pc = pc;
    final local = _local;
    if (local != null) {
      for (final track in local.getTracks()) {
        await pc.addTrack(track, local);
      }
    }
    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) p.renderer.srcObject = event.streams.first;
      if (event.track.kind == 'video') p.hasVideo = true;
      notifyListeners();
    };
    pc.onIceCandidate = (c) {
      if (c.candidate == null || c.candidate!.isEmpty) return;
      unawaited(_send(name, 'ice', {
        'candidate': {'candidate': c.candidate, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex},
      }));
    };
    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        p.connected = true;
        everConnected = true;
        _noAnswer?.cancel();
        phase = HubCallPhase.inCall;
        status = peers.length > 1 ? '${peers.length + 1} people' : 'Connected';
        notifyListeners();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(_drop(name, 'lost the connection'));
      }
    };
    return p;
  }

  Future<void> _flush(HubCallPeer p) async {
    p.remoteSet = true;
    for (final c in List.of(p.pending)) {
      await p.pc!.addCandidate(c).catchError((_) {});
    }
    p.pending.clear();
  }

  Future<void> _send(String to, String type, Map<String, dynamic> payload) async {
    final r = room;
    if (r == null) return;
    await _post('signal', {'room': r, 'to': to, 'type': type, 'payload': payload}).catchError((_) => <String, dynamic>{});
  }

  Future<void> _drop(String name, String why) async {
    final p = peers.remove(name);
    if (p == null) return;
    await p.pc?.close();
    p.renderer.srcObject = null;
    await p.renderer.dispose();
    status = '$name $why';
    notifyListeners();
    if (peers.isEmpty && everConnected) await hangUp(message: 'Everyone left');
  }

  Future<void> _beat() async {
    final r = room;
    if (r == null) return;
    try {
      final s = await _post('heartbeat', {'room': r});
      if (s['ended'] == true) {
        await _cleanup();
        _finish('Call ended');
        return;
      }
      final here = {for (final p in (s['joined'] as List? ?? const [])) '$p'};
      for (final name in List.of(peers.keys)) {
        if (!here.contains(name) && peers[name]!.connected) await _drop(name, 'left');
      }
    } catch (_) {}
  }

  Future<void> _cleanup() async {
    _heartbeat?.cancel();
    _noAnswer?.cancel();
    for (final p in List.of(peers.values)) {
      await p.pc?.close();
      p.renderer.srcObject = null;
      await p.renderer.dispose();
    }
    peers.clear();
    for (final t in _local?.getTracks() ?? const <MediaStreamTrack>[]) {
      await t.stop();
    }
    await _local?.dispose();
    _local = null;
    final lr = localRenderer;
    localRenderer = null;
    if (lr != null) {
      lr.srcObject = null;
      await lr.dispose();
    }
    room = null;
    everConnected = false;
    muted = false;
    cameraOff = false;
  }

  void _finish(String message) {
    invite = null;
    phase = HubCallPhase.ended;
    status = message;
    notifyListeners();
    Timer(const Duration(seconds: 3), () {
      if (phase == HubCallPhase.ended) {
        phase = HubCallPhase.idle;
        status = '';
        notifyListeners();
      }
    });
  }
}
