import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/tv_density_scale.dart';

void main() {
  test('a 1080p TV that reports 960 wide is laid out at 1280', () {
    expect(TvDensityScale.scaleFor(960), closeTo(0.75, 0.001));
  });

  test('widths between 1280 and 1920 are left alone', () {
    expect(TvDensityScale.scaleFor(1280), 1);
    expect(TvDensityScale.scaleFor(1600), 1);
    expect(TvDensityScale.scaleFor(1920), 1);
  });

  test('a 4K screen that reports 3840 wide is scaled up to a 1920 layout', () {
    expect(TvDensityScale.scaleFor(3840), 2);
  });

  test('bad widths do not scale', () {
    expect(TvDensityScale.scaleFor(0), 1);
    expect(TvDensityScale.scaleFor(double.nan), 1);
  });

  testWidgets('the app sees a 1280 x 720 screen and taps still land', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Size? seen;
    var taps = 0;
    const key = ValueKey('button');
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            TvDensityScale(enabled: true, child: child!),
        home: Builder(
          builder: (context) {
            seen = MediaQuery.sizeOf(context);
            return Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                height: 100,
                child: ElevatedButton(
                  key: key,
                  onPressed: () => taps++,
                  child: const Text('Go'),
                ),
              ),
            );
          },
        ),
      ),
    );
    expect(seen!.width, closeTo(1280, 0.5));
    expect(seen!.height, closeTo(720, 0.5));
    final rect = tester.getRect(find.byKey(key));
    expect(rect.width, closeTo(150, 0.5));
    await tester.tap(find.byKey(key));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('other devices are not scaled', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Size? seen;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            TvDensityScale(enabled: false, child: child!),
        home: Builder(
          builder: (context) {
            seen = MediaQuery.sizeOf(context);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(seen!.width, closeTo(960, 0.5));
  });
}
