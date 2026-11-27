import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/managed_firefox_setup.dart';

class FakeSetup implements FirefoxSetupRunner {
  bool ready = false;
  bool installed = true;
  bool fail = false;
  bool active = false;
  final calls = <String>[];
  final purposes = <String>[];
  @override
  Future<Map<String, dynamic>> call(
    String action,
    int profile,
    String purpose,
    void Function(String, int) progress,
  ) async {
    calls.add(action);
    purposes.add(purpose);
    if (action == 'inspect') {
      return {
        'installed': installed,
        'ready': ready,
        'sessionActive': active,
        'executable': installed ? r'C:\Managed\firefox.exe' : null,
      };
    }
    if (action != 'activate-profile') {
      throw StateError('Runtime install attempted');
    }
    if (fail || !installed) {
      throw const FirefoxSetupException(
        'Rerun MILLITOPTV setup to repair browser components.',
      );
    }
    return {
      'type': 'prepared',
      'executable': r'C:\Managed\firefox.exe',
      'extensionsReady': true,
    };
  }
}

Future<void> launch(
  WidgetTester tester,
  ManagedFirefoxSetup setup,
  void Function(String?, Object?) completed, {
  String purpose = 'media',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              try {
                completed(
                  await setup.ensure(context, 2, purpose: purpose),
                  null,
                );
              } catch (error) {
                completed(null, error);
              }
            },
            child: const Text('Launch'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Launch'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('prepared browser returns without any setup UI or preparation', (
    tester,
  ) async {
    final runner = FakeSetup()..ready = true;
    String? path;
    await launch(
      tester,
      ManagedFirefoxSetup(runner: runner),
      (value, _) => path = value,
    );
    expect(path, r'C:\Managed\firefox.exe');
    expect(runner.calls, ['inspect']);
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets('fresh profile uses only offline installer-state activation', (
    tester,
  ) async {
    final runner = FakeSetup();
    String? path;
    await launch(
      tester,
      ManagedFirefoxSetup(runner: runner),
      (value, _) => path = value,
    );
    expect(path, r'C:\Managed\firefox.exe');
    expect(runner.calls, ['inspect', 'activate-profile']);
    expect(runner.calls, isNot(contains('ensure')));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Install and open'), findsNothing);
  });
  testWidgets('missing installation returns a repair error not an installer', (
    tester,
  ) async {
    final runner = FakeSetup()..installed = false;
    Object? error;
    await launch(
      tester,
      ManagedFirefoxSetup(runner: runner),
      (_, value) => error = value,
    );
    expect(error, isA<FirefoxSetupException>());
    expect(runner.calls, ['inspect', 'activate-profile']);
    expect(find.byType(AlertDialog), findsNothing);
  });
  testWidgets('failed offline activation never supplies an executable', (
    tester,
  ) async {
    final runner = FakeSetup()..fail = true;
    String? path;
    Object? error;
    await launch(tester, ManagedFirefoxSetup(runner: runner), (value, failure) {
      path = value;
      error = failure;
    });
    expect(path, isNull);
    expect(error, isA<FirefoxSetupException>());
  });
  testWidgets('active session prevents another profile preparation', (
    tester,
  ) async {
    final runner = FakeSetup()..active = true;
    Object? error;
    await launch(
      tester,
      ManagedFirefoxSetup(runner: runner),
      (_, value) => error = value,
    );
    expect(error, isA<FirefoxSetupException>());
    expect(runner.calls, ['inspect']);
  });
  testWidgets('payment profiles retain their separate provisioning purpose', (
    tester,
  ) async {
    final runner = FakeSetup();
    await launch(
      tester,
      ManagedFirefoxSetup(runner: runner),
      (_, __) {},
      purpose: 'payments',
    );
    expect(runner.purposes, ['payments', 'payments']);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
