import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/tv_input_scope.dart';

void main() {
  testWidgets('TV D-pad moves between controls and Select activates once', (
    tester,
  ) async {
    final first = FocusNode();
    final second = FocusNode();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TvInputScope(
          enabled: true,
          child: Scaffold(
            body: Column(
              children: [
                FilledButton(
                  focusNode: first,
                  onPressed: () {},
                  child: const Text('First'),
                ),
                FilledButton(
                  focusNode: second,
                  onPressed: () => selected++,
                  child: const Text('Second'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    first.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(second.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('field Select requests IME on the existing editable field', (
    tester,
  ) async {
    final fieldFocus = FocusNode();
    addTearDown(fieldFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: TvInputScope(
          enabled: true,
          child: Scaffold(body: TextField(focusNode: fieldFocus)),
        ),
      ),
    );
    fieldFocus.requestFocus();
    await tester.pumpAndSettle();
    tester.testTextInput.hide();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(find.byType(TextField), 'NBA TV');
    expect(find.text('NBA TV'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('non-TV leaves focus highlight policy unchanged', (tester) async {
    final previous = FocusManager.instance.highlightStrategy;
    await tester.pumpWidget(
      const MaterialApp(
        home: TvInputScope(enabled: false, child: Scaffold(body: TextField())),
      ),
    );
    expect(FocusManager.instance.highlightStrategy, previous);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('D-pad focus on a field leaves the keyboard closed until Select', (
    tester,
  ) async {
    final button = FocusNode();
    final fieldFocus = FocusNode();
    addTearDown(button.dispose);
    addTearDown(fieldFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: TvInputScope(
          enabled: true,
          child: Scaffold(
            body: Column(
              children: [
                FilledButton(
                  focusNode: button,
                  onPressed: () {},
                  child: const Text('Before'),
                ),
                TextField(focusNode: fieldFocus),
              ],
            ),
          ),
        ),
      ),
    );
    button.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(fieldFocus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
