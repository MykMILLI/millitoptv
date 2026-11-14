import 'billing_models.dart';
import 'billing_notice_store.dart';
import 'household_billing.dart';

class BillingNoticeCandidate {
  final String accountId;
  final AccountInvoice invoice;
  final int pendingCount;

  const BillingNoticeCandidate({
    required this.accountId,
    required this.invoice,
    required this.pendingCount,
  });

  String get key => '$accountId:${invoice.id}';
}

class BillingNoticeCoordinator {
  BillingNoticeCoordinator({
    required this.controller,
    required this.store,
  });

  final HouseholdBillingController controller;
  final BillingNoticeStore store;
  final Set<String> _suppressedForSession = <String>{};
  String? _presentedKey;
  int _profileId = -1;
  int _refreshToken = 0;

  void onProfileChanged(int profileId) {
    if (_profileId == profileId) {
      return;
    }
    _profileId = profileId;
    _refreshToken++;
    _presentedKey = null;
    _suppressedForSession.clear();
  }

  Future<BillingNoticeCandidate?> refresh({
    required int profileId,
    required bool playbackActive,
  }) async {
    onProfileChanged(profileId);
    final run = ++_refreshToken;
    await controller.load();
    if (run != _refreshToken || _profileId != profileId) {
      return null;
    }
    final snapshot = controller.snapshot;
    if (snapshot == null ||
        !snapshot.linked ||
        snapshot.locked ||
        !snapshot.financialAvailable ||
        snapshot.accountId.isEmpty) {
      _presentedKey = null;
      return null;
    }
    final accountId = snapshot.accountId;
    final acknowledged = await store.acknowledgedInvoiceIds(accountId);
    if (run != _refreshToken || _profileId != profileId) {
      return null;
    }
    final unpaid = snapshot.invoices
        .where(_invoiceOutstanding)
        .where((invoice) => !acknowledged.contains(invoice.id))
        .toList();
    if (unpaid.isEmpty) {
      _presentedKey = null;
      return null;
    }
    final pendingCount = unpaid.length;
    final candidateInvoice = unpaid.firstWhere(
      (invoice) =>
          !_suppressedForSession.contains('$accountId:${invoice.id}') &&
          _presentedKey != '$accountId:${invoice.id}',
      orElse: () => const AccountInvoice(
        id: '',
        number: '',
        title: '',
        description: '',
        status: '',
        currency: 'USD',
        total: 'USD 0.00',
        paid: 'USD 0.00',
        remaining: 'USD 0.00',
        canPay: false,
      ),
    );
    if (candidateInvoice.id.isEmpty || playbackActive) {
      return null;
    }
    final candidate = BillingNoticeCandidate(
      accountId: accountId,
      invoice: candidateInvoice,
      pendingCount: pendingCount,
    );
    _presentedKey = candidate.key;
    return candidate;
  }

  void dismissForNow(BillingNoticeCandidate candidate) {
    _suppressedForSession.add(candidate.key);
    if (_presentedKey == candidate.key) {
      _presentedKey = null;
    }
  }

  Future<void> acknowledge(BillingNoticeCandidate candidate) async {
    await store.acknowledgeInvoice(candidate.accountId, candidate.invoice.id);
    dismissForNow(candidate);
  }
}

bool _invoiceOutstanding(AccountInvoice invoice) {
  if (!invoice.canPay) {
    return false;
  }
  final status = invoice.status.toLowerCase();
  if (status == 'paid' || status == 'void') {
    return false;
  }
  final amount = RegExp(r'(-?\d+(?:\.\d+)?)').firstMatch(invoice.remaining);
  if (amount == null) {
    return true;
  }
  final value = double.tryParse(amount.group(1) ?? '');
  return value == null || value > 0;
}
