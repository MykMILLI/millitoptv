import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/redesign/live_tv_browse.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets('search results are grouped and each group reports its tap', (
    tester,
  ) async {
    final taps = <String>[];
    await tester.pumpWidget(
      _host(
        LiveTvSearchResults(
          categories: const ['Sports', 'Sports news'],
          channels: const [
            LiveTvSearchHit(title: 'Sky Sports 1', detail: 'Darts', live: true),
          ],
          channelCount: 12,
          onNow: const [
            LiveTvSearchHit(
              title: 'Sports tonight',
              detail: 'News 24 · until 9:00 PM',
            ),
          ],
          onCategory: (i) => taps.add('category $i'),
          onChannel: (i) => taps.add('channel $i'),
          onProgramme: (i) => taps.add('programme $i'),
        ),
      ),
    );
    expect(find.text('CATEGORIES'), findsOneWidget);
    expect(find.text('CHANNELS · 12'), findsOneWidget);
    expect(find.text('ON NOW'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);
    await tester.tap(find.text('Sports news'));
    await tester.tap(find.text('Sky Sports 1'));
    await tester.tap(find.text('Sports tonight'));
    expect(taps, ['category 1', 'channel 0', 'programme 0']);
  });

  testWidgets('empty search explains that nothing matched', (tester) async {
    await tester.pumpWidget(
      _host(
        LiveTvSearchResults(
          categories: const [],
          channels: const [],
          onNow: const [],
          onCategory: (_) {},
          onChannel: (_) {},
          onProgramme: (_) {},
        ),
      ),
    );
    expect(find.textContaining('No channels'), findsOneWidget);
  });

  testWidgets('quick filters switch mode, toggle a category and open all', (
    tester,
  ) async {
    final events = <String>[];
    var selectedCategory = 'All';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => LiveTvQuickFilters(
              modes: const [('all', 'All'), ('favorites', 'Favourites')],
              selectedMode: 'all',
              categories: const ['News', 'Sports'],
              selectedCategory: selectedCategory,
              onMode: (id) => events.add('mode $id'),
              onCategory: (value) {
                events.add('category $value');
                setState(() => selectedCategory = value);
              },
              onAllCategories: () async {
                final picked = await showLiveTvCategoryPicker(
                  context,
                  categories: const ['All', 'News', 'Sports', 'Kids'],
                  selected: selectedCategory,
                );
                events.add('picked $picked');
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Favourites'));
    await tester.tap(find.text('Sports'));
    await tester.pump();
    await tester.tap(find.text('Sports'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('live-tv-all-categories')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ki');
    await tester.pumpAndSettle();
    expect(find.text('News'), findsOneWidget, reason: 'only the chip row');
    await tester.tap(find.text('Kids'));
    await tester.pumpAndSettle();
    expect(events, [
      'mode favorites',
      'category Sports',
      'category All',
      'picked Kids',
    ]);
  });
}
