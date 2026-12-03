import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

import '../features/millitop_ai/ai_models.dart';
import '../features/millitop_ai/mavae_agent_service.dart';
import '../features/millitop_ai/mavae_own_voice.dart';
import '../services/app_log.dart';
import '../services/music_mini_player.dart';
import '../services/music_service.dart';
import '../services/podcast_playback.dart';
import '../services/podcast_service.dart';
import 'car_library.dart';
import 'car_media_id.dart';

/// Music playback for the car: the Music screen when it is open, otherwise the
/// app's own background player.
abstract class CarMusicPlayer implements Listenable {
  /// True when the Music screen is open and publishes its own state.
  bool get screenOwnsPlayback;
  Future<void> playQueue(
    List<MusicTrack> tracks,
    int index,
    MusicServerConfig config,
  );
  Future<void> play();
  Future<void> pause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(Duration position);
  Future<void> stop();
  MusicTrack? get current;
  bool get playing;
  bool get buffering;
  Duration get position;
  Duration get duration;
  Uri? artFor(MusicTrack track);
}

abstract class CarPodcastPlayer implements Listenable {
  Future<void> play(int profileId, PodcastEpisode episode);
  Future<void> toggle();
  Future<void> seek(Duration position);
  Future<void> stop();
  PodcastEpisode? get current;
  bool get playing;
  bool get buffering;
  Duration get position;
  Duration get duration;
}

class CarMavaeAnswer {
  const CarMavaeAnswer({
    required this.text,
    this.tracks = const [],
    this.needsPhone = false,
  });
  final String text;
  final List<MusicTrack> tracks;

  /// Mavae wants a confirmation the car can't give (e.g. scheduling).
  final bool needsPhone;
}

abstract class CarMavae {
  Future<CarMavaeAnswer> ask(int profileId, String question);
  Future<void> speak(String text);
  Future<void> stopSpeaking();
}

/// Where the car's now-playing card and transport state go (the media session).
abstract class CarSessionSink {
  void nowPlaying(MediaItem item);
  void state({
    required bool playing,
    required Duration position,
    bool buffering = false,
    String? error,
  });
}

enum CarSource { none, music, podcast, mavae }

/// Everything Android Auto can ask for: browsing, voice search, transport and
/// Mavae. Independent of the UI, so it works with the phone locked.
class CarController {
  CarController({
    required this.library,
    required this.music,
    required this.podcasts,
    required this.mavae,
    required this.sink,
    Random? random,
  }) : _random = random ?? Random() {
    music.addListener(_onMusicChanged);
    podcasts.addListener(_onPodcastChanged);
  }

  final CarLibrary library;
  final CarMusicPlayer music;
  final CarPodcastPlayer podcasts;
  final CarMavae mavae;
  final CarSessionSink sink;
  final Random _random;
  CarSource active = CarSource.none;
  int _mavaeTurn = 0;

  static final _mavaeLead = RegExp(
    r'^\s*(?:hey\s+|ok\s+)?(?:play\s+|ask\s+)?(?:mavae|mave|maveh|mavay|mavey|may\s?vay)\b[\s,:]*(?:to\s+)?',
    caseSensitive: false,
  );
  static final _question = RegExp(
    r"^\s*(what|what's|whats|who|who's|when|where|why|how|is|are|can|could|should|would|will|do|does|did|tell|remind|read|schedule|record|add|set|turn|explain)\b",
    caseSensitive: false,
  );
  static final _playLead = RegExp(
    r'^\s*(?:play|listen\s+to|put\s+on|shuffle)\s+',
    caseSensitive: false,
  );

  /// The question for Mavae, or null when [query] is a music request.
  /// "ask Mavae ..." and spoken questions go to Mavae; "play ..." does not.
  static String? mavaeQuestion(String query) {
    final text = query.trim();
    final lead = _mavaeLead.firstMatch(text);
    if (lead != null) {
      final rest = text.substring(lead.end).trim();
      return rest.isEmpty ? 'Hi Mavae' : rest;
    }
    if (_playLead.hasMatch(text)) return null;
    if (text.endsWith('?') || _question.hasMatch(text)) return text;
    return null;
  }

