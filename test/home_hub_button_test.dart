import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/widgets/home_hub_button.dart';

void main() {
  test('default Home Hub address points at the family home screen', () {
    expect(homeHubHomeScreenUrl, 'https://hub.millitop.net/home-screen');
  });

  testWidgets('Home Screen button is hidden outside the browser build', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HomeHubButton())));
    expect(find.text('Home Screen'), findsNothing);
  });
}
