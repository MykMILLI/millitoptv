import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/screens/app_update_overlay.dart';
import 'package:millitop_tv/services/app_updates.dart';

// True when the focused control is inside the widget [finder] points at.
bool _focused(WidgetTester tester, Finder finder) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  final target = tester.element(finder);
  var found = false;
  context.visitAncestorElements((ancestor) {
    if (identical(ancestor, target)) found = true;
    return !found;
  });
  return found;
}

// The TV dialog's own dimming layer (routes add plain barriers of their own).
final _tvBarrier = find.byWidgetPredicate(
  (w) => w is ModalBarrier && w.color == const Color(0xB3000000),
);

void main() {
  tearDown(() => AppUpdates.instance.view.value = const AppUpdateView());

  testWidgets('TV offer is a centered dialog and the remote can reach it', (
    tester,
  ) async {
    AppUpdates.instance.view.value = const AppUpdateView(
      message: 'Millitop 2.1.0+124 is available.',
      release: {'assignmentId': 'a1', 'notes': 'Fixes'},
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppUpdateOverlay(tv: true, child: SizedBox.expand()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_tvBarrier, findsOneWidget);
    final installCenter = tester.getCenter(find.byType(FilledButton));
    final screen = tester.getSize(find.byType(Scaffold));
    expect(installCenter.dx, closeTo(screen.width / 2, screen.width * 0.25));
    expect(_focused(tester, find.byType(FilledButton)), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_focused(tester, find.widgetWithText(TextButton, 'Later')), isTrue);
  });

  testWidgets('TV notice can be closed with Select', (tester) async {
    AppUpdates.instance.view.value = const AppUpdateView(
      message: 'The update could not be checked.',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppUpdateOverlay(tv: true, child: SizedBox.expand()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_focused(tester, find.widgetWithText(TextButton, 'Close')), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(AppUpdates.instance.view.value.message, isEmpty);
    expect(find.text('Millitop app update'), findsNothing);
  });

  testWidgets('other devices keep the corner card', (tester) async {
    AppUpdates.instance.view.value = const AppUpdateView(
      message: 'Millitop 2.1.0+124 is available.',
      release: {'assignmentId': 'a1', 'notes': ''},
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AppUpdateOverlay(tv: false, child: SizedBox.expand()),
        ),
      ),
    );
    await tester.pump();
    final top = tester.getTopRight(find.text('Millitop app update'));
    expect(top.dy, lessThan(120));
    expect(_tvBarrier, findsNothing);
  });
}