  /// Android Auto tapped an item (or Google Assistant resolved one).
  Future<void> playFromMediaId(String mediaId) async {
    final id = CarMediaId.parse(mediaId);
    if (id == null) {
      return;
    }
    try {
      switch (id.kind) {
        case CarMediaId.track:
          final ctx = id['ctx'] ?? '';
          final tracks = await library.tracksFor(ctx);
          var index = int.tryParse(id['i'] ?? '') ?? 0;
          if (index < 0 ||
              index >= tracks.length ||
              tracks[index].id != id['id']) {
            index = tracks.indexWhere((t) => t.id == id['id']);
          }
          if (index < 0) {
            _error("That song isn't available any more.");
            return;
          }
          await _playMusic(tracks, index);
        case CarMediaId.shuffle:
          final tracks = [...await library.tracksFor(id['ctx'] ?? 'library')]
            ..shuffle(_random);
          await _playMusic(tracks, 0);
        case CarMediaId.station:
          await _playMusic(await library.tracksFor('station~${id['id']}'), 0);
        case CarMediaId.episode:
          final episode = await library.episodeFor(
            id['show'] ?? '',
            id['id'] ?? '',
          );
          if (episode == null) {
            _error("That episode isn't available any more.");
            return;
          }
          await _playEpisode(episode);
        case CarMediaId.ask:
          await askMavae(id['q'] ?? '');
        case CarMediaId.notice:
          _error(id['m'] ?? 'Open MILLITOP TV on your phone.');
      }
    } on CarSetupRequired catch (error) {
      _error(error.message);
    } catch (error, stack) {
      AppLog.error(
        LogCategory.playback,
        'Android Auto could not play $mediaId',
        error: error,
        stackTrace: stack,
      );
      _error(
        "Couldn't start that. Check your phone's connection and try again.",
      );
    }
  }

  /// "Hey Google, play ... on MILLITOP TV" and the car's voice search.
  Future<void> playFromSearch(String query) async {
    final text = query.trim();
    AppLog.event('car.voice_search', props: {'chars': text.length});
    try {
      if (text.isEmpty) {
        // "Play MILLITOP TV": pick up where you left off, else shuffle favourites.
        if (active == CarSource.music && music.current != null) {
          await music.play();
          return;
        }
        final favourites = [...await library.tracksFor('favorites')]
          ..shuffle(_random);
        final pool = favourites.isNotEmpty
            ? favourites
            : await library.tracksFor('library');
        await _playMusic(pool, 0);
        return;
      }
      final question = mavaeQuestion(text);
      if (question != null) {
        await askMavae(question);
        return;
      }
      final request = text.replaceFirst(_playLead, '').trim();
      final shows = await library.matchingShows(request);
      if (shows.isNotEmpty &&
          RegExp(r'podcast|episode', caseSensitive: false).hasMatch(text)) {
        final latest = await library.latestEpisode(shows.first);
        if (latest != null) {
          await _playEpisode(latest);
          return;
        }
      }
      final songs = await library.tracksFor('search~$request');
      if (songs.isNotEmpty) {
        await _playMusic(songs, 0);
        return;
      }
      if (shows.isNotEmpty) {
        final latest = await library.latestEpisode(shows.first);
        if (latest != null) {
          await _playEpisode(latest);
          return;
        }
      }
      // Nothing matched: Mavae finds it or explains.
      await askMavae(text);
    } on CarSetupRequired catch (error) {
      _error(error.message);
    } catch (error, stack) {
      AppLog.error(
        LogCategory.playback,
        'Android Auto voice search failed',
        error: error,
        stackTrace: stack,
      );
      _error("Couldn't search right now. Check your phone's connection.");
    }
  }

