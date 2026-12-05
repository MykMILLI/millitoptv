import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_controller.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_catalog_service.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/live_tv_source.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';
import 'package:millitop_tv/services/billing_models.dart';
import 'package:millitop_tv/services/music_service.dart';
import 'package:millitop_tv/services/support_requests.dart';

class ProposalService implements AiService {
  @override
  Future<AiReply> reply(AiRequest request) async => AiReply(
    text: 'Preview only',
    proposal: AiActionProposal(
      tool: 'preview_sleep_timer',
      arguments: {'operation': 'start', 'minutes': 45},
      summary: 'Start a timer',
      connectionKey: 'test',
      stateKey: 'test',
    ),
  );
}

void main() {
  test('validates broad movie search plan', () {
    final value = MavaeAgentService.validatePlan({
      'kind': 'tool',
      'message': 'Search movies',
      'tool': 'search_media',
      'arguments': {'query': 'Halloween', 'mediaType': 'movie'},
    });
    expect(value['tool'], 'search_media');
  });
  test('rejects arbitrary tool names', () {
    expect(
      () => MavaeAgentService.validatePlan({
        'kind': 'tool',
        'message': 'Run',
        'tool': 'run_shell',
        'arguments': {},
      }),
      throwsFormatException,
    );
  });
  test('rejects invalid timer and hidden parameters', () {
    for (final args in [
      {'operation': 'start', 'minutes': 0},
      {'operation': 'start', 'minutes': 721},
      {'operation': 'start', 'minutes': 45, 'url': 'http://untrusted'},
    ]) {
      expect(
        () => MavaeAgentService.validatePlan({
          'kind': 'tool',
          'message': 'Preview',
          'tool': 'preview_sleep_timer',
          'arguments': args,
        }),
        throwsFormatException,
      );
    }
  });
  test('clarification uses planner without invoking device plugins', () async {
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (body) async {
        expect(body.keys.toSet(), {'task', 'messages'});
        expect(body['task'], 'plan');
        expect((body['messages'] as List).single['role'], 'user');
        expect((body['messages'] as List).single['text'], 'Set a timer');
        return {
          'mode': 'local_plan',
          'actionsEnabled': false,
          'plan': {
            'kind': 'clarify',
            'message': 'How many minutes?',
            'tool': 'none',
            'arguments': {},
          },
        };
      },
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: [const AiMessage(role: AiRole.user, text: 'Set a timer')],
      ),
    );
    expect(reply.text, 'How many minutes?');
    expect(reply.proposal, isNull);
  });
  test('controller preserves preview rather than executing it', () async {
    final controller = AiController(service: ProposalService(), profileId: '1');
    addTearDown(controller.dispose);
    await controller.send('Set timer');
    expect(controller.messages.last.proposal?.tool, 'preview_sleep_timer');
  });
  test('a chat plan is answered with the planner\'s own words, in one model call', () async {
    var calls = 0;
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async {
        calls++;
        return {
          'mode': 'local_plan',
          'actionsEnabled': false,
          'plan': {
            'kind': 'chat',
            'message': 'Mavae: Owls can turn their heads almost all the way around!',
            'tool': 'none',
            'arguments': {},
          },
        };
      },
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: [const AiMessage(role: AiRole.user, text: 'Fun fact about owls?')],
      ),
    );
    expect(reply.text, 'Owls can turn their heads almost all the way around!');
    expect(calls, 1);
  });
  test('planner falls back to plain answer when plan is omitted', () async {
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {
        'mode': 'local_chat',
        'actionsEnabled': false,
        'answer': 'Try opening Live TV first.',
      },
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: [const AiMessage(role: AiRole.user, text: 'Help me')],
      ),
    );
    expect(reply.text, 'Try opening Live TV first.');
    expect(reply.proposal, isNull);
  });
  test(
    'follow-up title prompts execute catalog search before planner',
    () async {
      final source = LiveTvSource(
        id: 'test-source',
        name: 'Test Source',
        type: 'm3u',
        m3uUrl: 'https://example.invalid/list.m3u',
      );
      final cache = MediaCatalogCache(memory: {}, persist: false);
      await cache.saveSource(
        1,
        source,
        movies: const [
          LiveTvMediaItem(
            id: 'cop-half',
            title: 'Cop and a Half',
            streamUrl: 'https://example.invalid/cop-half.mp4',
            year: 1993,
          ),
        ],
        series: const [],
      );
      var plannerCalls = 0;
      final catalog = MavaeCatalogService(
        profileId: 1,
        fallback: ProposalService(),
        cache: cache,
        sourcesLoader: (_) async => [source],
        connectionKeyProvider: () => '',
      );
      final service = MavaeAgentService(
        profileId: 1,
        planSend: (_) async {
          plannerCalls++;
          return {
            'mode': 'local_chat',
            'actionsEnabled': false,
            'answer': 'planner',
          };
        },
        catalogService: catalog,
      );
      final reply = await service.reply(
        AiRequest(
          profileId: '1',
          messages: const [
            AiMessage(
              role: AiRole.assistant,
              text: 'I can search your catalog, but I need a specific title.',
            ),
            AiMessage(
              role: AiRole.user,
              text: 'I gave you a title its Cop and a 1/2',
            ),
          ],
        ),
      );
      expect(plannerCalls, 0);
      expect(reply.media, isNotEmpty);
      expect(reply.media.first.title, 'Cop and a Half');
    },
  );
  test('metadata fields survive card construction', () {
    final item = AiMediaMatch(
      sourceId: 's',
      sourceName: 'Library',
      mediaId: 'm',
      title: 'Movie',
      mediaType: 'movie',
      cachedAt: DateTime(2026),
      posterUrl: 'https://example.com/poster',
      overview: 'Overview',
      genres: ['Horror'],
    );
    expect(item.posterUrl, isNotNull);
    expect(item.genres, ['Horror']);
  });
  test('billing intent returns grounded account summary', () async {
    var plannerCalls = 0;
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async {
        plannerCalls++;
        return {
          'mode': 'local_chat',
          'actionsEnabled': false,
          'answer': 'planner',
        };
      },
      billingSnapshotLoader: (_) async => AccountSnapshot(
        linked: true,
        locked: false,
        financialAvailable: true,
        invoices: const [
          AccountInvoice(
            id: 'inv-1',
            number: '1001',
            title: 'Monthly service',
            description: 'Service invoice',
            status: 'open',
            currency: 'usd',
            total: 'USD 20.00',
            paid: 'USD 0.00',
            remaining: 'USD 20.00',
            canPay: true,
            dueDate: '2026-12-01',
          ),
        ],
      ),
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(role: AiRole.user, text: 'What is my bill due right now?'),
        ],
      ),
    );
    expect(plannerCalls, 0);
    expect(reply.text.toLowerCase(), contains('payable invoice'));
    expect(reply.media.first.mediaType, 'account');
  });
  test(
    'support request intent reads real request list before answering',
    () async {
      var plannerCalls = 0;
      final service = MavaeAgentService(
        profileId: 1,
        planSend: (_) async {
          plannerCalls++;
          return {
            'mode': 'local_chat',
            'actionsEnabled': false,
            'answer': 'planner',
          };
        },
        supportRequestListLoader: () async => SupportRequestPage(
          items: [
            SupportRequestSummary(
              id: 'req-1',
              kind: 'problem',
              title: 'Cop and a Half metadata issue',
              status: 'in_progress',
              revision: 2,
              createdAt: DateTime.utc(2026, 11, 1),
              updatedAt: DateTime.utc(2026, 11, 2),
            ),
          ],
          nextCursor: null,
        ),
      );
      final reply = await service.reply(
        AiRequest(
          profileId: '1',
          messages: const [
            AiMessage(
              role: AiRole.user,
              text: 'What is the status of my request for cop and a half?',
            ),
          ],
        ),
      );
      expect(plannerCalls, 0);
      expect(reply.text.toLowerCase(), contains('matching request'));
      expect(reply.text.toLowerCase(), contains('in_progress'));
      expect(reply.media.first.mediaType, 'updates');
    },
  );
  test('sports schedule question does not route to music intent', () async {
    var plannerCalls = 0;
    var musicCalls = 0;
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async {
        plannerCalls++;
        return {
          'mode': 'local_chat',
          'actionsEnabled': false,
          'answer': 'Checking current sports schedule.',
        };
      },
      musicLibraryLoader: (_) async {
        musicCalls++;
        return const [];
      },
      musicConfigLoader: (_) async => null,
      sportsSend: (_) async => {
        'summary': 'Checking current sports schedule.',
        'events': const [],
        'sources': const [],
      },
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(role: AiRole.user, text: 'Does Ohio State play today?'),
        ],
      ),
    );
    expect(plannerCalls, 0);
    expect(musicCalls, 0);
    expect(
      reply.text.toLowerCase(),
      contains('checking current sports schedule'),
    );
  });
  test('open nba tv routes to channel matching before music', () async {
    var musicCalls = 0;
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {
        'mode': 'local_chat',
        'actionsEnabled': false,
        'answer': 'planner',
      },
      musicLibraryLoader: (_) async {
        musicCalls++;
        return const [];
      },
      musicConfigLoader: (_) async => null,
      liveTvSourcesLoader: (_) async => const [],
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [AiMessage(role: AiRole.user, text: 'Open NBA TV')],
      ),
    );
    expect(musicCalls, 0);
    expect(reply.text.toLowerCase(), contains('matching channels'));
  });
  test(
    'play desire by ace hood returns music match even when config is null',
    () async {
      final service = MavaeAgentService(
        profileId: 1,
        planSend: (_) async => {
          'mode': 'local_chat',
          'actionsEnabled': false,
          'answer': 'planner',
        },
        musicLibraryLoader: (_) async => const [
          MusicTrack(
            id: 'track-1',
            title: 'Desire',
            artist: 'Ace Hood',
            album: 'Trials & Tribulations',
            durationSeconds: 220,
          ),
        ],
        musicConfigLoader: (_) async => null,
        liveTvSourcesLoader: (_) async => const [],
      );
      final reply = await service.reply(
        AiRequest(
          profileId: '1',
          messages: const [
            AiMessage(role: AiRole.user, text: 'Play Desire by Ace Hood'),
          ],
        ),
      );
      expect(reply.media, isNotEmpty);
      expect(reply.media.first.mediaType, 'music');
      expect(reply.text.toLowerCase(), contains('strong match'));
    },
  );

  test('sports lookup uses backend data and matches channels', () async {
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {
        'mode': 'local_chat',
        'actionsEnabled': false,
        'answer': 'planner',
      },
      sportsSend: (_) async => {
        'summary': 'Ohio State plays tonight.',
        'events': [
          {
            'team': 'Ohio State',
            'opponent': 'Michigan',
            'broadcasters': ['Big Ten Network'],
          },
        ],
        'sources': [
          {'title': 'Sample sports source'},
        ],
      },
      liveTvSourcesLoader: (_) async => const [
        LiveTvSource(
          id: 'live-1',
          name: 'Sports Pack',
          type: 'm3u',
          m3uUrl: 'https://example.com/playlist.m3u',
        ),
      ],
      liveTvPlaylistLoader: (_) async => const LiveTvPlaylist([
        LiveTvChannel(
          title: 'Big Ten Network',
          streamUrl: 'https://example.com/btn.m3u8',
          group: 'Sports',
          tvgId: 'btn',
        ),
      ]),
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(
            role: AiRole.user,
            text: 'What channel is the Ohio State game on tonight?',
          ),
        ],
      ),
    );
    expect(reply.text.toLowerCase(), contains('ohio state plays tonight'));
    expect(reply.text.toLowerCase(), contains('it should be on big ten network'));
    expect(reply.media, isNotEmpty);
    expect(reply.media.first.title, 'Big Ten Network');
  });

  test('open that channel follows the prior sports match', () async {
    final service = MavaeAgentService(
      profileId: 1,
      sportsSend: (_) async => {
        'summary': 'Ohio State plays tonight.',
        'events': [
          {
            'team': 'Ohio State',
            'opponent': 'Michigan',
            'broadcasters': ['Big Ten Network'],
          },
        ],
        'sources': const [],
      },
      liveTvSourcesLoader: (_) async => const [
        LiveTvSource(
          id: 'live-1',
          name: 'Sports Pack',
          type: 'm3u',
          m3uUrl: 'https://example.com/playlist.m3u',
        ),
      ],
      liveTvPlaylistLoader: (_) async => const LiveTvPlaylist([
        LiveTvChannel(
          title: 'Big Ten Network',
          streamUrl: 'https://example.com/btn.m3u8',
          group: 'Sports',
          tvgId: 'btn',
        ),
      ]),
    );

    await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(
            role: AiRole.user,
            text: 'What channel is the Ohio State game on tonight?',
          ),
        ],
      ),
    );

    final followUp = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(role: AiRole.user, text: 'Open that channel'),
        ],
      ),
    );
    expect(followUp.text.toLowerCase(), contains('tap open live tv source'));
    expect(followUp.media, isNotEmpty);
    expect(followUp.media.first.title, 'Big Ten Network');
  });
}
