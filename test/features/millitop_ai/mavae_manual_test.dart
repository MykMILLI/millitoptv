import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_manual.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('every manual topic is complete and short enough to read on TV', () {
    final ids = <String>{};
    for (final topic in mavaeManual) {
      expect(ids.add(topic.id), isTrue, reason: 'duplicate id ${topic.id}');
      expect(topic.answer.trim(), isNotEmpty, reason: topic.id);
      expect(topic.answer.length, lessThan(520), reason: topic.id);
      expect(topic.keywords, isNotEmpty, reason: topic.id);
      for (final keyword in topic.keywords) {
        expect(keyword, keyword.toLowerCase(), reason: topic.id);
      }
      if (topic.screen != null) {
        expect(topic.screenLabel, isNotNull, reason: topic.id);
      }
    }
  });

  test('everyday questions find the right topic', () {
    final cases = {
      'How do I use the remote?': 'remote',
      'How do I search without a keyboard?': 'search',
      'Why is the guide not working?': 'guide',
      'Where are my favorites?': 'playlists',
      'How do I set a sleep timer?': 'sleep',
      'How do I connect Jellyfin?': 'jellyfin',
      'How do I remove something from continue watching?': 'continue',
      'Where do I see my recordings?': 'recordings',
      'How do I change the theme?': 'themes',
      'How do I switch profile?': 'profiles',
      'How do I add an app?': 'apps',
    };
    cases.forEach((question, id) {
      expect(mavaeManualLookup(question)?.id, id, reason: question);
    });
    expect(mavaeManualLookup('tell me a joke'), isNull);
  });

  test('Mavae answers how-to questions from the manual with a button', () async {
    final service = MavaeAgentService(
      profileId: 1,
      planSend: (_) async => {'mode': 'local_chat', 'answer': 'planner'},
    );
    final reply = await service.reply(
      AiRequest(
        profileId: '1',
        messages: const [
          AiMessage(role: AiRole.user, text: 'Where are my favorites?'),
        ],
      ),
    );
    expect(reply.text, contains('Favorites tab'));
    expect(reply.media.single.mediaType, 'screen');
    expect(reply.media.single.mediaId, MavaeScreens.playlists);
  });

  test('questions about your own data still get your data', () {
    // "What is my bill" must reach the billing lookup, not the manual page;
    // that path is covered in mavae_agent_test. Here: the manual alone would
    // match, so the agent's data check is what keeps them apart.
    expect(mavaeManualLookup('What is my bill due right now?')?.id, 'account');
  });
}
