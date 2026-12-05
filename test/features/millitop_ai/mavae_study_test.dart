import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_agent_service.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_manual.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_own_voice.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_study.dart';
import 'package:millitop_tv/screens/mavae_stories_screen.dart';

class _Api implements MavaeStudyApi {
  _Api(this.answer);
  final Map<String, dynamic> Function(String action, Map<String, dynamic> args)
  answer;
  final calls = <String>[];
  @override
  Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> args = const {},
  ]) async {
    calls.add('$action ${args['part'] ?? ''}'.trim());
    return answer(action, args);
  }
}

class _Player implements MavaeClipPlayer {
  final played = <String>[];
  Completer<void>? hold;
  @override
  Future<void> play(Uri url, {required double volume}) async {
    played.add(url.pathSegments.last);
    if (hold != null) await hold!.future;
  }

  @override
  Future<void> stop() async {
    if (hold != null && !hold!.isCompleted) hold!.complete();
  }
}

Map<String, dynamic> _part(int position, List<String> lines) => {
  'position': position,
  'segments': [
    for (final l in lines) {'text': l, 'voice': 'am_puck', 'mood': 'excited'},
  ],
};

void main() {
  test(
    'waits for her voice, reads every line in its voice and mood, and goes on to the next part',
    () async {
      var audioChecks = 0;
      final api = _Api(
        (action, args) => switch (action) {
          'story.audio' => {
            'can_start': ++audioChecks > 1,
            'wait_seconds': 240,
          },
          'story.next' =>
            args['part'] == 1
                ? {
                    'part': _part(1, ['The end came.']),
                    'has_more': false,
                  }
                : {'done': true, 'say': 'The end.'},
          _ => {},
        },
      );
      final player = _Player();
      final spoken = <String>[];
      final reader = MavaeStoryReader(
        api: api,
        storyId: 's1',
        lines: mavaeStoryLines(
          _part(0, ['Once upon a time.', '"Hi!" said Puck.']),
        ),
        part: 0,
        hasMore: true,
        player: player,
        pollEvery: Duration.zero,
        speech: (line) async {
          spoken.add('${line.voice}/${line.mood}');
          return Uri.parse('https://x/${line.text.hashCode}.mp3');
        },
      );
      final states = <MavaeReaderState>[];
      reader.onChange = () => states.add(reader.state);
      await reader.play();
      expect(states.first, MavaeReaderState.preparing);
      expect(reader.waitSeconds, 240);
      expect(player.played, hasLength(3));
      expect(spoken.toSet(), {'am_puck/excited'});
      expect(api.calls.where((c) => c.startsWith('story.next')), [
        'story.next 1',
      ]);
      expect(reader.state, MavaeReaderState.done);
    },
  );

  test('pausing keeps the place; play carries on from the same line', () async {
    final api = _Api(
      (action, args) => action == 'story.audio' ? {'can_start': true} : {},
    );
    final player = _Player()..hold = Completer<void>();
    final reader = MavaeStoryReader(
      api: api,
      storyId: 's1',
      lines: mavaeStoryLines(_part(0, ['One.', 'Two.'])),
      part: 0,
      hasMore: false,
      player: player,
      speech: (line) async => Uri.parse('https://x/${line.text}'),
    );
    final first = reader.play();
    await pumpEventQueue();
    await reader.pause();
    await first;
    expect(reader.state, MavaeReaderState.paused);
    expect(reader.line, 0);
    player.hold = null;
    await reader.play();
    expect(player.played, ['One.', 'One.', 'Two.']);
    expect(reader.state, MavaeReaderState.done);
  });

  test(
    'story and learning requests open her stories or classes with what was asked',
    () {
      final story = MavaeAgentService.studyReply(
        'Can you tell me a bedtime story about a brave turtle?',
      );
      expect(story?.media.single.mediaId, MavaeScreens.stories);
      expect(story?.media.single.overview, contains('brave turtle'));
      expect(
        MavaeAgentService.studyReply(
          'teach me fractions',
        )?.media.single.mediaId,
        MavaeScreens.learn,
      );
      expect(MavaeAgentService.studyReply('play some jazz'), isNull);
    },
  );

  testWidgets(
    'the stories screen starts a story from what was asked, at the chosen length',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final started = <Map<String, dynamic>>[];
      final api = _Api((action, args) {
        if (action == 'story.start') started.add(args);
        return switch (action) {
          'story.list' => {
            'stories': [
              {
                'id': 's9',
                'title': 'The Moon Fox',
                'minutes': 10,
                'voice': {'percent': 40, 'ready': false},
              },
            ],
          },
          'library' => {
            'books': [],
            'courses': [
              {'id': 'c1', 'title': 'Fractions', 'level': '3rd grade'},
            ],
          },
          'story.start' => {
            'story': {'id': 's1', 'title': 'Turtle', 'parts_total': 1},
            'done': true,
            'say': 'The end.',
          },
          _ => {},
        };
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MavaeStoriesScreen(
            profileId: 1,
            prompt: 'tell me a story about a brave turtle',
            api: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('a brave turtle'), findsOneWidget);
      expect(find.textContaining('Voice 40% ready'), findsOneWidget);
      await tester.tap(find.text('20 min'));
      await tester.tap(find.text('Tell it now'));
      await tester.pumpAndSettle();
      expect(started.single, containsPair('prompt', 'a brave turtle'));
      expect(started.single, containsPair('minutes', 20));
      expect(find.text('The end.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Learn'));
      await tester.pumpAndSettle();
      expect(find.text('Fractions'), findsOneWidget);
    },
  );

  test('waits while Mavae writes a lesson plan, then returns it', () async {
    var asks = 0;
    final api = _Api(
      (action, args) => ++asks < 2
          ? {
              'preparing': true,
              'retry_after': 0,
              'message': 'Writing the plan…',
            }
          : {
              'plan': {'minutes': 45},
            },
    );
    final seen = <String>[];
    final reply = await mavaeWhenReady(api, 'lesson.plan', {
      'lessonId': 'l1',
    }, onWaiting: seen.add);
    expect(reply?['plan'], {'minutes': 45});
    expect(seen, ['Writing the plan…']);
  });

  testWidgets(
    'a grown-up chooses how a class is set up before Mavae plans it',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final created = <Map<String, dynamic>>[];
      final api = _Api((action, args) {
        if (action == 'course.create') created.add(args);
        return switch (action) {
          'library' => {'books': [], 'courses': []},
          'story.list' => {'stories': []},
          'course.create' when args['framework'] == null => {
            'ask': 'framework',
            'question': 'How should I set up this class?',
            'options': [
              {
                'value': 'college',
                'label': 'Like a college course',
                'detail': 'Credit hours',
              },
              {
                'value': 'professional',
                'label': 'Professional / continuing education',
                'detail': 'CEUs',
              },
            ],
          },
          'course.create' => {
            'course': {'id': 'c1'},
          },
          'course.get' => {
            'course': {
              'id': 'c1',
              'title': 'Python',
              'syllabus': {
                'framework': {'framework': 'professional'},
              },
            },
            'build': {
              'state': 'lessons',
              'lessons_planned': 12,
              'lessons_written': 0,
              'plans_ready': 0,
            },
            'lessons': [],
            'syllabus_text': '',
          },
          _ => {},
        };
      });
      await tester.pumpWidget(
        MaterialApp(
          home: MavaeStoriesScreen(profileId: 1, learn: true, api: api),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Python');
      await tester.tap(find.text('Plan my class'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Professional / continuing education'));
      // The class screen's progress spinner never settles: pump frames instead.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(created.last['framework'], 'professional');
      expect(
        find.textContaining('Mavae is writing the lessons: 0 of 12'),
        findsOneWidget,
      );
      await tester.pageBack();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    },
  );
}
