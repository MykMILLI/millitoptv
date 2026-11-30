import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_manual.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Fallback implements AiService {
  @override
  Future<AiReply> reply(AiRequest request) async => const AiReply(text: 'fallback');
}

Map<String, dynamic> _account(String role) => {
  'signedIn': true,
  'household': {'id': 'h', 'name': 'Smith household'},
  'member': {'id': 'm1', 'email': 'ana@x.co', 'role': role},
  'members': role == 'owner'
      ? [
          {'id': 'm1', 'email': 'ana@x.co', 'role': 'owner', 'status': 'active'},
          {'id': 'm2', 'email': 'sam@x.co', 'name': 'Sam', 'role': 'member', 'status': 'invited'},
        ]
      : null,
};

MavaeAgentService _agent(
  Map<String, dynamic> account, {
  List<String>? invited,
  bool emailSent = true,
  bool homeHub = true,
}) => MavaeAgentService(
  profileId: 1,
  homeHubEnabled: () => homeHub,
  planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
  chat: _Fallback(),
  liveTvSourcesLoader: (_) async => const [],
  householdAccount: () async => account,
  householdInviter: (email, {name}) async {
    invited?.add(email);
    return emailSent
        ? {'emailSent': true}
        : {'emailSent': false, 'inviteUrl': 'https://tvadmin.millitop.net/join#invite=abc'};
  },
);

Future<AiReply> _ask(MavaeAgentService agent, String text) => agent.reply(
  AiRequest(profileId: '1', messages: [AiMessage(role: AiRole.user, text: text)]),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the manual explains how to add people', () {
    expect(mavaeManualLookup('How do I add users to my account?')?.id, 'logins');
    expect(mavaeManualLookup('How do I invite someone?')?.id, 'logins');
  });

  test('owners get a confirm card, and Yes sends the invite', () async {
    final invited = <String>[];
    final agent = _agent(_account('owner'), invited: invited);
    final reply = await _ask(agent, 'Please invite Jane@Example.com to my account');
    expect(reply.proposal, isNotNull);
    expect(reply.proposal!.tool, MavaeAgentService.inviteMemberTool);
    expect(reply.text, contains('jane@example.com'));
    expect(invited, isEmpty, reason: 'nothing happens before Yes');
    final done = await agent.executeConfirmed(reply.proposal!);
    expect(invited, ['jane@example.com']);
    expect(done, contains('sent an invite'));
    expect(
      () => agent.executeConfirmed(reply.proposal!),
      throwsStateError,
      reason: 'a confirmation works once',
    );
  });

  test('when email is not set up, Mavae hands over the link', () async {
    final agent = _agent(_account('owner'), emailSent: false);
    final reply = await _ask(agent, 'add bob@x.co');
    final done = await agent.executeConfirmed(reply.proposal!);
    expect(done, contains('https://tvadmin.millitop.net/join#invite=abc'));
  });

  test('members are told to ask the owner', () async {
    final reply = await _ask(_agent(_account('member')), 'invite bob@x.co');
    expect(reply.proposal, isNull);
    expect(reply.text, contains('Only the account owner'));
  });

  test('owners can ask who is on the account', () async {
    final reply = await _ask(_agent(_account('owner')), "Who's on my account?");
    expect(reply.text, contains('sam@x.co'));
    expect(reply.text, contains('invite sent'));
  });

  test('sports questions are not mistaken for account questions', () async {
    final reply = await _ask(_agent(_account('owner')), "Who's in the Browns game tonight?");
    expect(reply.text, isNot(contains('People who can sign in')));
  });

  test('devices connected before email sign-in explain how to sign in', () async {
    final reply = await _ask(
      _agent({'signedIn': false, 'household': {'name': 'Smith household'}, 'member': null}),
      'invite bob@x.co',
    );
    expect(reply.proposal, isNull);
    expect(reply.text, contains('sign in'));
  });

  group('Home Hub', () {
    test('"take me to the home hub" offers Go to Home Hub', () async {
      final reply = await _ask(_agent(_account('owner')), 'Take me to the Home Hub');
      expect(reply.media.single.mediaId, 'homehub');
      expect(reply.media.single.title, 'Go to Home Hub');
    });

    test('Home Hub pages open directly', () async {
      final reply = await _ask(_agent(_account('owner')), 'open my calendar');
      expect(reply.media.single.mediaId, 'homehub:/calendar');
      final shopping = await _ask(_agent(_account('owner')), 'show the shopping list');
      expect(shopping.media.single.mediaId, 'homehub:/shopping');
    });

    test('households without Home Hub never see it', () async {
      final noHub = _agent(_account('owner'), homeHub: false);
      final open = await _ask(noHub, 'Take me to the Home Hub');
      expect(open.media.where((m) => m.mediaId.startsWith('homehub')), isEmpty);
      final howTo = await _ask(noHub, 'How do I get to the Home Hub?');
      expect(howTo.media.where((m) => m.mediaId.startsWith('homehub')), isEmpty);
    });

    test('how-to questions about Home Hub use the manual', () async {
      expect(mavaeManualLookup('How do I get to the Home Hub?')?.id, 'homehub');
      final reply = await _ask(_agent(_account('owner')), 'How do I get to the Home Hub?');
      expect(reply.text, contains('signed in with the same email'));
      expect(reply.media.single.mediaId, 'homehub');
    });
  });
}
