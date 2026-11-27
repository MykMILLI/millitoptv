import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/services/billing_checkout.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  final uri = Uri.parse('https://squareup.com/pay-invoice/test-fixture');
  test(
    'Android checkout dispatches without desktop window-manager methods',
    () async {
      Uri? opened;
      final checkout = SystemBillingCheckout(
        externalLauncher: (value) async {
          opened = value;
          return true;
        },
      );
      expect(await checkout.open(uri), isTrue);
      expect(opened, uri);
      await checkout.restore();
    },
  );
  test(
    'missing Android handler returns false and restoration remains safe',
    () async {
      final checkout = SystemBillingCheckout(
        externalLauncher: (_) async => false,
      );
      expect(await checkout.open(uri), isFalse);
      await checkout.restore();
    },
  );
  test(
    'Android launcher errors propagate without desktop restore calls',
    () async {
      final checkout = SystemBillingCheckout(
        externalLauncher: (_) async {
          throw StateError('mock launch failure');
        },
      );
      await expectLater(checkout.open(uri), throwsStateError);
      await checkout.restore();
    },
  );
  test(
    'checkout URL allowlist still rejects an unrelated payment URL',
    () async {
      var called = false;
      final checkout = SystemBillingCheckout(
        externalLauncher: (_) async {
          called = true;
          return true;
        },
      );
      await expectLater(
        checkout.open(Uri.parse('https://example.invalid/pay-invoice/test')),
        throwsA(isA<Exception>()),
      );
      expect(called, isFalse);
    },
  );
}
