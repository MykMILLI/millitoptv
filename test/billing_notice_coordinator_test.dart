import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/billing_notice_coordinator.dart';
import 'package:millitop_tv/services/billing_notice_store.dart';
import 'package:millitop_tv/services/billing_transport.dart';
import 'package:millitop_tv/services/household_billing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _invoice(String id) => {
  'id': id,
  'number': id,
  'title': 'Invoice $id',
  'description': 'Pending invoice',
  'status': 'PARTIALLY_PAID',
  'currency': 'USD',
  'totalMinor': '10000',
  'completedMinor': '1000',
  'remainingMinor': '9000',
  'dueDate': '2026-11-01',
  'canPay': true,
};

Map<String, dynamic> _snapshot({
  required String accountId,
  required List<Map<String, dynamic>> invoices,
}) => {
  'linked': true,
  'locked': false,
  'accountId': accountId,
  'householdName': 'Household',
  'financial': {
    'available': true,
    'complete': true,
    'checkedAt': '2026-10-24T15:00:00Z',
    'customer': {'name': 'Customer', 'email': 'test@example.invalid'},
    'balances': [
      {'currency': 'USD', 'dueMinor': '9000', 'pendingMinor': '0'},
    ],
    'invoices': invoices,
  },
  'projects': const [],
};

class _FakeBillingGateway implements HouseholdBillingGateway {
  @override
  String key = 'https://test.invalid|device-a';

  @override
  bool available = true;

  Completer<Map<String, dynamic>>? pendingAccount;
  Map<String, dynamic> account = _snapshot(
    accountId: 'account-a',
    invoices: [_invoice('INV-1')],
  );

  @override
  Future<void> initialize() async {}

  @override
  Future<Map<String, dynamic>> post(
    String route,
    Map<String, dynamic> body, {
    String? session,
  }) async {
    if (!available) {
      throw const BillingTransportException(401, 'connection', 'Unavailable.');
    }
    if (route != '/api/device/billing/account') {
      throw StateError('Unexpected route: $route');
    }
    if (pendingAccount != null) {
      return pendingAccount!.future;
    }
    return account;
  }

  @override
  Future<void> secureOrigin() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'new bill is detected through coordinator without account panel',
    () async {
      final gateway = _FakeBillingGateway();
      final controller = HouseholdBillingController(gateway: gateway);
      final coordinator = BillingNoticeCoordinator(
        controller: controller,
        store: BillingNoticeStore(),
      );
      addTearDown(controller.dispose);

      final candidate = await coordinator.refresh(
        profileId: 1,
        playbackActive: false,
      );

      expect(candidate, isNotNull);
      expect(candidate!.accountId, 'account-a');
      expect(candidate.invoice.id, 'INV-1');
    },
  );

  test('profile switch invalidates pending refresh result', () async {
    final gateway = _FakeBillingGateway();
    final controller = HouseholdBillingController(gateway: gateway);
    final coordinator = BillingNoticeCoordinator(
      controller: controller,
      store: BillingNoticeStore(),
    );
    addTearDown(controller.dispose);
    gateway.pendingAccount = Completer<Map<String, dynamic>>();

    final pending = coordinator.refresh(profileId: 1, playbackActive: false);
    coordinator.onProfileChanged(2);
    gateway.pendingAccount!.complete(
      _snapshot(accountId: 'account-a', invoices: [_invoice('INV-1')]),
    );

    expect(await pending, isNull);
  });

  test('playback-active defers notice until playback stops', () async {
    final gateway = _FakeBillingGateway();
    final controller = HouseholdBillingController(gateway: gateway);
    final coordinator = BillingNoticeCoordinator(
      controller: controller,
      store: BillingNoticeStore(),
    );
    addTearDown(controller.dispose);

    final blocked = await coordinator.refresh(
      profileId: 1,
      playbackActive: true,
    );
    expect(blocked, isNull);

    final candidate = await coordinator.refresh(
      profileId: 1,
      playbackActive: false,
    );
    expect(candidate?.invoice.id, 'INV-1');
  });

  test('acknowledging first notice exposes next unpaid invoice', () async {
    final gateway = _FakeBillingGateway();
    gateway.account = _snapshot(
      accountId: 'account-a',
      invoices: [_invoice('INV-1'), _invoice('INV-2')],
    );
    final controller = HouseholdBillingController(gateway: gateway);
    final coordinator = BillingNoticeCoordinator(
      controller: controller,
      store: BillingNoticeStore(),
    );
    addTearDown(controller.dispose);

    final first = await coordinator.refresh(
      profileId: 1,
      playbackActive: false,
    );
    expect(first?.invoice.id, 'INV-1');
    await coordinator.acknowledge(first!);

    final next = await coordinator.refresh(profileId: 1, playbackActive: false);
    expect(next?.invoice.id, 'INV-2');
  });
}
