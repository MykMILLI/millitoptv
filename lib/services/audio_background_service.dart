import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:rxdart/rxdart.dart';

import '../car/car_controller.dart';
import '../car/car_library.dart';
import '../car/car_media_id.dart';
import '../car/car_refresh.dart';
import 'music_service.dart';
import 'sound/sound_hub_client.dart';

class AudioBackgroundService extends BaseAudioHandler
    with SeekHandler
    implements CarSessionSink {
  AudioBackgroundService._();
  static final AudioBackgroundService instance = AudioBackgroundService._();

  // The Music screen's transport, shared with the car (see [screenHooks]).
  Future<void> Function()? get onPlayRequested => screenHooks.play;
  set onPlayRequested(Future<void> Function()? value) =>
      screenHooks.play = value;
  Future<void> Function()? get onPauseRequested => screenHooks.pause;
  set onPauseRequested(Future<void> Function()? value) =>
      screenHooks.pause = value;
  Future<void> Function()? get onStopRequested => screenHooks.stop;
  set onStopRequested(Future<void> Function()? value) =>
      screenHooks.stop = value;
  Future<void> Function()? get onSkipNextRequested => screenHooks.next;
  set onSkipNextRequested(Future<void> Function()? value) =>
      screenHooks.next = value;
  Future<void> Function()? get onSkipPreviousRequested => screenHooks.previous;
  set onSkipPreviousRequested(Future<void> Function()? value) =>
      screenHooks.previous = value;
  Future<void> Function(Duration position)? get onSeekRequested =>
      screenHooks.seek;
  set onSeekRequested(Future<void> Function(Duration position)? value) =>
      screenHooks.seek = value;
  Future<void> Function(String mediaId)? onPlayMediaIdRequested;

  bool _initialized = false;
  static const String _rootId = 'millitop.root';
  static const String _queueId = 'millitop.queue';
  static const String _libraryId = 'millitop.library';
  List<MediaItem> _queueItems = const [];
  List<MediaItem> _libraryItems = const [];
  int _currentQueueIndex = 0;

  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          MediaControl.pause,
          MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        processingState: AudioProcessingState.idle,
        playing: false,
        queueIndex: 0,
      ),
    );
  }

  void updateBrowseCatalog({
    required List<MediaItem> queueItems,
    required List<MediaItem> libraryItems,
    required int queueIndex,
  }) {
    _queueItems = List<MediaItem>.from(queueItems);
    _libraryItems = List<MediaItem>.from(libraryItems);
    _currentQueueIndex = queueIndex.clamp(
      0,
      _queueItems.isEmpty ? 0 : _queueItems.length - 1,
    );
    queue.add(_queueItems);
    playbackState.add(
      playbackState.value.copyWith(
        queueIndex: _queueItems.isEmpty ? 0 : _currentQueueIndex,
      ),
    );
  }

  void updateNowPlaying({
    required String id,
    required String title,
    required String artist,
    required String album,
    required Duration duration,
    Uri? artUri,
  }) {
    mediaItem.add(
      MediaItem(
        id: id,
        title: title,
        artist: artist,
        album: album,
        duration: duration.inMilliseconds <= 0 ? null : duration,
        artUri: artUri,
      ),
    );
  }

  bool? _pushedPlaying;
  bool? _pushedBuffering;
  int _pushedQueueIndex = -1;
  Duration _pushedPosition = Duration.zero;
  DateTime? _pushedAt;

  void updatePlayback({
    required bool playing,
    required Duration position,
    required Duration duration,
    bool buffering = false,
  }) {
    if (duration.inMilliseconds > 0) {
      final item = mediaItem.value;
      if (item != null && item.duration != duration) {
        mediaItem.add(item.copyWith(duration: duration));
      }
    }
    // Android works out the position between updates by itself. Sending
    // the state on every position tick rebuilt the media notification
    // many times a second, so it is only sent when something changed: play
    // or pause, buffering, a new track, or a seek.
    final now = DateTime.now();
    final pushedAt = _pushedAt;
    if (pushedAt != null &&
        _pushedPlaying == playing &&
        _pushedBuffering == buffering &&
        _pushedQueueIndex == _currentQueueIndex &&
        now.difference(pushedAt) < const Duration(seconds: 15)) {
      final expected =
          _pushedPosition + (playing ? now.difference(pushedAt) : Duration.zero);
      if ((position - expected).inMilliseconds.abs() < 1500) {
        return;
      }
    }
    _pushedPlaying = playing;
    _pushedBuffering = buffering;
    _pushedQueueIndex = _currentQueueIndex;
    _pushedPosition = position;
    _pushedAt = now;
    final speed = playing ? 1.0 : 0.0;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        processingState: buffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: playing,
        updatePosition: position,
        bufferedPosition: position,
        speed: speed,
        queueIndex: _queueItems.isEmpty ? 0 : _currentQueueIndex,
      ),
    );
  }

  /// Android Auto, Google Assistant and the media notification. Set by
  /// [initializeAudioBackgroundService]; null in tests and on web.
  CarController? car;

  /// Transport hooks the Music screen installs while it is open.
  final CarScreenHooks screenHooks = CarScreenHooks();

  final Map<String, BehaviorSubject<Map<String, dynamic>>> _children = {};
  bool _listeningForCarChanges = false;

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    if (!_listeningForCarChanges) {
      _listeningForCarChanges = true;
      carBrowseVersion.addListener(refreshCarBrowsing);
    }
    return _children
        .putIfAbsent(
          parentMediaId,
          () => BehaviorSubject.seeded(const <String, dynamic>{}),
        )
        .stream;
  }

  /// Makes Android Auto reload every list it has open.
  void refreshCarBrowsing() {
    for (final subject in _children.values) {
      subject.add(const <String, dynamic>{});
    }
  }

  /// Set by the Music screen so the car can start a list through it.
  set onPlayQueueRequested(
    Future<void> Function(List<MusicTrack> tracks, int index)? value,
  ) => screenHooks.playQueue = value;

  @override
  Future<void> play() async {
    if (SoundHubClient.instance.roomTransport('resume')) return;
    final controller = car;
    if (controller != null) return controller.play();
    await onPlayRequested?.call();
  }

  @override
  Future<void> pause() async {
    if (SoundHubClient.instance.roomTransport('pause')) return;
    final controller = car;
    if (controller != null) return controller.pause();
    await onPauseRequested?.call();
  }

  @override
  Future<void> stop() async {
    if (SoundHubClient.instance.roomTransport('pause')) return;
    final controller = car;
    if (controller != null) return controller.stop();
    await onStopRequested?.call();
  }

  @override
  Future<void> skipToNext() async {
    if (SoundHubClient.instance.roomTransport('next')) return;
    final controller = car;
    if (controller != null) return controller.next();
    await onSkipNextRequested?.call();
  }

  @override
  Future<void> skipToPrevious() async {
    if (SoundHubClient.instance.roomTransport('prev')) return;
    final controller = car;
    if (controller != null) return controller.previous();
    await onSkipPreviousRequested?.call();
  }

  @override
  Future<void> seek(Duration position) async {
    if (SoundHubClient.instance.roomTransport(
      'seek',
      positionMs: position.inMilliseconds,
    )) {
      return;
    }
    final controller = car;
    if (controller != null) return controller.seek(position);
    await onSeekRequested?.call(position);
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    final controller = car;
    if (controller != null) {
      return controller.library.children(parentMediaId);
    }
    if (parentMediaId == AudioService.browsableRootId ||
        parentMediaId == _rootId) {
      return const [
        MediaItem(
          id: _queueId,
          title: 'Now Playing Queue',
          album: 'Millitop',
          playable: false,
        ),
        MediaItem(
          id: _libraryId,
          title: 'Library Songs',
          album: 'Millitop',
          playable: false,
        ),
      ];
    }
    if (parentMediaId == _queueId) {
      return _queueItems;
    }
    if (parentMediaId == _libraryId) {
      return _libraryItems;
    }
    return const [];
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => await car?.library.search(query) ?? const [];

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => car?.playFromSearch(query);

  @override
  Future<void> playMediaItem(MediaItem mediaItem) =>
      playFromMediaId(mediaItem.id, mediaItem.extras);

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final controller = car;
    if (controller != null && CarMediaId.parse(mediaId) != null) {
      return controller.playFromMediaId(mediaId);
    }
    final callback = onPlayMediaIdRequested;
    if (callback != null) {
      await callback(mediaId);
    }
  }

  @override
  void nowPlaying(MediaItem item) => mediaItem.add(item);

  @override
  void state({
    required bool playing,
    required Duration position,
    bool buffering = false,
    String? error,
  }) {
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.stop,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.playFromMediaId,
          MediaAction.playFromSearch,
        },
        processingState: error != null
            ? AudioProcessingState.error
            : buffering
            ? AudioProcessingState.buffering
            : AudioProcessingState.ready,
        playing: error == null && playing,
        updatePosition: position,
        speed: playing ? 1.0 : 0.0,
        errorCode: error == null ? null : 1,
        errorMessage: error,
      ),
    );
  }

  void clear() {
    mediaItem.add(null);
    queue.add(const []);
    _queueItems = const [];
    _libraryItems = const [];
    _currentQueueIndex = 0;
    _pushedAt = null;
    playbackState.add(
      playbackState.value.copyWith(
        playing: false,
        processingState: AudioProcessingState.idle,
        queueIndex: 0,
      ),
    );
  }
}

Future<void> initializeAudioBackgroundService() async {
  try {
    final service = AudioBackgroundService.instance;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Android Auto: browse tree, voice search and Mavae, with no screen open.
      service.car ??= CarController(
        library: CarLibrary(),
        music: AppCarMusicPlayer(screen: service.screenHooks),
        podcasts: AppCarPodcastPlayer(),
        mavae: AppCarMavae(),
        sink: service,
      );
    }
    await AudioService.init(
      builder: () => service,
      config: AudioServiceConfig(
        androidNotificationChannelId: 'com.millitop.music.playback',
        androidNotificationChannelName: 'Music Playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        androidBrowsableRootExtras: const {
          'android.media.browse.SEARCH_SUPPORTED': true,
          AndroidContentStyle.supportedKey: true,
          AndroidContentStyle.browsableHintKey:
              AndroidContentStyle.listItemHintValue,
          AndroidContentStyle.playableHintKey:
              AndroidContentStyle.listItemHintValue,
        },
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
    await service.initialize();
  } catch (error) {
    debugPrint('Audio background initialization failed: $error');
  }
}
