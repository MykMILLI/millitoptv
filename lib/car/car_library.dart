import 'package:audio_service/audio_service.dart';

import '../services/home_preferences.dart';
import '../services/music_service.dart';
import '../services/podcast_service.dart';
import '../services/service_features.dart';
import 'car_media_id.dart';

typedef CarPlaylistSummary = ({
  String id,
  String name,
  int songCount,
  String? coverArtId,
});

/// The music server calls the car needs, behind an interface for tests.
abstract class CarMusicSource {
  Future<List<CarPlaylistSummary>> playlists();
  Future<List<MusicTrack>> playlistTracks(String playlistId);
  Future<List<MusicTrack>> favorites();
  Future<List<MusicTrack>> search(String query);
  Future<List<MusicTrack>> random();
  Uri? coverArt(String? coverArtId);
}

class NavidromeCarMusicSource implements CarMusicSource {
  NavidromeCarMusicSource(MusicServerConfig config)
    : _client = NavidromeClient(config);
  final NavidromeClient _client;

  @override
  Future<List<CarPlaylistSummary>> playlists() => _client.playlistSummaries();
  @override
  Future<List<MusicTrack>> playlistTracks(String playlistId) async =>
      (await _client.playlistById(playlistId)).tracks;
  @override
  Future<List<MusicTrack>> favorites() => _client.starredSongs();
  @override
  Future<List<MusicTrack>> search(String query) =>
      _client.searchSongs(query, limit: 40);
  @override
  Future<List<MusicTrack>> random() => _client.randomSongs(limit: 60);
  @override
  Uri? coverArt(String? coverArtId) {
    final id = coverArtId?.trim() ?? '';
    return id.isEmpty ? null : _client.coverArtUri(id);
  }
}

