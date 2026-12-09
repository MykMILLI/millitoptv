import '../music_service.dart';

class SoundPlayerInfo {
  final String id, name, platform;
  final bool online;
  const SoundPlayerInfo({
    required this.id,
    required this.name,
    required this.platform,
    required this.online,
  });
  factory SoundPlayerInfo.fromJson(Map<String, dynamic> j) => SoundPlayerInfo(
    id: j['id']?.toString() ?? '',
    name: j['name']?.toString() ?? 'Device',
    platform: j['platform']?.toString() ?? '',
    online: j['online'] == true,
  );
}

class SoundZone {
  final String id, name;
  final List<String> playerIds;
  final bool solo;
  const SoundZone({
    required this.id,
    required this.name,
    required this.playerIds,
    required this.solo,
  });
  factory SoundZone.fromJson(Map<String, dynamic> j) => SoundZone(
    id: j['id']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
    playerIds: [
      for (final v in (j['playerIds'] as List? ?? const [])) v.toString(),
    ],
    solo: j['solo'] == true,
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'playerIds': playerIds,
  };
}

class SoundSession {
  final String zoneId, status, updatedBy;
  final List<MusicTrack> queue;
  final int index, token, positionMs, anchorMs, volume;
  const SoundSession({
    required this.zoneId,
    required this.status,
    required this.updatedBy,
    required this.queue,
    required this.index,
    required this.token,
    required this.positionMs,
    required this.anchorMs,
    required this.volume,
  });

  bool get playing => status == 'playing';
  MusicTrack? get track =>
      index >= 0 && index < queue.length ? queue[index] : null;

  /// Where the room is right now, in server time. Negative while players are
  /// still loading ahead of the shared start.
  int positionAt(int serverNowMs) => playing
      ? positionMs + (serverNowMs - anchorMs)
      : positionMs;

  factory SoundSession.fromJson(Map<String, dynamic> j) {
    final queue = <MusicTrack>[];
    for (final v in (j['queue'] as List? ?? const [])) {
      if (v is Map) {
        try {
          queue.add(MusicTrack.fromJson(Map<String, dynamic>.from(v)));
        } catch (_) {}
      }
    }
    int n(String k, [int d = 0]) => int.tryParse('${j[k]}') ?? d;
    return SoundSession(
      zoneId: j['zoneId']?.toString() ?? '',
      status: j['status']?.toString() ?? 'stopped',
      updatedBy: j['updatedBy']?.toString() ?? '',
      queue: queue,
      index: n('index'),
      token: n('token'),
      positionMs: n('positionMs'),
      anchorMs: n('anchorMs'),
      volume: n('volume', 80),
    );
  }
}

class NfcAction {
  /// sound.toggle, sound.pause, sound.resume, sound.pause_all, sound.transfer,
  /// sound.volume, sound.next, sound.resume_last, open
  final String type;
  final String zoneId, route;
  final int? value;
  const NfcAction({
    required this.type,
    this.zoneId = '',
    this.route = '',
    this.value,
  });
  factory NfcAction.fromJson(Map<String, dynamic> j) => NfcAction(
    type: j['type']?.toString() ?? '',
    zoneId: j['zoneId']?.toString() ?? '',
    route: j['route']?.toString() ?? '',
    value: int.tryParse('${j['value']}'),
  );
  Map<String, dynamic> toJson() => {
    'type': type,
    if (zoneId.isNotEmpty) 'zoneId': zoneId,
    if (route.isNotEmpty) 'route': route,
    if (value != null) 'value': value,
  };

  String get label {
    switch (type) {
      case 'sound.toggle':
        return 'Play / pause';
      case 'sound.pause':
        return 'Pause';
      case 'sound.resume':
        return 'Resume';
      case 'sound.pause_all':
        return 'Pause every room';
      case 'sound.transfer':
        return 'Move music here';
      case 'sound.volume':
        return 'Set volume to ${value ?? 50}%';
      case 'sound.next':
        return 'Next song';
      case 'sound.resume_last':
        return 'Resume what was last playing';
      case 'open':
        return 'Open ${route == 'livetv' ? 'Live TV' : route == 'rooms' ? 'Rooms' : route == 'music' ? 'Music' : 'Home'}';
      default:
        return type;
    }
  }
}

class NfcTagConfig {
  final String id, name;
  final List<NfcAction> actions;
  final String? lastScannedAt;
  const NfcTagConfig({
    required this.id,
    required this.name,
    required this.actions,
    this.lastScannedAt,
  });
  factory NfcTagConfig.fromJson(Map<String, dynamic> j) => NfcTagConfig(
    id: j['id']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
    lastScannedAt: j['lastScannedAt']?.toString(),
    actions: [
      for (final v in (j['actions'] as List? ?? const []))
        if (v is Map) NfcAction.fromJson(Map<String, dynamic>.from(v)),
    ],
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'actions': actions.map((a) => a.toJson()).toList(),
  };

  /// What gets written on the physical tag.
  String get uri => 'millitop://nfc/$id';
}

class SoundSnapshot {
  final int rev, serverNow;
  final bool persistent;
  final List<SoundPlayerInfo> players;
  final List<SoundZone> zones;
  final List<SoundSession> sessions;
  final Map<String, String> assignment;
  final List<NfcTagConfig> tags;
  const SoundSnapshot({
    this.rev = 0,
    this.serverNow = 0,
    this.persistent = false,
    this.players = const [],
    this.zones = const [],
    this.sessions = const [],
    this.assignment = const {},
    this.tags = const [],
  });

  SoundSession? sessionFor(String zoneId) {
    for (final s in sessions) {
      if (s.zoneId == zoneId) return s;
    }
    return null;
  }

  SoundZone? zone(String id) {
    for (final z in zones) {
      if (z.id == id) return z;
    }
    return null;
  }

  factory SoundSnapshot.fromJson(Map<String, dynamic> j) {
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) => [
      for (final v in (j[k] as List? ?? const []))
        if (v is Map) f(Map<String, dynamic>.from(v)),
    ];
    final assign = <String, String>{};
    if (j['assignment'] is Map) {
      (j['assignment'] as Map).forEach((k, v) => assign['$k'] = '$v');
    }
    return SoundSnapshot(
      rev: int.tryParse('${j['rev']}') ?? 0,
      serverNow: int.tryParse('${j['now']}') ?? 0,
      persistent: j['persistent'] == true,
      players: list('players', SoundPlayerInfo.fromJson),
      zones: list('zones', SoundZone.fromJson),
      sessions: list('sessions', SoundSession.fromJson),
      assignment: assign,
      tags: list('tags', NfcTagConfig.fromJson),
    );
  }
}
