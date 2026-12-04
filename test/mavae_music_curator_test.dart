import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/services/mavae_music_curator.dart';
import 'package:millitop_tv/services/music_service.dart';

MusicTrack _track(
  String id, {
  required String artist,
  String genre = 'Soul',
  int year = 1995,
}) => MusicTrack(
  id: id,
  title: 'Song $id',
  artist: artist,
  album: '$artist album',
  genre: genre,
  year: year,
  durationSeconds: 200,
);

void main() {
  final now = DateTime.utc(2026, 12, 3, 20);

  group('requests', () {
    test('asks to make a playlist, not to play an existing one', () {
      expect(
        MavaeMusicCurator.isCurationRequest('make me a chill playlist'),
        isTrue,
      );
      expect(
        MavaeMusicCurator.isCurationRequest('curate something for rachel'),
        isTrue,
      );
      expect(
        MavaeMusicCurator.isCurationRequest('put together a mix for the drive'),
        isTrue,
      );
      expect(
        MavaeMusicCurator.isCurationRequest('play my workout playlist'),
        isFalse,
      );
      expect(
        MavaeMusicCurator.isCurationRequest('add this song to my playlist'),
        isFalse,
      );
    });

    test('reads the mood, an artist seed, or falls back to the hour', () {
      expect(
        MavaeMusicCurator.parseRequest(
          'a playlist of old favorites I forgot',
        ).theme,
        CurationTheme.rediscover,
      );
      expect(
        MavaeMusicCurator.parseRequest('make me a workout mix').theme,
        CurationTheme.energy,
      );
      final seeded = MavaeMusicCurator.parseRequest(
        'make a playlist like Prince',
        knownArtists: const ['Prince'],
      );
      expect(seeded.theme, CurationTheme.artist);
      expect(seeded.seedArtist, 'Prince');
      expect(
        MavaeMusicCurator.parseRequest(
          'make me a playlist',
          now: DateTime(2026, 12, 3, 7),
        ).theme,
        CurationTheme.morning,
      );
    });
  });

  test('curates like a DJ: loved opener and closer, artists spread out', () {
    final artists = [
      'Prince',
      'Sade',
      'Maxwell',
      'Erykah Badu',
      'Usher',
      'Brandy',
      'Seal',
      'Anita Baker',
    ];
    final stats = <MusicSongStats>[];
    final library = <MusicTrack>[];
    var n = 0;
    for (final artist in artists) {
      for (var i = 0; i < 8; i++) {
        final track = _track('${n++}', artist: artist, year: 1985 + i * 2);
        library.add(track);
        if (i < 5) {
          stats.add(
            MusicSongStats(
              track: track,
              playCount: 3 + i,
              lastPlayedUtc: now.subtract(Duration(days: i * 40)),
              starred: i == 0,
            ),
          );
        }
      }
    }
    final disliked = _track('nope', artist: 'Prince');
    stats.add(MusicSongStats(track: disliked, playCount: 9, rating: 1));
    final taste = TasteProfile(stats, now: now);
    expect(taste.hasHistory, isTrue);

    final songs = MavaeMusicCurator.curate(
      taste: taste,
      library: library,
      request: const CurationRequest(length: 30),
      random: math.Random(7),
    );
    final played = {
      for (final s in stats)
        if (s.playCount > 0) s.track.id,
    };
    expect(songs.length, 24, reason: 'eight artists, at most three each');
    expect(played, contains(songs.first.id));
    expect(played, contains(songs.last.id));
    expect(songs.map((t) => t.id), isNot(contains('nope')));
    final perArtist = <String, int>{};
    for (final t in songs) {
      perArtist[t.artist] = (perArtist[t.artist] ?? 0) + 1;
    }
    expect(perArtist.values.every((count) => count <= 3), isTrue);
    for (var i = 1; i < songs.length - 1; i++) {
      final window = songs.sublist(math.max(0, i - 3), i).map((t) => t.artist);
      expect(window, isNot(contains(songs[i].artist)), reason: 'slot $i');
    }
  });

  test(
    '"for Rachel" curates from Rachel\'s profile and offers to play it',
    () async {
      int? curatedFor;
      String? listener;
      final service = MavaeAgentService(
        profileId: 1,
        planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
        householdProfiles: () async => const [
          (id: 1, name: 'Mykal Mills'),
          (id: 2, name: 'Rachel Mills'),
        ],
        playlistCurator: (profileId, text, {listenerName}) async {
          curatedFor = profileId;
          listener = listenerName;
          return CuratedPlaylist(
            id: 'pl-9',
            name: '$mavaeCuratedPrefix · Evening Wind-Down',
            title: 'Evening Wind-Down',
            blurb: '30 songs: a gentle landing for the evening.',
            theme: CurationTheme.windDown,
            createdAtUtc: now,
            tracks: [_track('1', artist: 'Sade')],
            onServer: true,
          );
        },
      );
      final reply = await service.reply(
        AiRequest(
          profileId: '1',
          messages: const [
            AiMessage(
              role: AiRole.user,
              text: 'Make a relaxing playlist for Rachel',
            ),
          ],
        ),
      );
      expect(curatedFor, 2);
      expect(listener, 'Rachel');
      expect(reply.text, contains("Rachel's listening history"));
      final card = reply.media.single;
      expect(card.mediaType, 'music-playlist');
      expect(card.sourceId, 'mavae-curator:2');
      expect(card.mediaId, 'pl-9');
    },
  );

  test('curated playlists are recognised by name', () {
    expect(isMavaeCurated('$mavaeCuratedPrefix · Deep Cuts'), isTrue);
    expect(mavaeCuratedTitle('$mavaeCuratedPrefix · Deep Cuts'), 'Deep Cuts');
    expect(isMavaeCurated('Road Trip'), isFalse);
  });
}
