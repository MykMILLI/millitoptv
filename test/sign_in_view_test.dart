import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/profiles/sign_in_view.dart';
import 'package:millitop_tv/screens/household_logins_card.dart';

Widget _signIn({List<String>? log}) => MaterialApp(
  home: Scaffold(
    body: SignInView(
      address: TextEditingController(text: 'https://tvadmin.millitop.net'),
      onSignedIn: () async => log?.add('signed-in'),
      pairingView: (back) => Column(
        children: [
          const Text('PAIRING FORM'),
          TextButton(onPressed: back, child: const Text('back')),
        ],
      ),
    ),
  ),
);

void main() {
  for (final size in const [Size(360, 740), Size(1920, 1080)]) {
    testWidgets('sign-in screen fits ${size.width.toInt()}px and offers email, password and pairing', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_signIn());
      expect(find.text('Welcome to MILLITOP TV'), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-password')), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-submit')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('pairing code stays one tap away and comes back', (tester) async {
    await tester.pumpWidget(_signIn());
    await tester.ensureVisible(find.byKey(const ValueKey('sign-in-use-code')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sign-in-use-code')));
    await tester.pump();
    expect(find.text('PAIRING FORM'), findsOneWidget);
    await tester.tap(find.text('back'));
    await tester.pump();
    expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
  });

  testWidgets('forgot password asks for the email only', (tester) async {
    await tester.pumpWidget(_signIn());
    await tester.ensureVisible(find.byKey(const ValueKey('sign-in-forgot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sign-in-forgot')));
    await tester.pump();
    expect(find.text('Reset your password'), findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in-password')), findsNothing);
    expect(find.text('Send reset link'), findsOneWidget);
    expect(find.text('Back to sign in'), findsOneWidget);
  });

  testWidgets('empty fields explain what is missing', (tester) async {
    await tester.pumpWidget(_signIn());
    await tester.ensureVisible(find.byKey(const ValueKey('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sign-in-submit')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('sign-in-error')), findsOneWidget);
  });

  group('Account > Household logins', () {
    Widget card(Map<String, dynamic> account) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: HouseholdLoginsCard(loadAccount: () async => account)),
      ),
    );

    testWidgets('owners see members and can invite', (tester) async {
      await tester.pumpWidget(card({
        'signedIn': true,
        'household': {'id': 'h', 'name': 'Smith household'},
        'member': {'id': 'm1', 'email': 'ana@x.co', 'role': 'owner'},
        'members': [
          {'id': 'm1', 'email': 'ana@x.co', 'role': 'owner', 'status': 'active', 'devices': 2},
          {'id': 'm2', 'email': 'kid@x.co', 'name': 'Sam', 'role': 'member', 'status': 'invited', 'devices': 0},
        ],
        'emailConfigured': true,
      }));
      await tester.pumpAndSettle();
      expect(find.text('Household logins'), findsOneWidget);
      expect(find.textContaining('Owner of Smith household'), findsOneWidget);
      expect(find.text('Sam · kid@x.co'), findsOneWidget);
      expect(find.text('Send again'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);
      expect(find.byKey(const ValueKey('household-invite-email')), findsOneWidget);
      expect(find.byKey(const ValueKey('household-sign-out')), findsOneWidget);
    });

    testWidgets('members see who they are signed in as, without managing others', (tester) async {
      await tester.pumpWidget(card({
        'signedIn': true,
        'household': {'id': 'h', 'name': 'Smith household'},
        'member': {'id': 'm2', 'email': 'kid@x.co', 'role': 'member'},
        'members': null,
      }));
      await tester.pumpAndSettle();
      expect(find.textContaining('Member of Smith household'), findsOneWidget);
      expect(find.byKey(const ValueKey('household-invite-email')), findsNothing);
      expect(find.byKey(const ValueKey('household-sign-out')), findsOneWidget);
    });

    testWidgets('paired devices just explain email sign-in', (tester) async {
      await tester.pumpWidget(card({
        'signedIn': false,
        'household': {'id': 'h', 'name': 'Smith household'},
        'member': null,
      }));
      await tester.pumpAndSettle();
      expect(find.textContaining('set up with a pairing code'), findsOneWidget);
      expect(find.byKey(const ValueKey('household-sign-out')), findsNothing);
    });

    testWidgets('older servers hide the card', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: HouseholdLoginsCard(loadAccount: () async => throw StateError('404'))),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('household-logins-card')), findsNothing);
    });
  });
}