  /// Asks Mavae, speaks her answer in the car, then plays any music she found.
  Future<void> askMavae(String question) async {
    final turn = ++_mavaeTurn;
    final profile = await library.profile();
    if (profile == null) {
      _error(CarLibrary.profileMessage);
      return;
    }
    await _pauseOthers(CarSource.mavae);
    active = CarSource.mavae;
    sink.nowPlaying(_mavaeItem('Mavae', 'Thinking about “$question”'));
    sink.state(playing: true, position: Duration.zero, buffering: true);
    AppLog.event('car.mavae.ask', props: {'chars': question.length});
    CarMavaeAnswer answer;
    try {
      answer = await mavae.ask(profile, question);
    } catch (error) {
      AppLog.warn(
        LogCategory.app,
        'Mavae unavailable in the car',
        error: error,
      );
      answer = const CarMavaeAnswer(
        text: "Sorry, I can't reach my brain right now. Try again in a moment.",
      );
    }
    if (turn != _mavaeTurn) return;
    // Two sentences at most while driving; the full reply is on screen.
    final spoken = [
      mavaeSentences(answer.text).take(2).join(' '),
      if (answer.needsPhone)
        "I've left that on your phone to confirm when you've stopped.",
    ].join(' ');
    sink.nowPlaying(_mavaeItem('Mavae', answer.text));
    sink.state(playing: true, position: Duration.zero);
    try {
      await mavae.speak(spoken);
    } catch (error) {
      AppLog.warn(
        LogCategory.app,
        'Mavae could not speak in the car',
        error: error,
      );
    }
    if (turn != _mavaeTurn) return;
    if (answer.tracks.isNotEmpty) {
      await _playMusic(answer.tracks, 0);
      return;
    }
    sink.state(playing: false, position: Duration.zero);
  }

  // Transport controls from the car, steering wheel and notification.
  Future<void> play() async {
    switch (active) {
      case CarSource.podcast:
        if (!podcasts.playing) await podcasts.toggle();
      case CarSource.mavae:
        break;
      case CarSource.music:
      case CarSource.none:
        if (music.current != null || music.screenOwnsPlayback) {
          // Resumes what is queued; the Music screen ignores it when it
          // has nothing queued.
          await music.play();
        } else {
          // A bare Play key (Bluetooth connecting, a headset button, a key
          // meant for another music app) must not start music by itself.
          // "Play MILLITOP TV" by voice still does, through playFromSearch.
          AppLog.event(
            'car.play_ignored',
            props: {'reason': 'nothing_queued', 'active': active.name},
          );
        }
    }
  }

  Future<void> pause() async {
    switch (active) {
      case CarSource.podcast:
        if (podcasts.playing) await podcasts.toggle();
      case CarSource.mavae:
        _mavaeTurn++;
        await mavae.stopSpeaking();
        sink.state(playing: false, position: Duration.zero);
      case CarSource.music:
      case CarSource.none:
        await music.pause();
    }
  }

  Future<void> stop() async {
    _mavaeTurn++;
    await mavae.stopSpeaking();
    await music.stop();
    await podcasts.stop();
    active = CarSource.none;
    sink.state(playing: false, position: Duration.zero);
  }

  Future<void> next() async {
    if (active == CarSource.podcast) {
      await podcasts.seek(podcasts.position + const Duration(seconds: 30));
    } else {
      await music.next();
    }
  }

  Future<void> previous() async {
    if (active == CarSource.podcast) {
      final back = podcasts.position - const Duration(seconds: 15);
      await podcasts.seek(back.isNegative ? Duration.zero : back);
    } else {
      await music.previous();
    }
  }

  Future<void> seek(Duration position) async {
    if (active == CarSource.podcast) {
      await podcasts.seek(position);
    } else {
      await music.seek(position);
    }
  }

