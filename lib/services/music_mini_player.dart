import 'package:millitop_tv/services/web_proxy.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'music_service.dart';

class MusicMiniPlayerService extends ChangeNotifier {
  MusicMiniPlayerService._();
  static final instance = MusicMiniPlayerService._();

  Player? _player;
  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];

  bool _visible = false;
  bool _playing = false;
  List<MusicTrack> _queue = const <MusicTrack>[];
  int _queueIndex = 0;
  List<MusicTrack> _librarySongs = const <MusicTrack>[];
  MusicServerConfig? _config;

  /// Track currently opened in [player].
  String? loadedTrackId;

  Player? get player => _player;
  bool get visible => _visible && _queue.isNotEmpty;
  bool get playing => _playing;
  List<MusicTrack> get queue => _queue;
  int get queueIndex => _queueIndex;
  List<MusicTrack> get librarySongs => _librarySongs;
  MusicTrack? get activeTrack =>
      _queue.isEmpty || _queueIndex < 0 || _queueIndex >= _queue.length
      ? null
      : _queue[_queueIndex];

  void syncFromMusicScreen({
    required Player player,
    required List<MusicTrack> queue,
    required int queueIndex,
    required List<MusicTrack> librarySongs,
    required bool playing,
    required Duration position,
    required Duration duration,
    required MusicServerConfig? config,
    String? loadedTrackId,
  }) {
    if (loadedTrackId != null) {
      this.loadedTrackId = loadedTrackId;
    }
    if (!identical(_player, player)) {
      _attach(player, owned: false);
    }
    _queue = List<MusicTrack>.from(queue);
    _queueIndex = queueIndex.clamp(0, queue.isEmpty ? 0 : queue.length - 1);
    _librarySongs = List<MusicTrack>.from(librarySongs);
    _playing = playing;
    _config = config;
    notifyListeners();
  }

  /// Whether this service created [player] itself (car playback with the
  /// Music screen closed) rather than borrowing the Music screen's player.
  bool _ownsPlayer = false;

  void _attach(Player player, {required bool owned}) {
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    final previous = _player;
    if (_ownsPlayer && previous != null && !identical(previous, player)) {
      // The Music screen took over; stop the car's own player.
      unawaited(previous.dispose());
    }
    _player = player;
    _ownsPlayer = owned;
    _subs.add(
      player.stream.playing.listen((value) {
        _playing = value;
        notifyListeners();
      }),
    );
    _subs.add(
      player.stream.completed.listen((done) {
        if (done) {
          unawaited(playNext());
        }
      }),
    );
  }

  Duration get position => _player?.state.position ?? Duration.zero;
  Duration get duration => _player?.state.duration ?? Duration.zero;
  bool get buffering => _player?.state.buffering ?? false;

  /// Starts [tracks] at [index] without the Music screen (Android Auto),
  /// creating a player if none exists yet.
  Future<void> playQueue(
    List<MusicTrack> tracks,
    int index,
    MusicServerConfig config,
  ) async {
    if (tracks.isEmpty) {
      return;
    }
    if (_player == null) {
      MediaKit.ensureInitialized();
      _attach(Player(), owned: true);
    }
    _config = config;
    _queue = List<MusicTrack>.from(tracks);
    _queueIndex = index.clamp(0, tracks.length - 1);
    await playAt(_queueIndex);
  }

  Future<void> play() async => _player?.play();
  Future<void> pause() async => _player?.pause();
  Future<void> seek(Duration position) async => _player?.seek(position);

  Future<void> stop() async {
    final current = _player;
    if (current != null) {
      try {
        await current.stop();
      } catch (_) {}
    }
    _playing = false;
    notifyListeners();
  }

  void showMini() {
    _visible = _queue.isNotEmpty;
    notifyListeners();
  }

  void hideMini() {
    _visible = false;
    notifyListeners();
  }

  Future<void> closeMini() async {
    final current = _player;
    if (current != null) {
      try {
        await current.pause();
        await current.seek(Duration.zero);
      } catch (_) {}
    }
    _visible = false;
    _playing = false;
    notifyListeners();
  }

  Future<void> togglePlayPause() async {
    final current = _player;
    if (current == null) {
      return;
    }
    if (_playing) {
      await current.pause();
    } else {
      final index = _queueIndex.clamp(0, _queue.length - 1);
      if (_queue.isNotEmpty && loadedTrackId != _queue[index].id) {
        await playAt(index);
      } else {
        await current.play();
      }
    }
  }

  Future<void> playAt(int index) async {
    if (_queue.isEmpty || index < 0 || index >= _queue.length) {
      return;
    }
    final current = _player;
    if (current == null) {
      return;
    }
    final track = _queue[index];
    var streamUrl = track.streamUrl?.trim() ?? '';
    if (streamUrl.isEmpty && _config != null) {
      streamUrl = NavidromeClient(_config!).streamUri(track.id).toString();
    }
    if (streamUrl.isEmpty) {
      return;
    }
    await current.open(Media(WebProxy.instance.media(streamUrl)));
    await current.play();
    loadedTrackId = track.id;
    _queueIndex = index;
    notifyListeners();
  }

  Future<void> playNext() async {
    if (_queue.isEmpty) {
      return;
    }
    final next = (_queueIndex + 1).clamp(0, _queue.length - 1);
    if (next == _queueIndex) {
      return;
    }
    await playAt(next);
  }

  Future<void> playPrevious() async {
    if (_queue.isEmpty) {
      return;
    }
    final prev = (_queueIndex - 1).clamp(0, _queue.length - 1);
    if (prev == _queueIndex) {
      return;
    }
    await playAt(prev);
  }

  void addToQueue(MusicTrack track) {
    _queue = [..._queue, track];
    notifyListeners();
  }

  List<MusicTrack> searchSongs(String text, {int limit = 24}) {
    final query = text.trim().toLowerCase();
    if (query.isEmpty) {
      return const <MusicTrack>[];
    }
    final matches = _librarySongs.where((track) {
      return track.title.toLowerCase().contains(query) ||
          track.artist.toLowerCase().contains(query) ||
          track.album.toLowerCase().contains(query);
    });
    return matches.take(limit).toList();
  }

  String? coverArtUrl(MusicTrack track) {
    final coverId = track.coverArtId?.trim() ?? '';
    final config = _config;
    if (coverId.isEmpty || config == null) {
      return null;
    }
    return NavidromeClient(config).coverArtUri(coverId).toString();
  }
}
