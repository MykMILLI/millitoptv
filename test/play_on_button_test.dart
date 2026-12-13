import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/play_on_button.dart';

void main() {
  testWidgets('Play on is hidden until the device is linked to an account', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(children: [PlayOnButton(requestBuilder: () => null)]),
        ),
      ),
    );
    expect(find.byTooltip('Play on another device'), findsNothing);
  });
}
