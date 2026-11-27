import 'package:flutter/material.dart';
import '../services/billing_models.dart';
import '../services/billing_notice_coordinator.dart';

enum BillingNoticeAction { later, viewBill, pay, close }

class BillingNoticeDialog extends StatelessWidget {
  const BillingNoticeDialog({
    super.key,
    required this.candidate,
    required this.onChoose,
    this.autofocusLater = false,
  });
  final BillingNoticeCandidate candidate;
  final ValueChanged<BillingNoticeAction> onChoose;
  final bool autofocusLater;
  @override
  Widget build(BuildContext context) {
    final invoice = candidate.invoice;
    return AlertDialog(
      title: const Text('New bill available'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(invoice.title),
            const SizedBox(height: 8),
            Text(
              'Invoice #${invoice.number.isEmpty ? invoice.id : invoice.number}',
            ),
            const SizedBox(height: 4),
            Text(
              'Remaining: ${formatBillingMoney(invoice.currency, invoice.remaining)}',
            ),
            if (invoice.dueDate != null && invoice.dueDate!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('Due: ${invoice.dueDate}'),
            ],
            if (candidate.pendingCount > 1) ...[
              const SizedBox(height: 10),
              Text('${candidate.pendingCount} unpaid invoices are available.'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('billing-notice-later'),
          autofocus: autofocusLater,
          onPressed: () => onChoose(BillingNoticeAction.later),
          child: const Text('Later'),
        ),
        TextButton(
          key: const ValueKey('billing-notice-view'),
          onPressed: () => onChoose(BillingNoticeAction.viewBill),
          child: const Text('View bill'),
        ),
        if (invoice.canPay)
          FilledButton(
            key: const ValueKey('billing-notice-pay'),
            onPressed: () => onChoose(BillingNoticeAction.pay),
            child: const Text('Pay now'),
          ),
        FilledButton.tonal(
          key: const ValueKey('billing-notice-close'),
          onPressed: () => onChoose(BillingNoticeAction.close),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
