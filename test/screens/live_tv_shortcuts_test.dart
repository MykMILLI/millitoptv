import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/screens/live_tv_screen.dart';

class _ShortcutHarness extends StatefulWidget {
  const _ShortcutHarness({super.key});

  @override
  State<_ShortcutHarness> createState() => _ShortcutHarnessState();
}

class _ShortcutHarnessState extends State<_ShortcutHarness> {
  final FocusNode _fieldFocusNode = FocusNode();
  final FocusNode _surfaceFocusNode = FocusNode();
  final TextEditingController _controller = TextEditingController();
  int spaceShortcutCount = 0;
  bool shortcutsSuppressed = false;

  @override
  void initState() {
    super.initState();
    _fieldFocusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _fieldFocusNode.removeListener(_onFocusChange);
    _fieldFocusNode.dispose();
    _surfaceFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (!mounted) {
      return;
    }
    final nextSuppressed = _fieldFocusNode.hasFocus;
    if (shortcutsSuppressed == nextSuppressed) {
      return;
    }
    setState(() => shortcutsSuppressed = nextSuppressed);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: liveTvPlaybackShortcutBindings(
        shortcutsSuppressed: shortcutsSuppressed,
        onTogglePlayPause: () => setState(() => spaceShortcutCount += 1),
      ),
      child: Focus(
        autofocus: true,
        focusNode: _surfaceFocusNode,
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TextFormField(
                  focusNode: _fieldFocusNode,
                  controller: _controller,
                  decoration: const InputDecoration(labelText: 'Search'),
                ),
                Text('space:$spaceShortcutCount'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> typePhysicalKey(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    String? character,
  }) async {
    await simulateKeyDownEvent(key, character: character);
    await tester.pump();
    await simulateKeyUpEvent(key);
    await tester.pump();
  }

  testWidgets(
    'Space shortcut fires outside text editing and not while typing',
    (tester) async {
      final harnessKey = GlobalKey<_ShortcutHarnessState>();
      await tester.pumpWidget(_ShortcutHarness(key: harnessKey));
      await tester.pumpAndSettle();

      final countFinder = find.text('space:0');
      expect(countFinder, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(find.text('space:1'), findsOneWidget);

      final field = find.byType(TextFormField);
      await tester.tap(field);
      await tester.pump();
      await tester.showKeyboard(field);
      await tester.pump();
      expect(harnessKey.currentState?.shortcutsSuppressed, isTrue);

      await tester.enterText(field, 'NBA');
      await tester.pump();
      await typePhysicalKey(tester, LogicalKeyboardKey.space, character: ' ');
      await tester.enterText(field, 'NBA TV');
      await tester.pump();

      expect(
        harnessKey.currentState?._controller.text.toLowerCase(),
        equals('nba tv'),
      );
      expect(find.text('space:1'), findsOneWidget);
    },
  );

  testWidgets(
    'Text editing behavior remains intact while shortcuts are suppressed',
    (tester) async {
      final harnessKey = GlobalKey<_ShortcutHarnessState>();
      await tester.pumpWidget(_ShortcutHarness(key: harnessKey));
      await tester.pumpAndSettle();

      final field = find.byType(TextFormField);
      await tester.tap(field);
      await tester.pump();
      await tester.showKeyboard(field);
      await tester.pump();

      await tester.enterText(field, 'NBA TV');
      await tester.pump();
      await typePhysicalKey(tester, LogicalKeyboardKey.arrowLeft);
      await typePhysicalKey(tester, LogicalKeyboardKey.arrowLeft);
      await typePhysicalKey(tester, LogicalKeyboardKey.backspace);
      expect(
        harnessKey.currentState?._controller.text.toLowerCase(),
        equals('nbatv'),
      );
      expect(harnessKey.currentState?.spaceShortcutCount, equals(0));
    },
  );
}
