import 'package:shared_preferences/shared_preferences.dart';

class BillingNoticeStore {
  static const _prefix = 'billing.notice.ack.v1.';

  Future<Set<String>> acknowledgedInvoiceIds(String accountId) async {
    final key = _key(accountId);
    final values = (await SharedPreferences.getInstance()).getStringList(key);
    if (values == null) {
      return {};
    }
    return values
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet();
  }

  Future<void> acknowledgeInvoice(String accountId, String invoiceId) async {
    final normalizedAccount = accountId.trim();
    final normalizedInvoice = invoiceId.trim();
    if (normalizedAccount.isEmpty || normalizedInvoice.isEmpty) {
      return;
    }
    final values = await acknowledgedInvoiceIds(normalizedAccount);
    values.add(normalizedInvoice);
    final sorted = values.toList()..sort();
    if (!await (await SharedPreferences.getInstance()).setStringList(
      _key(normalizedAccount),
      sorted,
    )) {
      throw StateError('Could not save billing notification state.');
    }
  }

  String _key(String accountId) => '$_prefix${accountId.trim()}';
}

