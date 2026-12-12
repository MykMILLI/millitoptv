import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/screens/home/home_search_hero.dart';

Future<SemanticsHandle> _pump(WidgetTester tester, double width) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // find.bySemanticsLabel only sees labels while semantics is switched on.
  // The caller disposes the handle before its test ends.
  final semantics = tester.ensureSemantics();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: HomeSearchHero(compact: false, onSearch: () {}, onAskMavae: () {}),
      ),
    ),
  );
  await tester.pump();
  return semantics;
}

void main() {
  testWidgets('wide screens put Search and Ask Mavae side by side', (
    tester,
  ) async {
    final semantics = await _pump(tester, 1280);
    final search = tester.getRect(find.bySemanticsLabel(RegExp('Search shows')));
    final ask = tester.getRect(find.bySemanticsLabel(RegExp('Ask Mavae')));
    expect(ask.center.dy, closeTo(search.center.dy, 1));
    expect(ask.left, greaterThan(search.right));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('narrow screens stack them and nothing is cut off', (
    tester,
  ) async {
    final semantics = await _pump(tester, 640);
    final search = tester.getRect(find.bySemanticsLabel(RegExp('Search shows')));
    final ask = tester.getRect(find.bySemanticsLabel(RegExp('Ask Mavae')));
    expect(ask.top, greaterThan(search.bottom - 1));
    expect(search.left, greaterThanOrEqualTo(0));
    expect(search.right, lessThanOrEqualTo(640));
    expect(ask.right, lessThanOrEqualTo(640));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('the question has room for the tails of p, y and g', (
    tester,
  ) async {
    final semantics = await _pump(tester, 1280);
    final text = tester.renderObject<RenderBox>(
      find.text('What do you want to play?'),
    );
    final padded = tester.getSize(
      find.ancestor(
        of: find.text('What do you want to play?'),
        matching: find.byType(Padding),
      ).first,
    );
    expect(padded.height, greaterThan(text.size.height + 10));
    semantics.dispose();
  });
}
