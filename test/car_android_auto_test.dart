import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/car/car_controller.dart';
import 'package:millitop_tv/car/car_library.dart';
import 'package:millitop_tv/car/car_media_id.dart';
import 'package:millitop_tv/car/car_refresh.dart';
import 'package:millitop_tv/services/audio_background_service.dart';
import 'package:millitop_tv/services/music_service.dart';
import 'package:millitop_tv/services/podcast_service.dart';

MusicTrack _track(String id, {String artist = 'Band'}) => MusicTrack(
  id: id,
  title: 'Song $id',
  artist: artist,
  album: 'Album',
  durationSeconds: 200,
  coverArtId: 'art-$id',
);

const _config = MusicServerConfig(
  baseUrl: 'https://music.example',
  username: 'me',
  password: 'secret',
);

class _Source implements CarMusicSource {
  final calls = <String>[];
  @override
  Future<List<CarPlaylistSummary>> playlists() async => [
    (id: 'p1', name: 'Road trip', songCount: 2, coverArtId: 'c1'),
  ];
  @override
  Future<List<MusicTrack>> playlistTracks(String playlistId) async {
    calls.add('playlist $playlistId');
    return [_track('a'), _track('b')];
  }

  @override
  Future<List<MusicTrack>> favorites() async => [_track('f1'), _track('f2')];
  @override
  Future<List<MusicTrack>> search(String query) async {
    calls.add('search $query');
    return query.contains('beatles')
        ? [_track('s1', artist: 'The Beatles'), _track('s2')]
        : const [];
  }

  @override
  Future<List<MusicTrack>> random() async => [_track('r1')];
  @override
  Uri? coverArt(String? coverArtId) =>
      coverArtId == null ? null : Uri.parse('https://art/$coverArtId');
}

class _Music extends ChangeNotifier implements CarMusicPlayer {
  final log = <String>[];
  List<MusicTrack> queue = const [];
  int index = 0;
  bool _playing = false;
  @override
  bool screenOwnsPlayback = false;
  @override
  Future<void> playQueue(
    List<MusicTrack> tracks,
    int index,
    MusicServerConfig config,
  ) async {
    queue = tracks;
    this.index = index;
    _playing = true;
    log.add('queue ${tracks.map((t) => t.id).join(',')} @$index');
  }

  @override
  Future<void> play() async => log.add('play');
  @override
  Future<void> pause() async {
    _playing = false;
    log.add('pause');
  }

  @override
  Future<void> next() async => log.add('next');
  @override
  Future<void> previous() async => log.add('previous');
  @override
  Future<void> seek(Duration position) async => log.add('seek');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  MusicTrack? get current => queue.isEmpty ? null : queue[index];
  @override
  bool get playing => _playing;
  @override
  bool get buffering => false;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Uri? artFor(MusicTrack track) => null;
}

class _Podcasts extends ChangeNotifier implements CarPodcastPlayer {
  PodcastEpisode? playingEpisode;
  @override
  Future<void> play(int profileId, PodcastEpisode episode) async =>
      playingEpisode = episode;
  @override
  Future<void> toggle() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> stop() async {}
  @override
  PodcastEpisode? get current => playingEpisode;
  @override
  bool get playing => playingEpisode != null;
  @override
  bool get buffering => false;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => Duration.zero;
}

class _Mavae implements CarMavae {
  final asked = <String>[];
  final spoken = <String>[];
  CarMavaeAnswer answer = const CarMavaeAnswer(text: 'Hello.');
  @override
  Future<CarMavaeAnswer> ask(int profileId, String question) async {
    asked.add(question);
    return answer;
  }

  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stopSpeaking() async {}
}

class _Sink implements CarSessionSink {
  MediaItem? item;
  String? error;
  bool playing = false;
  @override
  void nowPlaying(MediaItem item) => this.item = item;
  @override
  void state({
    required bool playing,
    required Duration position,
    bool buffering = false,
    String? error,
  }) {
    this.playing = playing;
    this.error = error;
  }
}

const _show = PodcastShow(
  id: 'show1',
  title: 'Morning Brief',
  author: 'News Co',
  feedUrl: 'https://feed.example/rss',
  artwork: 'https://art/show1',
);
final _episode = PodcastEpisode(
  id: 'ep1',
  title: 'Monday',
  description: '',
  mediaUrl: 'https://audio/ep1.mp3',
  artwork: '',
  show: _show,
  video: false,
  published: DateTime(2026, 12, 1),
  duration: const Duration(minutes: 20),
);

CarLibrary _library({int? profile = 1, MusicServerConfig? config = _config}) =>
    CarLibrary(
      profileId: () async => profile,
      musicConfig: (_) async => config,
      musicSource: (_) => _Source(),
      recentlyPlayed: (_) async => [_track('recent1')],
      stations: (_) async => const [],
      podcastLibrary: (_) async =>
          PodcastLibrary(following: const [_show], queue: [_episode]),
      showEpisodes: (_) async => [_episode],
    );

