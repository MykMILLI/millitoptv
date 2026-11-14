import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:millitop_tv/services/billing_notice_store.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('acknowledged invoice IDs are persisted per account', () async {
    final store = BillingNoticeStore();
    await store.acknowledgeInvoice('account-a', 'INV-1');
    await store.acknowledgeInvoice('account-a', 'INV-2');
    await store.acknowledgeInvoice('account-b', 'INV-9');
    expect(await store.acknowledgedInvoiceIds('account-a'), {'INV-1', 'INV-2'});
    expect(await store.acknowledgedInvoiceIds('account-b'), {'INV-9'});
  });

  test('blank account/invoice IDs are ignored', () async {
    final store = BillingNoticeStore();
    await store.acknowledgeInvoice('', 'INV-1');
    await store.acknowledgeInvoice('account-a', '');
    expect(await store.acknowledgedInvoiceIds('account-a'), isEmpty);
  });
}