/// Raised when the car asks for something the phone has to set up first.
class CarSetupRequired implements Exception {
  const CarSetupRequired(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A Mavae shortcut shown in the car.
class CarMavaePreset {
  const CarMavaePreset(this.title, this.question, {this.subtitle});
  final String title;
  final String question;
  final String? subtitle;
}

/// Builds the Android Auto browse tree and search results from the signed-in
/// profile's music server, history and podcasts. Works without any screen
/// open (the car usually starts the app in the background).
class CarLibrary {
  CarLibrary({
    Future<int?> Function()? profileId,
    Future<MusicServerConfig?> Function(int profileId)? musicConfig,
    CarMusicSource Function(MusicServerConfig config)? musicSource,
    Future<List<MusicTrack>> Function(int profileId)? recentlyPlayed,
    Future<List<MusicStation>> Function(int profileId)? stations,
    Future<PodcastLibrary> Function(int profileId)? podcastLibrary,
    Future<List<PodcastEpisode>> Function(PodcastShow show)? showEpisodes,
    DateTime Function()? now,
    this.cacheFor = const Duration(minutes: 5),
  }) : _profileId = profileId ?? HomePreferences().lastActiveProfileId,
       _musicConfig = musicConfig ?? MusicService().config,
       _musicSource = musicSource ?? NavidromeCarMusicSource.new,
       _recentlyPlayed = recentlyPlayed ?? MusicService().recentlyPlayed,
       _stations = stations ?? MusicService().stations,
       _podcastLibrary = podcastLibrary ?? PodcastStore().load,
       _showEpisodes = showEpisodes ?? PodcastCatalog().episodes,
       _now = now ?? DateTime.now;

  final Future<int?> Function() _profileId;
  final Future<MusicServerConfig?> Function(int) _musicConfig;
  final CarMusicSource Function(MusicServerConfig) _musicSource;
  final Future<List<MusicTrack>> Function(int) _recentlyPlayed;
  final Future<List<MusicStation>> Function(int) _stations;
  final Future<PodcastLibrary> Function(int) _podcastLibrary;
  final Future<List<PodcastEpisode>> Function(PodcastShow) _showEpisodes;
  final DateTime Function() _now;
  final Duration cacheFor;

  static const signInMessage =
      'Open MILLITOP TV on your phone and sign in to Music to listen in the car.';
  static const profileMessage =
      'Open MILLITOP TV on your phone and pick a profile to use it in the car.';

  static const mavaePresets = [
    CarMavaePreset(
      'Play something for my drive',
      'Play something good for my drive',
      subtitle: 'Mavae picks from your library',
    ),
    CarMavaePreset(
      "What's on my calendar today?",
      "What's on my calendar today?",
      subtitle: 'From Home Hub',
    ),
    CarMavaePreset(
      'What should I listen to?',
      'Suggest something from my music I have not played in a while',
    ),
    CarMavaePreset(
      'What can you do in the car?',
      'Briefly, what can you help me with while I am driving?',
    ),
  ];

  static const _groupKey =
      'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const _playbackStatusKey = 'android.media.extra.PLAYBACK_STATUS';

  /// Lets one row use a different layout from its siblings (for example the
  /// shuffle shortcuts as list rows above a grid of recent albums).
  static const _singleItemStyleKey =
      'android.media.browse.CONTENT_STYLE_SINGLE_ITEM_HINT';

  /// Android's CONTENT_STYLE_CATEGORY_LIST_ITEM. Cars apply it to browsable
  /// children only (folders drawn as icon + title rows).
  static const _categoryListStyle = 3;

  /// Package that owns the `ic_auto_*` vector icons (white, tinted by the car).
  static const iconPackage = 'com.technxit.millitoptv';
  static Uri icon(String name) =>
      Uri.parse('android.resource://$iconPackage/drawable/$name');

  int? _cachedProfile;
  MusicServerConfig? _config;
  CarMusicSource? _source;
  final Map<String, (DateTime, List<MusicTrack>)> _contexts = {};
  final Map<String, (DateTime, List<PodcastEpisode>)> _episodes = {};
  (DateTime, List<CarPlaylistSummary>)? _playlists;

  /// The profile the car plays for (the last one used on this phone).
  Future<int?> profile() => _profileId();

  Future<CarMusicSource> _music() async {
    final profile = await _profileId();
    if (profile == null) {
      throw const CarSetupRequired(profileMessage);
    }
    if (_cachedProfile != profile || _source == null) {
      final config = await _musicConfig(profile);
      if (config == null) {
        throw const CarSetupRequired(signInMessage);
      }
      _cachedProfile = profile;
      _config = config;
      _source = _musicSource(config);
      _contexts.clear();
      _playlists = null;
    }
    return _source!;
  }

  /// The music server settings in use (for building stream URLs).
  MusicServerConfig? get musicConfig => _config;

  /// Loads the profile's music server settings, or throws [CarSetupRequired].
  Future<MusicServerConfig> requireMusicConfig() async {
    await _music();
    return _config!;
  }

  bool _fresh(DateTime at) => _now().difference(at) < cacheFor;

  /// Root tabs, then folders and playable items below them.
  Future<List<MediaItem>> children(String parentId) async {
    if (parentId == AudioService.browsableRootId ||
        parentId == AudioService.recentRootId) {
      // Android Auto may run apart from the app, so read the saved answer.
      await ServiceFeatures.instance.load();
      final features = ServiceFeatures.instance;
      return [
        if (features.musicOn)
        _folder(
          const CarMediaId(CarMediaId.listenNow),
          'Listen now',
          art: icon('ic_auto_listen'),
          // Recent albums as a grid of artwork.
          childStyle: AndroidContentStyle.gridItemHintValue,
        ),
        if (features.musicOn)
        _folder(
          const CarMediaId(CarMediaId.library),
          'Library',
          art: icon('ic_auto_library'),
          childStyle: _categoryListStyle,
        ),
        if (features.podcastsOn)
        _folder(
          const CarMediaId(CarMediaId.podcasts),
          'Podcasts',
          art: icon('ic_auto_podcasts'),
        ),
        _folder(
          const CarMediaId(CarMediaId.mavae),
          'Mavae',
          art: icon('ic_auto_mavae'),
        ),
      ];
    }
    final id = CarMediaId.parse(parentId);
    if (id == null) {
      return const [];
    }
    try {
      switch (id.kind) {
        case CarMediaId.listenNow:
          return await _listenNow();
        case CarMediaId.library:
          return [
            _folder(
              const CarMediaId(CarMediaId.playlists),
              'Playlists',
              subtitle: 'Your playlists',
              art: icon('ic_auto_playlists'),
              childStyle: AndroidContentStyle.gridItemHintValue,
            ),
            _folder(
              const CarMediaId(CarMediaId.favorites),
              'Favourites',
              subtitle: 'Songs you starred',
              art: icon('ic_auto_favorite'),
            ),
            _folder(
              const CarMediaId(CarMediaId.stations),
              'Stations',
              subtitle: 'Radio from a song',
              art: icon('ic_auto_station'),
            ),
          ];
        case CarMediaId.playlists:
          final source = await _music();
          final cached = _playlists;
          final list = cached != null && _fresh(cached.$1)
              ? cached.$2
              : (_playlists = (_now(), await source.playlists())).$2;
          if (list.isEmpty) {
            return [
              _notice('No playlists yet. Make one in Music on your phone.'),
            ];
          }
          return [
            for (final p in list)
              _folder(
                CarMediaId(CarMediaId.playlist, {'id': p.id}),
                p.name,
                subtitle: p.songCount == 1 ? '1 song' : '${p.songCount} songs',
                art: source.coverArt(p.coverArtId),
              ),
          ];
        case CarMediaId.playlist:
          return await _trackList('playlist~${id['id']}');
        case CarMediaId.favorites:
          return await _trackList('favorites');
        case CarMediaId.stations:
          final profile = await _requireProfile();
          final stations = await _stations(profile);
          if (stations.isEmpty) {
            return [
              _notice('No stations yet. Start radio from a song in Music.'),
            ];
          }
          return [
            for (final s in stations)
              MediaItem(
                id: CarMediaId(CarMediaId.station, {'id': s.id}).encoded,
                title: s.name,
                artist: 'Station from ${s.seedTitle}',
                artUri: icon('ic_auto_station'),
                playable: true,
              ),
          ];
        case CarMediaId.podcasts:
          return await _podcasts();
        case CarMediaId.show:
          return await _showItems(id['id'] ?? '');
        case CarMediaId.mavae:
          return [
            for (final preset in mavaePresets)
              MediaItem(
                id: CarMediaId(CarMediaId.ask, {'q': preset.question}).encoded,
                title: preset.title,
                artist: preset.subtitle ?? 'Ask Mavae',
                artUri: icon('ic_auto_ask'),
                playable: true,
                extras: const {_groupKey: 'Ask Mavae'},
              ),
            _notice(
              'Tip: press the microphone and say "Ask Mavae" and your question.',
            ),
          ];
      }
    } on CarSetupRequired catch (error) {
      return [_notice(error.message)];
    }
    return const [];
  }

  Future<int> _requireProfile() async {
    final profile = await _profileId();
    if (profile == null) {
      throw const CarSetupRequired(profileMessage);
    }
    return profile;
  }

  Future<List<MediaItem>> _listenNow() async {
    final source = await _music();
    final profile = await _requireProfile();
    final items = <MediaItem>[
      MediaItem(
        id: const CarMediaId(CarMediaId.shuffle, {'ctx': 'favorites'}).encoded,
        title: 'Shuffle my favourites',
        artUri: icon('ic_auto_shuffle'),
        playable: true,
        extras: const {
          _groupKey: 'Quick play',
          _singleItemStyleKey: AndroidContentStyle.listItemHintValue,
        },
      ),
      MediaItem(
        id: const CarMediaId(CarMediaId.shuffle, {'ctx': 'library'}).encoded,
        title: 'Shuffle my library',
        artUri: icon('ic_auto_shuffle'),
        playable: true,
        extras: const {
          _groupKey: 'Quick play',
          _singleItemStyleKey: AndroidContentStyle.listItemHintValue,
        },
      ),
    ];
    final recent = await _recentlyPlayed(profile);
    _contexts['recent'] = (_now(), recent);
    for (var i = 0; i < recent.length && i < 30; i++) {
      items.add(
        _trackItem('recent', i, recent[i], source, group: 'Recently played'),
      );
    }
    return items;
  }

  Future<List<MediaItem>> _trackList(String ctx) async {
    final source = await _music();
    final tracks = await tracksFor(ctx);
    if (tracks.isEmpty) {
      return [_notice('Nothing here yet.')];
    }
    return [
      if (tracks.length > 1)
        MediaItem(
          id: CarMediaId(CarMediaId.shuffle, {'ctx': ctx}).encoded,
          title: 'Shuffle all',
          artUri: icon('ic_auto_shuffle'),
          playable: true,
        ),
      for (var i = 0; i < tracks.length && i < 200; i++)
        _trackItem(ctx, i, tracks[i], source),
    ];
  }

  /// The ordered tracks behind a context id (the list a car item was in).
  Future<List<MusicTrack>> tracksFor(String ctx) async {
    final cached = _contexts[ctx];
    if (cached != null && _fresh(cached.$1)) {
      return cached.$2;
    }
    final source = await _music();
    final List<MusicTrack> tracks;
    if (ctx.startsWith('playlist~')) {
      tracks = await source.playlistTracks(ctx.substring(9));
    } else if (ctx == 'favorites') {
      tracks = await source.favorites();
    } else if (ctx == 'library') {
      tracks = await source.random();
    } else if (ctx == 'recent') {
      tracks = await _recentlyPlayed(await _requireProfile());
    } else if (ctx.startsWith('search~')) {
      tracks = await source.search(ctx.substring(7));
    } else if (ctx.startsWith('station~')) {
      final stations = await _stations(await _requireProfile());
      tracks =
          stations.where((s) => s.id == ctx.substring(8)).firstOrNull?.queue ??
          const [];
    } else {
      tracks = const [];
    }
    _contexts[ctx] = (_now(), tracks);
    return tracks;
  }

  Future<List<MediaItem>> _podcasts() async {
    final profile = await _requireProfile();
    final library = await _podcastLibrary(profile);
    final items = <MediaItem>[];
    List<PodcastResumeEntry> resume = const [];
    try {
      resume = library.resumableEpisodes;
    } catch (_) {}
    for (final entry in resume.take(5)) {
      items.add(
        _episodeItem(entry.episode, group: 'Continue listening', started: true),
      );
    }
    for (final episode in library.queue.where((e) => !e.video).take(20)) {
      if (resume.any((r) => r.episode.key == episode.key)) continue;
      items.add(_episodeItem(episode, group: 'Up next'));
    }
    for (final show in library.following) {
      items.add(
        _folder(
          CarMediaId(CarMediaId.show, {'id': show.id}),
          show.title,
          subtitle: show.author,
          art: Uri.tryParse(show.artwork),
          group: 'Shows you follow',
          singleItemStyle: AndroidContentStyle.gridItemHintValue,
        ),
      );
    }
    if (items.isEmpty) {
      return [
        _notice(
          'Follow podcasts in MILLITOP TV on your phone to hear them here.',
        ),
      ];
    }
    return items;
  }

  Future<List<PodcastEpisode>> _episodesFor(PodcastShow show) async {
    final cached = _episodes[show.id];
    if (cached != null && _fresh(cached.$1)) {
      return cached.$2;
    }
    final episodes = (await _showEpisodes(
      show,
    )).where((e) => !e.video).toList();
    _episodes[show.id] = (_now(), episodes);
    return episodes;
  }

  Future<List<MediaItem>> _showItems(String showId) async {
    final profile = await _requireProfile();
    final library = await _podcastLibrary(profile);
    final show = library.following.where((s) => s.id == showId).firstOrNull;
    if (show == null) {
      return [_notice('This show is no longer followed.')];
    }
    final episodes = await _episodesFor(show);
    return [for (final e in episodes.take(50)) _episodeItem(e)];
  }

  /// Finds an episode the car listed (queue, resume list or a show's feed).
  Future<PodcastEpisode?> episodeFor(String showId, String episodeId) async {
    final profile = await _requireProfile();
    final library = await _podcastLibrary(profile);
    bool same(PodcastEpisode e) => e.show.id == showId && e.id == episodeId;
    final queued = library.queue.where(same).firstOrNull;
    if (queued != null) return queued;
    try {
      final resumed = library.resumableEpisodes
          .map((r) => r.episode)
          .where(same)
          .firstOrNull;
      if (resumed != null) return resumed;
    } catch (_) {}
    final show = library.following.where((s) => s.id == showId).firstOrNull;
    if (show == null) return null;
    return (await _episodesFor(show)).where(same).firstOrNull;
  }

  /// Followed shows whose title matches [query] (for voice search).
  Future<List<PodcastShow>> matchingShows(String query) async {
    final profile = await _profileId();
    if (profile == null) return const [];
    final words = query.toLowerCase();
    final library = await _podcastLibrary(profile);
    return library.following
        .where(
          (s) =>
              words.contains(s.title.toLowerCase()) ||
              s.title.toLowerCase().contains(words),
        )
        .toList();
  }

  /// Newest audio episode of [show].
  Future<PodcastEpisode?> latestEpisode(PodcastShow show) async =>
      (await _episodesFor(show)).firstOrNull;

  /// Car search: Ask Mavae first, then matching songs and followed shows.
  Future<List<MediaItem>> search(String query) async {
    final text = query.trim();
    if (text.isEmpty) {
      return const [];
    }
    final items = <MediaItem>[
      MediaItem(
        id: CarMediaId(CarMediaId.ask, {'q': text}).encoded,
        title: 'Ask Mavae',
        artist: '“$text”',
        playable: true,
      ),
    ];
    try {
      final source = await _music();
      final ctx = 'search~$text';
      final tracks = await tracksFor(ctx);
      for (var i = 0; i < tracks.length && i < 30; i++) {
        items.add(_trackItem(ctx, i, tracks[i], source, group: 'Songs'));
      }
    } on CarSetupRequired catch (error) {
      items.add(_notice(error.message));
    } catch (_) {
      items.add(_notice("Couldn't reach your music server."));
    }
    try {
      for (final show in await matchingShows(text)) {
        items.add(
          _folder(
            CarMediaId(CarMediaId.show, {'id': show.id}),
            show.title,
            subtitle: show.author,
            art: Uri.tryParse(show.artwork),
            group: 'Podcasts',
          ),
        );
      }
    } catch (_) {}
    return items;
  }

  MediaItem _folder(
    CarMediaId id,
    String title, {
    String? subtitle,
    Uri? art,
    String? group,
    int childStyle = AndroidContentStyle.listItemHintValue,
    int? singleItemStyle,
  }) => MediaItem(
    id: id.encoded,
    title: title,
    artist: subtitle,
    artUri: art,
    playable: false,
    extras: {
      AndroidContentStyle.playableHintKey: childStyle == _categoryListStyle
          ? AndroidContentStyle.listItemHintValue
          : childStyle,
      AndroidContentStyle.browsableHintKey: childStyle,
      _groupKey: ?group,
      _singleItemStyleKey: ?singleItemStyle,
    },
  );

  MediaItem _notice(String message) => MediaItem(
    id: CarMediaId(CarMediaId.notice, {'m': message}).encoded,
    title: message,
    playable: true,
  );

  MediaItem trackItem(String ctx, int index, MusicTrack track) =>
      _trackItem(ctx, index, track, _source);

  MediaItem _trackItem(
    String ctx,
    int index,
    MusicTrack track,
    CarMusicSource? source, {
    String? group,
  }) => MediaItem(
    id: CarMediaId(CarMediaId.track, {
      'ctx': ctx,
      'i': '$index',
      'id': track.id,
    }).encoded,
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: track.durationSeconds > 0
        ? Duration(seconds: track.durationSeconds)
        : null,
    artUri: source?.coverArt(track.coverArtId),
    playable: true,
    extras: {_groupKey: ?group},
  );

  MediaItem _episodeItem(
    PodcastEpisode episode, {
    String? group,
    bool started = false,
  }) => MediaItem(
    id: CarMediaId(CarMediaId.episode, {
      'show': episode.show.id,
      'id': episode.id,
    }).encoded,
    title: episode.title,
    artist: episode.show.title,
    duration: episode.duration > Duration.zero ? episode.duration : null,
    artUri: Uri.tryParse(
      episode.artwork.isNotEmpty ? episode.artwork : episode.show.artwork,
    ),
    playable: true,
    extras: {_groupKey: ?group, _playbackStatusKey: started ? 1 : 0},
  );

  /// Media item for an episode being played (now playing card).
  MediaItem episodeItem(PodcastEpisode episode) => _episodeItem(episode);
}
