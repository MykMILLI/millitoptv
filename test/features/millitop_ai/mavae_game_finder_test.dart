import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_game_finder.dart';
import 'package:millitop_tv/services/live_tv_epg.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _xtream = LiveTvSource(
  id: 'xt',
  name: 'Provider',
  type: 'xtream',
  serverUrl: 'http://provider.example',
  username: 'u',
  password: 'p',
);

LiveTvChannel _ch(String title, {String? group, String? streamId}) =>
    LiveTvChannel(
      title: title,
      streamUrl: 'http://provider.example/$title',
      group: group,
      streamId: streamId,
    );

final _now = DateTime.utc(2026, 11, 29, 1, 0); // 8 PM Eastern

MavaeGameFinder _finder(
  List<LiveTvChannel> channels, {
  Map<String, List<LiveTvProgram>> guide = const {},
  List<String>? guideCalls,
}) => MavaeGameFinder(
  sources: (_) async => const [_xtream],
  channels: (_) async => channels,
  guide: (source, channel) async {
    guideCalls?.add(channel.title);
    return guide[channel.title] ?? const [];
  },
  clock: () => _now,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('team words come from the question and from the online schedule', () {
    final terms = MavaeGameFinder.termsFrom(
      'Is the browns game on tonight?',
      teams: ['Cleveland Browns', 'Pittsburgh Steelers', 'Manchester City'],
    );
    expect(terms, containsAll(['browns', 'cleveland browns', 'steelers']));
    expect(terms, isNot(contains('game')));
    expect(terms, isNot(contains('tonight')));
    expect(terms, isNot(contains('city')), reason: 'too generic alone');
  });

  test('finds ESPN+ style event channels by team name', () async {
    final hits = await _finder([
      _ch('ESPN+ 07: Browns vs Steelers 8:15PM', group: 'ESPN+'),
      _ch('ESPN+ 08: Ohio Valley Hockey', group: 'ESPN+'),
      _ch('HGTV HD', group: 'Lifestyle'),
    ]).find(1, 'Is the Browns game on tonight?');
    expect(hits.map((h) => h.channel.title), [
      'ESPN+ 07: Browns vs Steelers 8:15PM',
    ]);
  });

  test('finds the game in the guide of sports channels only', () async {
    final calls = <String>[];
    final hits = await _finder(
      [
        _ch('US: ESPN HD', group: 'Sports', streamId: '1'),
        _ch('US: CBS', group: 'Network', streamId: '2'),
        _ch('US: HGTV HD', group: 'Lifestyle', streamId: '3'),
      ],
      guide: {
        'US: ESPN HD': [
          LiveTvProgram(
            title: 'SportsCenter',
            start: _now.subtract(const Duration(minutes: 30)),
            end: _now.add(const Duration(minutes: 30)),
          ),
        ],
        'US: CBS': [
          LiveTvProgram(
            title: 'NFL: Cleveland Browns at Pittsburgh Steelers',
            start: _now.add(const Duration(minutes: 15)),
            end: _now.add(const Duration(hours: 3)),
          ),
        ],
      },
      guideCalls: calls,
    ).find(1, 'Is the browns game on tonight?');
    expect(calls, isNot(contains('US: HGTV HD')));
    expect(hits, hasLength(1));
    expect(hits.single.channel.title, 'US: CBS');
    final match = hits.single.toMatch(_now);
    expect(match.mediaType, 'channel');
    expect(match.overview, contains('Cleveland Browns at Pittsburgh Steelers'));
  });

  test('games that already ended are ignored', () async {
    final hits = await _finder(
      [_ch('US: FOX', group: 'Network', streamId: '9')],
      guide: {
        'US: FOX': [
          LiveTvProgram(
            title: 'NFL: Browns at Ravens',
            start: _now.subtract(const Duration(hours: 4)),
            end: _now.subtract(const Duration(hours: 1)),
          ),
        ],
      },
    ).find(1, 'browns game');
    expect(hits, isEmpty);
  });

  test('reads game times from event channel names', () {
    final now = DateTime(2026, 11, 28, 19, 25);
    final dated = MavaeGameFinder.whenFromTitle(
      'US (Peacock 026) |  Raiders vs. Browns (2026-11-29 19:00:00)',
      now,
    );
    expect(dated?.dated, isTrue);
    expect(dated?.start, DateTime(2026, 11, 29, 19, 0));
    final clockOnly = MavaeGameFinder.whenFromTitle(
      'NFL | 4k - SNF 8:20pm Raiders at Browns',
      now,
    );
    expect(clockOnly?.dated, isFalse);
    expect(clockOnly?.start.hour, 20);
    expect(clockOnly?.start.minute, 20);
    expect(MavaeGameFinder.whenFromTitle('HGTV HD', now), isNull);
  });

  test('reads the matchup from titles', () {
    expect(
      MavaeGameFinder.matchupFrom('NFL | 4k - SNF 8:20pm Raiders at Browns'),
      'Raiders at Browns',
    );
    expect(
      MavaeGameFinder.matchupFrom('US (Peacock 026) | Raiders vs. Browns (2026-11-29)'),
      'Raiders vs. Browns',
    );
    expect(
      MavaeGameFinder.matchupFrom("NCAA Women's Basketball: Duke at North Carolina"),
      'Duke at North Carolina',
    );
  });

  test('shows that share a team name are not games', () async {
    final hits = await _finder([
      _ch("US: 24/7 TYLER PERRY'S MEET THE BROWNS", group: 'US'),
      _ch('NFL | 15 - SNF 8:20pm Raiders at Browns', group: 'US'),
    ]).find(1, 'Do the browns play tonight?');
    expect(hits.map((h) => h.channel.title), [
      'NFL | 15 - SNF 8:20pm Raiders at Browns',
    ]);
  });

  test('keyword search needs the team word, not just the sport', () async {
    final hits = await _finder(
      [
        _ch('US: FOX HD', group: 'US', streamId: '10'),
        _ch('US: ESPN2', group: 'Sports', streamId: '11'),
      ],
      guide: {
        'US: FOX HD': [
          LiveTvProgram(
            title: "NCAA Women's Basketball: Duke at North Carolina",
            start: _now.subtract(const Duration(minutes: 40)),
            end: _now.add(const Duration(minutes: 80)),
          ),
        ],
        'US: ESPN2': [
          LiveTvProgram(
            title: 'NCAA Basketball: Kentucky at Kansas',
            start: _now.subtract(const Duration(minutes: 10)),
            end: _now.add(const Duration(minutes: 110)),
          ),
        ],
      },
    ).find(1, 'Duke Basketball', requireAll: true);
    expect(hits, hasLength(1));
    expect(hits.single.channel.title, 'US: FOX HD');
    expect(hits.single.liveAt(_now), isTrue);
    expect(hits.single.toMatch(_now).overview, startsWith('On now: '));
  });

  group('Mavae answers the actual question', () {
    String stamp(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} 19:00:00';

    MavaeAgentService agent(
      List<LiveTvChannel> channels, {
      List<Map<String, dynamic>>? scheduled,
    }) => MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
      sportsSend: (_) async => throw StateError('offline'),
      liveTvSourcesLoader: (_) async => const [_xtream],
      liveTvPlaylistLoader: (_) async => LiveTvPlaylist(channels),
      gameFinder: MavaeGameFinder(
        sources: (_) async => const [_xtream],
        channels: (_) async => channels,
        guide: (_, _) async => const [],
      ),
      dvrScheduler: (profile, connection, args) async =>
          scheduled?.add(args),
    );

    Future<AiReply> ask(MavaeAgentService service, String text) =>
        service.reply(
          AiRequest(
            profileId: '1',
            messages: [AiMessage(role: AiRole.user, text: text)],
          ),
        );

    test('No — they play tomorrow, and offers to record', () async {
      final tomorrow = DateTime.now().add(const Duration(days: 1));
      final scheduled = <Map<String, dynamic>>[];
      final service = agent(
        [
          _ch(
            'US (Peacock 026) |  Raiders vs. Browns (${stamp(tomorrow)})',
            group: 'US',
          ),
          _ch('NFL | 4k - SNF 8:20pm Raiders at Browns', group: 'US'),
        ],
        scheduled: scheduled,
      );
      final reply = await ask(service, 'Do the browns play tonight?');
      expect(reply.text, startsWith('No, the Browns don’t play tonight.'));
      expect(reply.text, contains('tomorrow'));
      expect(reply.text, contains('8:20 PM'));
      expect(reply.text, contains('Want me to record it?'));
      expect(reply.text, isNot(contains('couldn’t reach')));
      final proposal = reply.proposal!;
      expect(proposal.tool, MavaeAgentService.recordProgramTool);
      final result = await service.executeConfirmed(proposal);
      expect(result, contains('I’ll record'));
      expect(scheduled.single['channelName'], isNot(contains('4k')));
      await expectLater(
        service.executeConfirmed(proposal),
        throwsStateError,
        reason: 'an offer can only be used once',
      );
    });

    test('Yes — when the game is tonight', () async {
      final today = DateTime.now();
      final service = agent([
        _ch(
          'ESPN+ 03 | Browns vs. Steelers (${stamp(today)})',
          group: 'ESPN+',
        ),
      ]);
      final reply = await ask(service, 'Do the Browns play tonight?');
      final kickoff = DateTime(today.year, today.month, today.day, 19);
      final gameOver = kickoff.add(const Duration(hours: 3, minutes: 30));
      if (today.isBefore(kickoff)) {
        expect(reply.text, startsWith('Yes — the Browns play tonight'));
        expect(reply.proposal, isNotNull);
      } else if (today.isBefore(gameOver)) {
        // During the game the answer is "on right now".
        expect(
          reply.text,
          startsWith('Yes — Browns vs. Steelers is on right now'),
        );
      }
    });
  });

  test('Mavae answers from your channels when the web lookup fails', () async {
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
      sportsSend: (_) async => throw StateError('offline'),
      liveTvSourcesLoader: (_) async => const [_xtream],
      liveTvPlaylistLoader: (_) async => LiveTvPlaylist([
        _ch('ESPN+ 07: Browns vs Steelers', group: 'ESPN+'),
      ]),
      gameFinder: _finder([_ch('ESPN+ 07: Browns vs Steelers', group: 'ESPN+')]),
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(role: AiRole.user, text: 'Is the Browns game on tonight?'),
        ],
      ),
    );
    // No time in the listing: Mavae says what she found and what she can't tell.
    expect(reply.text, contains('Browns vs. Steelers'));
    expect(reply.text, contains('doesn’t say when it starts'));
    expect(reply.media.first.mediaType, 'channel');
  });
}
