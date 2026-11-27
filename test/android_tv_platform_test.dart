import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/android_tv_platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('millitop/test_android_tv');
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'capabilities') {
            return {'isTv': true};
          }
          return true;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  test('non-Android never calls Android native integration', () async {
    final platform = AndroidTvPlatform(
      channel: channel,
      androidOverride: false,
    );
    await platform.initialize();
    expect(platform.isTv, isFalse);
    expect(await platform.launchEmby(), isFalse);
    expect(calls, isEmpty);
  });
  test('TV detection is cached and native Emby dispatch is explicit', () async {
    final platform = AndroidTvPlatform(channel: channel, androidOverride: true);
    await platform.initialize();
    await platform.initialize();
    expect(platform.isTv, isTrue);
    expect(await platform.launchEmby(), isTrue);
    expect(calls.map((call) => call.method), ['capabilities', 'launchEmby']);
  });
  test('Emby route requires both Android TV and stable Emby app identity', () {
    expect(useNativeEmbyOnTv(isAndroidTv: true, appId: 'emby'), isTrue);
    expect(useNativeEmbyOnTv(isAndroidTv: false, appId: 'emby'), isFalse);
    expect(useNativeEmbyOnTv(isAndroidTv: true, appId: 'jellyfin'), isFalse);
    expect(
      useNativeEmbyOnTv(isAndroidTv: true, appId: 'managed:some-id'),
      isFalse,
    );
  });
  test('Android TV web intents reject unsafe addresses', () async {
    final platform = AndroidTvPlatform(channel: channel, androidOverride: true);
    await platform.initialize();
    await expectLater(
      platform.openWeb('javascript:alert(1)'),
      throwsFormatException,
    );
    await expectLater(
      platform.openWeb('https://user:pass@example.invalid'),
      throwsFormatException,
    );
    expect(calls.where((call) => call.method == 'openWeb'), isEmpty);
  });
}
