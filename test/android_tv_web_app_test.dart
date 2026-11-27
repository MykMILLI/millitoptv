import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/android_tv_platform.dart';
import 'package:millitop_tv/screens/web_app_screen.dart';

class FakeTv extends AndroidTvPlatform {
  int embyCalls = 0;
  int webCalls = 0;
  int storeCalls = 0;
  @override
  bool get isTv => true;
  @override
  Future<bool> launchEmby() async {
    embyCalls++;
    return false;
  }

  @override
  Future<bool> openWeb(String url) async {
    webCalls++;
    return false;
  }

  @override
  Future<bool> openEmbyStore() async {
    storeCalls++;
    return true;
  }
}

void main() {
  testWidgets('TV Emby uses native route and offers store when absent', (
    tester,
  ) async {
    final platform = FakeTv();
    await tester.pumpWidget(
      MaterialApp(
        home: WebAppScreen(
          title: 'Emby',
          url: 'https://fixture.invalid',
          profileId: 7,
          appId: 'emby',
          androidTv: platform,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.embyCalls, 1);
    expect(platform.webCalls, 0);
    expect(find.text('Open Emby in Google Play'), findsOneWidget);
    expect(find.text('Prepare Firefox for Millitop'), findsNothing);
    await tester.tap(find.text('Open Emby in Google Play'));
    await tester.pumpAndSettle();
    expect(platform.storeCalls, 1);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(platform.embyCalls, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'other TV web apps do not get misrouted to Emby or Windows setup',
    (tester) async {
      final platform = FakeTv();
      await tester.pumpWidget(
        MaterialApp(
          home: WebAppScreen(
            title: 'Another website',
            url: 'https://fixture.invalid',
            profileId: 7,
            appId: 'local:fixture',
            androidTv: platform,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(platform.webCalls, 1);
      expect(platform.embyCalls, 0);
      expect(find.textContaining('compatible TV browser'), findsOneWidget);
      expect(find.text('Open Emby in Google Play'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
