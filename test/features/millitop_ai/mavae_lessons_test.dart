import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/ai_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_lessons.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Fallback implements AiService {
  @override
  Future<AiReply> reply(AiRequest request) async => const AiReply(text: 'fallback');
}

class _Lessons implements MavaeLessonsClient {
  _Lessons({this.result, this.context = MavaeLessonContext.empty});
  MavaeTeachResult? result;
  MavaeLessonContext context;
  final taught = <String>[];
  final looked = <String>[];

  @override
  Future<MavaeLessonContext> lessons(String text) async {
    looked.add(text);
    return context;
  }

  @override
  Future<MavaeTeachResult?> teach(String message, List<AiMessage> history) async {
    taught.add(message);
    return result;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('spots corrections, not everyday "no thanks"', () {
    expect(mavaeLooksLikeTeaching('no, I meant the cartoon channel'), isTrue);
    expect(mavaeLooksLikeTeaching('remember that Harley loves Bluey'), isTrue);
    expect(mavaeLooksLikeTeaching('when I say my show I mean Abbott Elementary'), isTrue);
    for (final t in ['no', 'no thanks', 'nope', 'never mind', 'play Bluey']) {
      expect(mavaeLooksLikeTeaching(t), isFalse, reason: t);
    }
    expect(mavaeLooksLikeTeaching('no, I meant Bluey', afterReply: false), isFalse);
  });

  test('shortcuts swap in what someone means', () {
    const s = [MavaeShortcut('my show', 'Abbott Elementary')];
    expect(mavaeApplyShortcuts('play my show please', s), 'play Abbott Elementary please');
    expect(mavaeApplyShortcuts('play my shows', s), 'play my shows');
  });

  List<Map<String, dynamic>> sent = [];
  MavaeAgentService agent(_Lessons lessons) => MavaeAgentService(
    profileId: 1,
    planSend: (payload) async {
      sent.add(payload);
      return {'mode': 'local_chat', 'answer': 'From the planner'};
    },
    chat: _Fallback(),
    liveTvSourcesLoader: (_) async => const [],
    lessons: lessons,
  );

  test('a correction is taught, and her reply is warm and short', () async {
    final lessons = _Lessons(result: const MavaeTeachResult(text: 'Bluey it is. Thanks, Avery!', status: 'pending'));
    final reply = await agent(lessons).reply(AiRequest(profileId: '1', messages: const [
      AiMessage(role: AiRole.user, text: 'put on a cartoon'),
      AiMessage(role: AiRole.assistant, text: 'How about Paw Patrol?'),
      AiMessage(role: AiRole.user, text: 'no, I meant Bluey, she always means Bluey'),
    ]));
    expect(lessons.taught, ['no, I meant Bluey, she always means Bluey']);
    expect(reply.text, 'Bluey it is. Thanks, Avery!');
  });

  test('her lessons go to the planner with the newest message', () async {
    sent = [];
    final lessons = _Lessons(context: const MavaeLessonContext(
      block: 'Things this family has taught you: - Friday is movie night.',
    ));
    final reply = await agent(lessons).reply(AiRequest(profileId: '1', messages: const [
      AiMessage(role: AiRole.user, text: 'what should we do tonight'),
    ]));
    expect(reply.text, isNotEmpty);
    if (sent.isNotEmpty) {
      final messages = sent.last['messages'] as List;
      expect((messages.last as Map)['text'], contains('Friday is movie night'));
    }
    expect(lessons.looked, ['what should we do tonight']);
  });

  test('without the lessons service she answers as before', () async {
    final plain = MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
      chat: _Fallback(),
      liveTvSourcesLoader: (_) async => const [],
    );
    final reply = await plain.reply(AiRequest(profileId: '1', messages: const [
      AiMessage(role: AiRole.user, text: 'remember that Friday is movie night'),
    ]));
    expect(reply.text, isNot(contains('Thanks')));
  });
}