({
  CarController car,
  _Music music,
  _Podcasts podcasts,
  _Mavae mavae,
  _Sink sink,
})
_controller({CarLibrary? library}) {
  final music = _Music();
  final podcasts = _Podcasts();
  final mavae = _Mavae();
  final sink = _Sink();
  final car = CarController(
    library: library ?? _library(),
    music: music,
    podcasts: podcasts,
    mavae: mavae,
    sink: sink,
    random: Random(1),
  );
  return (car: car, music: music, podcasts: podcasts, mavae: mavae, sink: sink);
}

void main() {
  test('media ids survive spaces, quotes and accents', () {
    const id = CarMediaId(CarMediaId.ask, {'q': "what's on? Beyoncé & Jay-Z"});
    final parsed = CarMediaId.parse(id.encoded)!;
    expect(parsed.kind, CarMediaId.ask);
    expect(parsed['q'], "what's on? Beyoncé & Jay-Z");
    expect(CarMediaId.parse('song-42'), isNull);
  });

  test(
    'voice queries go to Mavae only when they are questions or name her',
    () {
      expect(
        CarController.mavaeQuestion('ask Mavae what is on today'),
        'what is on today',
      );
      expect(CarController.mavaeQuestion('Mavae, play my mix'), 'play my mix');
      expect(
        CarController.mavaeQuestion("what's on my calendar"),
        "what's on my calendar",
      );
      expect(CarController.mavaeQuestion('play the beatles'), isNull);
      expect(
        CarController.mavaeQuestion("play Mavae what's on my calendar"),
        "what's on my calendar",
      );
      expect(CarController.mavaeQuestion('the beatles'), isNull);
    },
  );

  group('browse tree', () {
    test(
      'root has four tabs and Library lists playlists then tracks',
      () async {
        final library = _library();
        final root = await library.children(AudioService.browsableRootId);
        expect(root.map((i) => i.title), [
          'Listen now',
          'Library',
          'Podcasts',
          'Mavae',
        ]);
        expect(root.every((i) => i.playable == false), isTrue);

        final playlists = await library.children(
          const CarMediaId(CarMediaId.playlists).encoded,
        );
        expect(playlists.single.title, 'Road trip');
        final tracks = await library.children(playlists.single.id);
        expect(tracks.first.title, 'Shuffle all');
        expect(tracks.skip(1).map((i) => i.title), ['Song a', 'Song b']);
        expect(tracks[1].artUri.toString(), 'https://art/art-a');
      },
    );

    test('tabs carry icons and each section picks its own layout', () async {
      final library = _library();
      final root = await library.children(AudioService.browsableRootId);
      for (final tab in root) {
        expect(
          tab.artUri.toString(),
          startsWith('android.resource://com.example.millitop_tv/drawable/ic_auto_'),
          reason: '${tab.title} needs a tab icon',
        );
      }
      int? playableStyle(MediaItem i) =>
          i.extras?[AndroidContentStyle.playableHintKey] as int?;
      int? browsableStyle(MediaItem i) =>
          i.extras?[AndroidContentStyle.browsableHintKey] as int?;
      final byTitle = {for (final t in root) t.title: t};
      // Recent albums as a grid; Library folders as icon rows; episodes list.
      expect(playableStyle(byTitle['Listen now']!),
          AndroidContentStyle.gridItemHintValue);
      expect(browsableStyle(byTitle['Library']!), 3);
      // Category style is browsable-only, so playable rows stay a list.
      expect(playableStyle(byTitle['Library']!),
          AndroidContentStyle.listItemHintValue);
      expect(playableStyle(byTitle['Podcasts']!),
          AndroidContentStyle.listItemHintValue);

      final lib = await library.children(
        const CarMediaId(CarMediaId.library).encoded,
      );
      expect(lib.map((i) => i.title), ['Playlists', 'Favourites', 'Stations']);
      expect(lib.every((i) => i.artUri != null), isTrue);
    });

    test('Listen now keeps shuffle shortcuts as rows above the grid', () async {
      final items = await _library().children(
        const CarMediaId(CarMediaId.listenNow).encoded,
      );
      const single = 'android.media.browse.CONTENT_STYLE_SINGLE_ITEM_HINT';
      final shuffles = items.where((i) => i.title.startsWith('Shuffle')).toList();
      expect(shuffles, hasLength(2));
      for (final item in shuffles) {
        expect(item.artUri, isNotNull);
        expect(item.extras?[single], AndroidContentStyle.listItemHintValue);
      }
      // A group's rows must be contiguous or the car splits the header.
      final groups = [
        for (final i in items)
          i.extras?['android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT'],
      ];
      final collapsed = <Object?>[];
      for (final g in groups) {
        if (collapsed.isEmpty || collapsed.last != g) collapsed.add(g);
      }
      expect(collapsed.toSet().length, collapsed.length,
          reason: 'each group title appears once, contiguously');
    });

    test('without Music sign-in the car explains what to do', () async {
      final library = _library(config: null);
      final items = await library.children(
        const CarMediaId(CarMediaId.listenNow).encoded,
      );
      expect(items.single.title, CarLibrary.signInMessage);
      final noProfile = await _library(
        profile: null,
      ).children(const CarMediaId(CarMediaId.favorites).encoded);
      expect(noProfile.single.title, CarLibrary.profileMessage);
    });

    test('podcasts show the queue and followed shows', () async {
      final items = await _library().children(
        const CarMediaId(CarMediaId.podcasts).encoded,
      );
      expect(items.map((i) => i.title), ['Monday', 'Morning Brief']);
      expect(items.first.playable, isTrue);
      expect(items.last.playable, isFalse);
    });

    test('search offers Ask Mavae first, then songs and podcasts', () async {
      final results = await _library().search('beatles');
      expect(results.first.title, 'Ask Mavae');
      expect(results.skip(1).map((i) => i.artist), contains('The Beatles'));
    });
  });

  group('controller', () {
    test('tapping a track plays its whole list from that song', () async {
      final c = _controller();
      final tracks = await c.car.library.children(
        const CarMediaId(CarMediaId.playlist, {'id': 'p1'}).encoded,
      );
      await c.car.playFromMediaId(tracks[2].id);
      expect(c.music.log.last, 'queue a,b @1');
      expect(c.sink.item?.title, 'Song b');
      expect(c.car.active, CarSource.music);
    });

    test('"play the beatles" searches and plays without Mavae', () async {
      final c = _controller();
      await c.car.playFromSearch('play the beatles');
      expect(c.music.log.last, 'queue s1,s2 @0');
      expect(c.mavae.asked, isEmpty);
    });

    test(
      'a question goes to Mavae, who speaks briefly then plays her picks',
      () async {
        final c = _controller();
        c.mavae.answer = CarMavaeAnswer(
          text:
              'Here is some road music. It starts with a classic. Enjoy the drive.',
          tracks: [_track('m1'), _track('m2')],
        );
        await c.car.playFromSearch('ask Mavae what should I listen to');
        expect(c.mavae.asked.single, 'what should I listen to');
        expect(
          c.mavae.spoken.single,
          'Here is some road music. It starts with a classic.',
        );
        expect(c.music.log.last, 'queue m1,m2 @0');
      },
    );

    test(
      'nothing found falls back to Mavae; unknown confirmations stay on the phone',
      () async {
        final c = _controller();
        c.mavae.answer = const CarMavaeAnswer(
          text: 'Scheduled?',
          needsPhone: true,
        );
        await c.car.playFromSearch('zzz unknown thing');
        expect(c.mavae.asked.single, 'zzz unknown thing');
        expect(c.mavae.spoken.single, contains('on your phone'));
        expect(c.sink.playing, isFalse);
      },
    );

    test('empty voice request shuffles favourites', () async {
      final c = _controller();
      await c.car.playFromSearch('');
      expect(c.music.queue.map((t) => t.id).toSet(), {'f1', 'f2'});
    });

    test('a bare Play key never starts music by itself', () async {
      // Bluetooth connecting or a key meant for another music app.
      final c = _controller();
      await c.car.play();
      expect(c.music.queue, isEmpty);
      expect(c.music.log, isEmpty);
    });

    test('Play resumes what is queued, on the screen or in the car', () async {
      final screen = _controller();
      screen.music.screenOwnsPlayback = true;
      await screen.car.play();
      expect(screen.music.log, ['play']);

      final car = _controller();
      await car.car.playFromSearch('');
      car.music.log.clear();
      await car.car.play();
      expect(car.music.log, ['play']);
    });

    test('podcast episodes play through the podcast player', () async {
      final c = _controller();
      await c.car.playFromMediaId(
        CarMediaId(CarMediaId.episode, {'show': 'show1', 'id': 'ep1'}).encoded,
      );
      expect(c.podcasts.playingEpisode?.id, 'ep1');
      expect(c.car.active, CarSource.podcast);
      expect(c.sink.item?.title, 'Monday');
    });

    test('setup notices become a car error message', () async {
      final c = _controller(library: _library(config: null));
      await c.car.playFromSearch('play anything');
      expect(c.sink.error, CarLibrary.signInMessage);
    });
  });

  test(
    'profile or Music sign-in changes make the car reload its lists',
    () async {
      final service = AudioBackgroundService.instance;
      final stream = service.subscribeToChildren(AudioService.browsableRootId);
      var emissions = 0;
      final sub = stream.listen((_) => emissions++);
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);
      final before = emissions;
      notifyCarBrowseChanged();
      await Future<void>.delayed(Duration.zero);
      expect(emissions, before + 1);
    },
  );

  test(
    'the media session hands car ids, search and transport to the car',
    () async {
      final c = _controller();
      final service = AudioBackgroundService.instance;
      service.car = c.car;
      addTearDown(() => service.car = null);
      final root = await service.getChildren(AudioService.browsableRootId);
      expect(root, hasLength(4));
      expect((await service.search('beatles')).first.title, 'Ask Mavae');
      await service.playFromSearch('play the beatles');
      expect(c.music.log.last, 'queue s1,s2 @0');
      await service.pause();
      expect(c.music.log.last, 'pause');
      service.state(playing: false, position: Duration.zero, error: 'Sign in');
      expect(
        service.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(service.playbackState.value.errorMessage, 'Sign in');
    },
  );
}
