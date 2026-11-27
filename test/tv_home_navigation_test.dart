import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/tv_home_destination_grid.dart';
import 'package:millitop_tv/widgets/tv_input_scope.dart';

List<TvHomeDestination> destinations(VoidCallback onPressed) => [
  for (var index = 0; index < 5; index++)
    TvHomeDestination(
      id: 'item-$index',
      title: 'Destination $index',
      icon: Icons.live_tv,
      onPressed: onPressed,
    ),
];

Widget harness(List<TvHomeDestination> items) => MaterialApp(
  home: TvInputScope(
    enabled: true,
    child: Scaffold(
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TvHomeDestinationGrid(
                storageId: 'test-home',
                destinations: items,
              ),
              FilledButton(onPressed: () {}, child: const Text('More')),
            ],
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('TV grid fits common logical viewports', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [
      const Size(960, 540),
      const Size(1280, 720),
      const Size(640, 360),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(harness(destinations(() {})));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('arrows use fixed rows and handle incomplete final row', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(harness(destinations(() {})));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-home:item-0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-home:item-0');
    for (var index = 0; index < 3; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-home:item-2');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-home:item-4');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('More'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot(startsWith('tv-home:')),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final key in [
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
    LogicalKeyboardKey.space,
  ]) {
    testWidgets('${key.debugName} activates grid once despite repeat', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(harness(destinations(() => calls++)));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('rebuilding destinations does not reset keyboard focus', (
    tester,
  ) async {
    await tester.pumpWidget(harness(destinations(() {})));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    final previous = FocusManager.instance.primaryFocus;
    await tester.pumpWidget(harness(destinations(() {})));
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(previous));
    expect(previous?.debugLabel, 'tv-home:item-1');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('returning from a route restores the launching tile', (
    tester,
  ) async {
    late BuildContext homeContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            homeContext = context;
            return Scaffold(
              body: TvInputScope(
                enabled: true,
                child: SingleChildScrollView(
                  child: TvHomeDestinationGrid(
                    storageId: 'route-home',
                    destinations: destinations(() {
                      Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => const Scaffold(
                            body: Center(child: Text('Destination screen')),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Destination screen'), findsOneWidget);
    Navigator.of(homeContext).pop();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-home:item-1');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final key in [
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  ]) {
    testWidgets('${key.debugName} requests keyboard for a TV field', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: TvInputScope(
            enabled: true,
            child: Scaffold(body: TextField(focusNode: focus)),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      tester.testTextInput.hide();
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
