import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/feature_off_screen.dart';
import 'package:millitop_tv/services/service_features.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServiceFeatures.instance.debugReset();
  });

  test('everything is on until a server answers', () {
    final f = ServiceFeatures.instance;
    expect(f.musicOn, isTrue);
    expect(f.youtubeOn, isTrue);
    expect(f.podcastsOn, isTrue);
    expect(f.tileAllowed('native:music'), isTrue);
  });

  test('extras the server leaves off are hidden, other tiles are untouched', () async {
    final f = ServiceFeatures.instance;
    await f.apply({'music': true, 'youtube': false, 'podcasts': false});
    expect(f.tileAllowed('native:music'), isTrue);
    expect(f.tileAllowed('native:youtube'), isFalse);
    expect(f.tileAllowed('native:podcasts'), isFalse);
    expect(f.tileAllowed('native:vod'), isTrue);
    expect(f.tileAllowed('web:something'), isTrue);
  });

  test('a missing key counts as off once the server has answered', () async {
    final f = ServiceFeatures.instance;
    await f.apply(<String, dynamic>{});
    expect(f.musicOn, isFalse);
    expect(f.youtubeOn, isFalse);
    expect(f.podcastsOn, isFalse);
  });

  test('an older server with no features map changes nothing', () async {
    final f = ServiceFeatures.instance;
    await f.apply(null);
    await f.apply('nope');
    expect(f.musicOn, isTrue);
  });

  test('reset turns everything back on', () async {
    final f = ServiceFeatures.instance;
    await f.apply({'music': false, 'youtube': false, 'podcasts': false});
    f.reset();
    expect(f.musicOn, isTrue);
  });

  test('the last answer is remembered for the next launch', () async {
    final f = ServiceFeatures.instance;
    await f.apply({'music': false, 'youtube': true, 'podcasts': false});
    f.debugReset();
    expect(f.musicOn, isTrue);
    await f.load();
    expect(f.musicOn, isFalse);
    expect(f.youtubeOn, isTrue);
  });

  testWidgets('a screen reached for an extra that is off says so', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: FeatureOffScreen(name: 'Music')),
    );
    expect(find.textContaining("Music isn't included"), findsOneWidget);
  });

  test('listeners hear about a change once, not on repeats', () async {
    final f = ServiceFeatures.instance;
    var calls = 0;
    f.addListener(() => calls++);
    await f.apply({'music': true, 'youtube': true, 'podcasts': true});
    await f.apply({'music': true, 'youtube': true, 'podcasts': true});
    expect(calls, 1);
  });
}
