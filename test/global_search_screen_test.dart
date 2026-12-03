import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/features/millitop_ai/ai_models.dart';
import 'package:millitop_tv/screens/global_search_screen.dart';
import 'package:millitop_tv/theme/millitop_visual_theme.dart';

AiMediaMatch _match(String title, String type, {int? year}) => AiMediaMatch(
  sourceId: 'src',
  sourceName: 'Source',
  mediaId: title.toLowerCase(),
  title: title,
  mediaType: type,
  cachedAt: DateTime(2026),
  year: year,
);

GlobalSearchSources _sources({
  List<AiMediaMatch> media = const [],
  List<AiMediaMatch> channels = const [],
  List<AiMediaMatch> music = const [],
  bool musicFails = false,
  String? whatsOn,
}) => GlobalSearchSources(
  whatsOn: whatsOn == null ? null : (_) async => whatsOn,
  media: (_) async => AiReply(text: '', media: media),
  channels: (_) async => AiReply(text: '', media: channels),
  music: (_) async {
    if (musicFails) throw StateError('offline');
    return AiReply(text: '', media: music);
  },
);

Future<void> _pump(
  WidgetTester tester,
  GlobalSearchSources sources, {
  required void Function(AiMediaMatch) onOpen,
  String query = 'chill',
  bool? keyboard,
}) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: MillitopThemeController.themes.first.toThemeData(),
      home: GlobalSearchScreen(
        profileId: 1,
        sources: sources,
        initialQuery: query,
        showKeyboardOnStart: keyboard,
        onOpen: (match) async => onOpen(match),
        onAskMavae: () async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows a Mavae answer and rows for every source', (tester) async {
    AiMediaMatch? opened;
    await _pump(
      tester,
      _sources(
        channels: [_match('Lofi Chill 24/7', 'channel')],
        media: [
          _match('The Big Chill', 'movie', year: 1983),
          _match('Chilled', 'series'),
        ],
        music: [_match('Chill Out', 'music')],
      ),
      onOpen: (m) => opened = m,
    );

    expect(find.text('MAVAE'), findsOneWidget);
    expect(
      find.textContaining('Lofi Chill 24/7 is on Live TV.'),
      findsOneWidget,
    );
    expect(find.textContaining('2 movies and shows and 1 song'), findsOneWidget);
    expect(find.text('On Live TV'), findsOneWidget);
    expect(find.text('Movies & shows'), findsOneWidget);
    expect(find.text('Music'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('Show'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('global-search-play-best')));
    await tester.pump();
    expect(opened?.title, 'Lofi Chill 24/7');
    expect(tester.takeException(), isNull);
  });

  testWidgets('an exact title match wins over the first channel', (tester) async {
    await _pump(
      tester,
      _sources(
        channels: [_match('Chill Out TV', 'channel')],
        media: [_match('Chill', 'movie', year: 2024)],
      ),
      onOpen: (_) {},
    );
    expect(find.textContaining('I found Chill (2024).'), findsOneWidget);
    expect(find.text('Play Chill'), findsOneWidget);
  });

  testWidgets('a failing source is reported, others still show', (tester) async {
    await _pump(
      tester,
      _sources(media: [_match('Chilled', 'series')], musicFails: true),
      onOpen: (_) {},
    );
    expect(find.textContaining('Couldn’t check Music right now.'), findsOneWidget);
    expect(find.text('Movies & shows'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no results gives a plain-language Mavae reply', (tester) async {
    await _pump(tester, _sources(), onOpen: (_) {}, query: 'zzzz');
    expect(find.textContaining('I couldn’t find anything for “zzzz”'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-search-play-best')), findsNothing);
  });

  testWidgets('remote OK on the play button opens the result', (tester) async {
    AiMediaMatch? opened;
    await _pump(
      tester,
      _sources(media: [_match('Dune', 'movie', year: 2021)]),
      onOpen: (m) => opened = m,
      query: 'dune',
    );
    final play = find.byKey(const ValueKey('global-search-play-best'));
    await tester.tap(play); // tapping also gives it focus
    await tester.pump();
    opened = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(opened?.title, 'Dune');
  });

  testWidgets('on-screen keyboard types and searches', (tester) async {
    await _pump(
      tester,
      _sources(media: [_match('Dune', 'movie', year: 2021)]),
      onOpen: (_) {},
      query: '',
      keyboard: true,
    );
    expect(find.byKey(const ValueKey('global-search-keyboard')), findsOneWidget);
    for (final key in ['d', 'u', 'n', 'e']) {
      await tester.tap(find.byKey(ValueKey('osk-$key')));
      await tester.pump();
    }
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('global-search-field')),
    );
    expect(field.controller!.text, 'dune');
    await tester.tap(find.byKey(const ValueKey('osk-delete')));
    await tester.pump();
    expect(field.controller!.text, 'dun');
    await tester.tap(find.byKey(const ValueKey('osk-e')));
    await tester.tap(find.byKey(const ValueKey('osk-search')));
    await tester.pumpAndSettle();
    expect(find.textContaining('I found Dune (2021).'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('OK on the empty search box opens the on-screen keyboard', (
    tester,
  ) async {
    await _pump(tester, _sources(), onOpen: (_) {}, query: '', keyboard: false);
    expect(find.byKey(const ValueKey('global-search-keyboard')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('global-search-keyboard')), findsOneWidget);
  });

  testWidgets('on-screen keyboard fits a phone', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: GlobalSearchScreen(
          profileId: 1,
          sources: _sources(),
          showKeyboardOnStart: true,
          onOpen: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('osk-search')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keyword results show while Mavae is still thinking', (
    tester,
  ) async {
    final mavae = Completer<AiReply>();
    final sources = GlobalSearchSources(
      media: (_) async => const AiReply(text: ''),
      channels: (_) async => const AiReply(text: ''),
      music: (_) async =>
          AiReply(text: '', media: [_match('What\'s Going On', 'music')]),
      ask: (_) => mavae.future,
    );
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: MillitopThemeController.themes.first.toThemeData(),
        home: GlobalSearchScreen(
          profileId: 1,
          sources: sources,
          // A song title that also reads like a question for Mavae.
          initialQuery: 'what\'s going on',
          onOpen: (_) async {},
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // The song is already offered; Mavae has not answered yet.
    expect(find.text('Music'), findsOneWidget);
    expect(find.text('Play What\'s Going On'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-search-thinking')), findsOneWidget);

    mavae.complete(const AiReply(text: 'That one is by Marvin Gaye.'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('global-search-thinking')), findsNothing);
    expect(find.text('That one is by Marvin Gaye.'), findsOneWidget);
    expect(find.text('Music'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('questions go to Mavae and her answer leads', (tester) async {
    String? asked;
    AiMediaMatch? opened;
    final sources = GlobalSearchSources(
      media: (_) async => const AiReply(text: ''),
      channels: (_) async => const AiReply(text: ''),
      music: (_) async => const AiReply(text: ''),
      ask: (question) async {
        asked = question;
        return AiReply(
          text: 'The Browns play the Steelers at 8:15 PM on CBS.',
          media: [_match('US: CBS', 'channel')],
        );
      },
    );
    await _pump(
      tester,
      sources,
      onOpen: (m) => opened = m,
      query: 'Is the browns game on tonight?',
    );
    expect(asked, 'Is the browns game on tonight?');
    expect(
      find.text('The Browns play the Steelers at 8:15 PM on CBS.'),
      findsOneWidget,
    );
    expect(find.text('Mavae found'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('global-search-play-best')));
    await tester.pump();
    expect(opened?.title, 'US: CBS');
  });

  testWidgets('keyword search finds what is on TV right now', (tester) async {
    String? searched;
    final sources = GlobalSearchSources(
      media: (_) async => const AiReply(text: ''),
      channels: (_) async => const AiReply(text: ''),
      music: (_) async => const AiReply(text: ''),
      onTv: (query) async {
        searched = query;
        return AiReply(
          text: '',
          media: [
            AiMediaMatch(
              sourceId: 'xt',
              sourceName: 'Provider',
              mediaId: 'name:us: fox hd',
              title: 'US: FOX HD',
              mediaType: 'channel',
              cachedAt: DateTime(2026),
              overview: "On now: NCAA Women's Basketball: Duke at North Carolina",
            ),
          ],
        );
      },
    );
    await _pump(tester, sources, onOpen: (_) {}, query: 'Duke Basketball');
    expect(searched, 'Duke Basketball');
    expect(
      find.text(
        "NCAA Women's Basketball: Duke at North Carolina is on US: FOX HD right now.",
      ),
      findsOneWidget,
    );
    expect(find.text('On TV now & later'), findsOneWidget);
    expect(find.text('Watch US: FOX HD'), findsOneWidget);
  });

  testWidgets('Yes, record it carries out Mavae\'s offer', (tester) async {
    AiActionProposal? confirmed;
    final proposal = AiActionProposal(
      tool: 'record_program',
      arguments: const {'title': 'Raiders at Browns'},
      summary: 'Record',
      connectionKey: '',
      stateKey: 'dvr',
    );
    final sources = GlobalSearchSources(
      media: (_) async => const AiReply(text: ''),
      channels: (_) async => const AiReply(text: ''),
      music: (_) async => const AiReply(text: ''),
      ask: (_) async => AiReply(
        text: 'No, the Browns don’t play tonight. Want me to record it?',
        media: [_match('US (Peacock 026)', 'channel')],
        proposal: proposal,
      ),
      confirm: (offer) async {
        confirmed = offer;
        return 'Done — I’ll record “Raiders at Browns”.';
      },
    );
    await _pump(
      tester,
      sources,
      onOpen: (_) {},
      query: 'Do the browns play tonight?',
    );
    await tester.tap(find.byKey(const ValueKey('global-search-confirm')));
    await tester.pumpAndSettle();
    expect(confirmed, same(proposal));
    expect(find.text('Done — I’ll record “Raiders at Browns”.'), findsOneWidget);
    expect(find.byKey(const ValueKey('global-search-confirm')), findsNothing);
  });

  test('which searches count as questions for Mavae', () {
    expect(GlobalSearchSources.looksLikeQuestion('Is the browns game on tonight?'), isTrue);
    expect(GlobalSearchSources.looksLikeQuestion('play something funny'), isTrue);
    expect(GlobalSearchSources.looksLikeQuestion('what channel is espn'), isTrue);
    expect(GlobalSearchSources.looksLikeQuestion('dune'), isFalse);
    expect(GlobalSearchSources.looksLikeQuestion('the big chill'), isFalse);
  });

  test('MILLITOP Midnight is the default theme and round-trips storage', () {
    expect(MillitopThemeController.themes.first.id, MillitopThemeId.millitopMidnight);
    expect(MillitopThemeController.fromStorage(null), MillitopThemeId.millitopMidnight);
    expect(
      MillitopThemeController.fromStorage(
        MillitopThemeController.toStorage(MillitopThemeId.millitopMidnight),
      ),
      MillitopThemeId.millitopMidnight,
    );
    expect(MillitopThemeController.fromStorage('aurora-glass'), MillitopThemeId.auroraGlass);
  });

  testWidgets('a channel name on its own shows what is on and offers to tune in', (tester) async {
    await _pump(
      tester,
      _sources(
        channels: [
          AiMediaMatch(
            sourceId: 's',
            sourceName: 'Provider',
            mediaId: 'tvg:food',
            title: 'Food Network',
            mediaType: 'channel',
            cachedAt: DateTime(2026),
          ),
        ],
        whatsOn: 'Right now: Chopped (until 3:00 PM), then Beat Bobby Flay.',
      ),
      onOpen: (_) {},
      query: 'food network',
    );
    expect(find.textContaining('Food Network is on Live TV.'), findsOneWidget);
    expect(find.textContaining('Right now: Chopped'), findsOneWidget);
    expect(find.textContaining('Want me to tune in?'), findsOneWidget);
    expect(find.textContaining('couldn’t find'), findsNothing);
  });
}
