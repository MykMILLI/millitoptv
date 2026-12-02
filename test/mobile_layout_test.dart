import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/main.dart';
import 'package:millitop_tv/widgets/launcher_sidebar.dart';
import 'package:millitop_tv/widgets/mobile_shell.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Reference devices (logical pixels). Fold 7 sizes are approximate.
const _devices = <String, Size>{
  'Galaxy S25 Ultra portrait': Size(412, 915),
  'Galaxy S25 Ultra landscape': Size(915, 412),
  'Galaxy Tab S9+ portrait': Size(800, 1280),
  'Galaxy Tab S9+ landscape': Size(1280, 800),
  'Galaxy Z Fold 7 closed': Size(393, 900),
  'Galaxy Z Fold 7 closed landscape': Size(900, 393),
  'Galaxy Z Fold 7 open': Size(884, 790),
};

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(const MaterialApp(home: Launcher(profileId: 1)));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 2500));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('screen shapes map to the right layout', () {
    expect(launcherLayoutFor(const Size(412, 915)), LauncherLayout.phone);
    expect(launcherLayoutFor(const Size(393, 900)), LauncherLayout.phone);
    expect(launcherLayoutFor(const Size(915, 412)), LauncherLayout.phoneLandscape);
    expect(launcherLayoutFor(const Size(900, 393)), LauncherLayout.phoneLandscape);
    expect(launcherLayoutFor(const Size(800, 1280)), LauncherLayout.tablet);
    expect(launcherLayoutFor(const Size(884, 790)), LauncherLayout.tablet);
    expect(launcherLayoutFor(const Size(1280, 800)), LauncherLayout.wide);
  });

  for (final device in _devices.entries) {
    testWidgets('${device.key} gets a clean touch layout', (tester) async {
      await _pump(tester, device.value);
      final layout = launcherLayoutFor(device.value);
      switch (layout) {
        case LauncherLayout.phone:
          expect(find.byKey(const ValueKey('mobile-bottom-nav')), findsOneWidget);
          expect(find.byKey(const ValueKey('mobile-nav-rail')), findsNothing);
          expect(find.byType(LauncherSidebar), findsNothing);
        case LauncherLayout.phoneLandscape:
        case LauncherLayout.tablet:
          expect(find.byKey(const ValueKey('mobile-nav-rail')), findsOneWidget);
          expect(find.byKey(const ValueKey('mobile-bottom-nav')), findsNothing);
          expect(find.byType(LauncherSidebar), findsNothing);
        case LauncherLayout.wide:
          expect(find.byType(LauncherSidebar), findsOneWidget);
      }
      if (layout != LauncherLayout.wide) {
        expect(find.byKey(const ValueKey('mobile-top-bar')), findsOneWidget);
        // No TV-style footer or oversized buttons on touch screens.
        expect(find.byKey(const ValueKey('footer-switch-profile')), findsNothing);
        expect(find.text('Support Assist'), findsNothing);
      }
      expect(tester.takeException(), isNull, reason: device.key);
    });
  }

  testWidgets('phone tabs are Home, Live TV, Movies, Music and More', (
    tester,
  ) async {
    await _pump(tester, const Size(412, 915));
    final nav = find.byKey(const ValueKey('mobile-bottom-nav'));
    final labels = tester
        .widgetList<NavigationDestination>(
          find.descendant(of: nav, matching: find.byType(NavigationDestination)),
        )
        .map((d) => d.label)
        .toList();
    expect(labels.first, 'Home');
    expect(labels.last, 'More');
    expect(labels, containsAllInOrder(['Live TV', 'Movies']));
    expect(labels, isNot(contains('Search')));
    await tester.tap(find.byKey(const ValueKey('mobile-nav-more')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mobile-more-sheet')),
        matching: find.byKey(const ValueKey('sidebar-search')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('More holds everything that is not a main tab', (tester) async {
    await _pump(tester, const Size(412, 915));
    await tester.tap(find.byKey(const ValueKey('mobile-nav-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mobile-more-sheet')), findsOneWidget);
    for (final label in ['Sleep sounds & timer', 'This device', 'Settings', 'Themes']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone app tiles are a compact grid, not big cards', (tester) async {
    await _pump(tester, const Size(412, 915));
    final tiles = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('home-app-tile-'),
    );
    if (tiles.evaluate().isNotEmpty) {
      final width = tester.getSize(tiles.first).width;
      expect(width, lessThan(110));
    }
    expect(find.widgetWithText(FilledButton, 'Open'), findsNothing);
  });
}
