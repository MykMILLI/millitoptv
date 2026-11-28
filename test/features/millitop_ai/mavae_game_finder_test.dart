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
    expect(reply.text, contains('couldn’t reach the online sports schedule'));
    expect(reply.text, contains('ESPN+ 07: Browns vs Steelers'));
    expect(reply.media.first.mediaType, 'channel');
  });
}
