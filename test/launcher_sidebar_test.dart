import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/main.dart';
import 'package:millitop_tv/screens/home/home_search_hero.dart';
import 'package:millitop_tv/screens/home/home_welcome_bar.dart';
import 'package:millitop_tv/services/device_connection.dart';
import 'package:millitop_tv/widgets/launcher_sidebar.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _pumpLauncher(WidgetTester tester, Size size) async {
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

  testWidgets('wide screens get the sidebar with the short main menu', (
    tester,
  ) async {
    // This household uses Home Hub, so its button is in the sidebar.
    DeviceConnection.instance.homeHub.value = true;
    addTearDown(() => DeviceConnection.instance.homeHub.value = false);
    await _pumpLauncher(tester, const Size(1920, 1080));
    expect(find.byType(LauncherSidebar), findsOneWidget);
    for (final key in [
      'sidebar-page-0',
      'sidebar-search',
      'sidebar-live-tv',
      'sidebar-movies',
      'sidebar-music',
      'sidebar-page-5',
      'sidebar-page-1',
      'sidebar-page-2',
      'sidebar-page-4',
      'sidebar-page-3',
      'sidebar-help',
      'sidebar-home-hub',
      'launcher-themes',
      'launcher-settings',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(find.text('Recordings'), findsOneWidget);
    expect(find.text('Messages'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home Hub stays hidden for households that do not use it', (
    tester,
  ) async {
    DeviceConnection.instance.homeHub.value = false;
    await _pumpLauncher(tester, const Size(1920, 1080));
    expect(find.byKey(const ValueKey('sidebar-help')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-home-hub')), findsNothing);
  });

  testWidgets('wide Home follows the approved order without clutter', (
    tester,
  ) async {
    await _pumpLauncher(tester, const Size(1920, 1080));
    final welcome = tester.getTopLeft(find.byType(HomeWelcomeBar)).dy;
    final search = tester.getTopLeft(find.byType(HomeSearchHero)).dy;
    final apps = tester.getTopLeft(find.text('Your apps')).dy;
    expect(welcome, lessThan(search));
    expect(search, lessThan(apps));
    // Support card and buttons moved to the sidebar on wide screens.
    expect(find.text('From your support team'), findsNothing);
    expect(find.text('Support Assist'), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-help')), findsOneWidget);
  });

  testWidgets('sidebar switches pages', (tester) async {
    await _pumpLauncher(tester, const Size(1920, 1080));
    // Messages shows a loading spinner that never settles in tests, so wait a
    // fixed time rather than pumpAndSettle.
    await tester.tap(find.byKey(const ValueKey('sidebar-page-4')));
    await tester.pump(const Duration(milliseconds: 400));
    final launcher = tester.state(find.byType(Launcher)) as dynamic;
    expect(launcher.page, 4);
    await tester.tap(find.byKey(const ValueKey('sidebar-page-0')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(launcher.page, 0);
  });

  testWidgets('apps hidden for a profile are not in the sidebar', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'home.hiddenApps.v1.1': ['native:music'],
    });
    await _pumpLauncher(tester, const Size(1920, 1080));
    expect(find.byKey(const ValueKey('sidebar-music')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar-live-tv')), findsOneWidget);
  });

  testWidgets('phones use the touch layout instead of the sidebar', (
    tester,
  ) async {
    await _pumpLauncher(tester, const Size(412, 915));
    expect(find.byType(LauncherSidebar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