  Future<void> _playMusic(List<MusicTrack> tracks, int index) async {
    if (tracks.isEmpty) {
      _error('Nothing to play there yet.');
      return;
    }
    final config = await library.requireMusicConfig();
    await _pauseOthers(CarSource.music);
    active = CarSource.music;
    await music.playQueue(tracks, index, config);
    _onMusicChanged();
  }

  Future<void> _playEpisode(PodcastEpisode episode) async {
    final profile = await library.profile();
    if (profile == null) {
      _error(CarLibrary.profileMessage);
      return;
    }
    await _pauseOthers(CarSource.podcast);
    active = CarSource.podcast;
    await podcasts.play(profile, episode);
    _onPodcastChanged();
  }

  Future<void> _pauseOthers(CarSource next) async {
    if (next != CarSource.mavae) {
      _mavaeTurn++;
      await mavae.stopSpeaking();
    }
    if (next != CarSource.music && music.playing) await music.pause();
    if (next != CarSource.podcast && podcasts.playing) await podcasts.toggle();
  }

  void _onMusicChanged() {
    if (active != CarSource.music || music.screenOwnsPlayback) return;
    final track = music.current;
    if (track == null) return;
    sink.nowPlaying(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: track.artist,
        album: track.album,
        duration: music.duration > Duration.zero
            ? music.duration
            : (track.durationSeconds > 0
                  ? Duration(seconds: track.durationSeconds)
                  : null),
        artUri: music.artFor(track),
      ),
    );
    sink.state(
      playing: music.playing,
      position: music.position,
      buffering: music.buffering,
    );
  }

  void _onPodcastChanged() {
    if (active != CarSource.podcast) return;
    final episode = podcasts.current;
    if (episode == null) return;
    final item = library.episodeItem(episode);
    sink.nowPlaying(
      podcasts.duration > Duration.zero
          ? item.copyWith(duration: podcasts.duration)
          : item,
    );
    sink.state(
      playing: podcasts.playing,
      position: podcasts.position,
      buffering: podcasts.buffering,
    );
  }

  void _error(String message) {
    sink.state(playing: false, position: Duration.zero, error: message);
  }

  MediaItem _mavaeItem(String title, String text) => MediaItem(
    id: CarMediaId(CarMediaId.ask, const {}).encoded,
    title: title,
    artist: text,
    displayTitle: title,
    displaySubtitle: text,
    displayDescription: text,
  );

  void dispose() {
    music.removeListener(_onMusicChanged);
    podcasts.removeListener(_onPodcastChanged);
  }
}

/// Real music playback: the Music screen when open, else the mini player.
class AppCarMusicPlayer extends ChangeNotifier implements CarMusicPlayer {
  AppCarMusicPlayer({required this.screen, MusicMiniPlayerService? mini})
    : _mini = mini ?? MusicMiniPlayerService.instance {
    _mini.addListener(notifyListeners);
  }

  /// Hooks the Music screen installs while it is open.
  final CarScreenHooks screen;
  final MusicMiniPlayerService _mini;

  @override
  bool get screenOwnsPlayback => screen.playQueue != null;

  @override
  Future<void> playQueue(
    List<MusicTrack> tracks,
    int index,
    MusicServerConfig config,
  ) async {
    final viaScreen = screen.playQueue;
    if (viaScreen != null) {
      await viaScreen(tracks, index);
    } else {
      await _mini.playQueue(tracks, index, config);
    }
  }

