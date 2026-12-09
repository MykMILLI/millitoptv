import 'package:millitop_tv/services/web_proxy.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'app_log.dart';
import 'cast/cast_service.dart';
import 'music_audio_focus.dart';
import 'music_search.dart';
import 'music_service.dart';
import 'playback_performance.dart';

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
  MusicSearchIndex? _searchIndex;
  MusicServerConfig? _config;
  int _playGeneration = 0;

  /// The open Music screen, if any. While set, that screen owns the queue
  /// (shuffle, repeat, play next), so this service must not advance tracks
  /// as well.
  Object? screenOwner;
  bool get screenAttached => screenOwner != null;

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

  /// Mirrors the Music screen's state. [queue] and [librarySongs] are kept by
  /// reference, so the caller passes a new list whenever the contents change.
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
    final nextIndex = queueIndex.clamp(0, queue.isEmpty ? 0 : queue.length - 1);
    final changed =
        !identical(_player, player) ||
        !identical(_queue, queue) ||
        _queueIndex != nextIndex ||
        !identical(_librarySongs, librarySongs) ||
        _playing != playing ||
        !identical(_config, config) ||
        (loadedTrackId != null && this.loadedTrackId != loadedTrackId);
    if (!changed) {
      return;
    }
    if (loadedTrackId != null) {
      this.loadedTrackId = loadedTrackId;
    }
    if (!identical(_player, player)) {
      _attach(player, owned: false);
    }
    _queue = queue;
    _queueIndex = nextIndex;
    if (!identical(_librarySongs, librarySongs)) {
      _librarySongs = librarySongs;
      _searchIndex = null;
    }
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
    final focus = MusicAudioFocus.instance;
    focus.isPlaying = () => _player?.state.playing ?? false;
    focus.pausePlayback = (_) async => _player?.pause();
    focus.resumePlayback = (_) async => _player?.play();
    _subs.add(
      player.stream.playing.listen((value) {
        _playing = value;
        notifyListeners();
      }),
    );
    _subs.add(
      player.stream.completed.listen((done) {
        // With the Music screen open, the screen advances the queue. Two
        // listeners advancing the same player skipped tracks and left the
        // title showing a different song from the one playing.
        if (done && !screenAttached) {
          unawaited(playNext());
        }
      }),
    );
  }

  /// What the mini player's Cast button sends: this song and the ones after
  /// it, from the current position.
  CastRequest? castRequest() {
    final items = <CastItem>[];
    for (final track in _queue.skip(_queueIndex).take(50)) {
      final url = track.streamUrl?.trim() ?? '';
      if (url.isEmpty) {
        if (items.isEmpty) {
          return null;
        }
        continue;
      }
      items.add(
        CastItem(
          url: url,
          title: track.title,
          subtitle: track.artist,
          artist: track.artist,
          album: track.album,
          posterUrl: coverArtUrl(track),
          audioOnly: true,
          duration: track.durationSeconds > 0
              ? Duration(seconds: track.durationSeconds)
              : null,
        ),
      );
    }
    return items.isEmpty
        ? null
        : CastRequest(items: items, position: position);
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
      final created = Player();
      try {
        await applyMusicPlaybackSetup(created);
      } catch (_) {}
      if (_player == null) {
        _attach(created, owned: true);
      } else {
        // Another request created the player while this one was set up.
        unawaited(created.dispose());
      }
    }
    _config = config;
    _queue = List<MusicTrack>.from(tracks);
    _queueIndex = index.clamp(0, tracks.length - 1);
    await playAt(_queueIndex);
  }

  Future<void> play() async {
    final current = _player;
    if (current == null) {
      return;
    }
    if (!await MusicAudioFocus.instance.acquire('mini_play')) {
      return;
    }
    await current.play();
  }

  Future<void> pause() async {
    MusicAudioFocus.instance.listenerTookControl();
    await _player?.pause();
  }

  Future<void> seek(Duration position) async => _player?.seek(position);

  Future<void> stop() async {
    final current = _player;
    if (current != null) {
      try {
        await current.stop();
      } catch (_) {}
    }
    _playing = false;
    unawaited(MusicAudioFocus.instance.release('mini_stop'));
    notifyListeners();
  }

  void showMini() {
    _visible = _queue.isNotEmpty;
    notifyListeners();
  }

  void hideMini() {
    if (!_visible) {
      return;
    }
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
    unawaited(MusicAudioFocus.instance.release('mini_closed'));
    notifyListeners();
  }

  Future<void> togglePlayPause() async {
    final current = _player;
    if (current == null) {
      return;
    }
    if (_playing) {
      MusicAudioFocus.instance.listenerTookControl();
      await current.pause();
    } else {
      final index = _queueIndex.clamp(0, _queue.length - 1);
      if (_queue.isNotEmpty && loadedTrackId != _queue[index].id) {
        await playAt(index);
      } else {
        await play();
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
    // The newest request wins: the title always describes the track that
    // was asked for last, which is also the one the player opens last.
    final generation = ++_playGeneration;
    if (!await MusicAudioFocus.instance.acquire('mini_track')) {
      return;
    }
    if (generation != _playGeneration) {
      return;
    }
    _queueIndex = index;
    loadedTrackId = track.id;
    notifyListeners();
    AppLog.event(
      'music.mini.play',
      props: {'trackId': track.id, 'title': track.title, 'queueIndex': index},
    );
    try {
      await current.open(Media(WebProxy.instance.media(streamUrl)));
      if (generation != _playGeneration) {
        return;
      }
      await current.play();
    } catch (error) {
      if (generation == _playGeneration) {
        // Nothing is loaded, so the next Play must open the track again.
        loadedTrackId = null;
        notifyListeners();
      }
      AppLog.warn(
        LogCategory.playback,
        'Music track failed to start in the mini player.',
        error: error,
        details: {'trackId': track.id, 'title': track.title},
      );
    }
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

  /// Queues [track] to play straight after the current one.
  void playAfterCurrent(MusicTrack track) {
    if (_queue.isEmpty) {
      _queue = [track];
      _queueIndex = 0;
    } else {
      final at = (_queueIndex + 1).clamp(0, _queue.length);
      _queue = [..._queue.sublist(0, at), track, ..._queue.sublist(at)];
    }
    notifyListeners();
  }

  /// Instant search of the library already on the device.
  List<MusicTrack> searchSongs(String text, {int limit = 24}) {
    if (text.trim().isEmpty) {
      return const <MusicTrack>[];
    }
    final index = _searchIndex ??= MusicSearchIndex(_librarySongs);
    return index.search(text, limit: limit);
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
