import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/main.dart';

void main() {
  tearDown(() => miniPlayerEntryNode = null);

  test('does nothing when no mini player is on screen', () {
    miniPlayerEntryNode = null;
    expect(focusMiniPlayer(), isFalse);
  });

  test('does nothing when the registered node is not attached', () {
    final node = FocusNode();
    miniPlayerEntryNode = node;
    expect(focusMiniPlayer(), isFalse);
    node.dispose();
  });

  testWidgets('moves remote focus into the mini player', (tester) async {
    final node = FocusNode();
    miniPlayerEntryNode = node;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextButton(onPressed: () {}, child: const Text('content')),
              IconButton(
                focusNode: node,
                onPressed: () {},
                icon: const Icon(Icons.play_arrow),
              ),
            ],
          ),
        ),
      ),
    );
    expect(node.hasPrimaryFocus, isFalse);
    expect(focusMiniPlayer(), isTrue);
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
    node.dispose();
  });
}