  @override
  Future<void> play() async =>
      screen.play != null ? screen.play!() : _mini.play();
  @override
  Future<void> pause() async =>
      screen.pause != null ? screen.pause!() : _mini.pause();
  @override
  Future<void> next() async =>
      screen.next != null ? screen.next!() : _mini.playNext();
  @override
  Future<void> previous() async =>
      screen.previous != null ? screen.previous!() : _mini.playPrevious();
  @override
  Future<void> seek(Duration position) async =>
      screen.seek != null ? screen.seek!(position) : _mini.seek(position);
  @override
  Future<void> stop() async =>
      screen.stop != null ? screen.stop!() : _mini.stop();
  @override
  MusicTrack? get current => _mini.activeTrack;
  @override
  bool get playing => _mini.playing;
  @override
  bool get buffering => _mini.buffering;
  @override
  Duration get position => _mini.position;
  @override
  Duration get duration => _mini.duration;
  @override
  Uri? artFor(MusicTrack track) => Uri.tryParse(_mini.coverArtUrl(track) ?? '');
}

/// Transport hooks the Music screen installs while it is open.
class CarScreenHooks {
  Future<void> Function()? play, pause, stop, next, previous;
  Future<void> Function(Duration position)? seek;
  Future<void> Function(List<MusicTrack> tracks, int index)? playQueue;
}

class AppCarPodcastPlayer extends ChangeNotifier implements CarPodcastPlayer {
  AppCarPodcastPlayer({PodcastPlayback? playback})
    : _playback = playback ?? PodcastPlayback.instance {
    _playback.addListener(notifyListeners);
  }
  final PodcastPlayback _playback;

  @override
  Future<void> play(int profileId, PodcastEpisode episode) async {
    if (_playback.profileId != profileId) {
      await _playback.initialize(profileId);
    }
    await _playback.play(episode);
  }

  @override
  Future<void> toggle() => _playback.toggle();
  @override
  Future<void> seek(Duration position) => _playback.seek(position);
  @override
  Future<void> stop() async {
    if (_playback.playing) await _playback.toggle();
  }

  @override
  PodcastEpisode? get current => _playback.active;
  @override
  bool get playing => _playback.playing;
  @override
  bool get buffering => _playback.buffering || _playback.opening;
  @override
  Duration get position => _playback.position;
  @override
  Duration get duration => _playback.duration;
}

/// Mavae in the car: the same agent as the app, speaking in her own voice.
class AppCarMavae implements CarMavae {
  AppCarMavae({MavaeOwnVoiceSynthesizer? voice})
    : _voice = voice ?? MavaeOwnVoiceSynthesizer();
  final MavaeOwnVoiceSynthesizer _voice;
  bool _voiceReady = false;
  final Map<int, List<AiMessage>> _history = {};

  @override
  Future<CarMavaeAnswer> ask(int profileId, String question) async {
    final history = _history.putIfAbsent(profileId, () => []);
    history.add(AiMessage(role: AiRole.user, text: question));
    final reply = await MavaeAgentService(profileId: profileId).reply(
      AiRequest(
        profileId: '$profileId',
        messages: history.length > 12
            ? history.sublist(history.length - 12)
            : history,
      ),
    );
    history.add(AiMessage(role: AiRole.assistant, text: reply.text));
    final ids = {
      for (final match in reply.media)
        if (match.mediaType == 'music') match.mediaId,
    };
    var tracks = const <MusicTrack>[];
    if (ids.isNotEmpty) {
      final library = await MusicService().loadLibraryCache(profileId);
      tracks = [
        for (final t in library)
          if (ids.contains(t.id)) t,
      ];
    }
    return CarMavaeAnswer(
      text: reply.text,
      tracks: tracks,
      needsPhone: reply.proposal != null,
    );
  }

  @override
  Future<void> speak(String text) async {
    if (!_voiceReady) {
      _voiceReady = true;
      await _voice.initialize(
        onStart: () {},
        onComplete: () {},
        onError: (_) {},
      );
      await _voice.listVoices();
      await _voice.applyVoiceSettings(
        voice: mavaeOwnVoice,
        rate: 0.5,
        volume: 1,
        pitch: 1,
        usePitch: false,
      );
    }
    await _voice.speak(text);
  }

  @override
  Future<void> stopSpeaking() => _voice.stop();
}
