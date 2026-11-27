import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/billing_models.dart';
import 'package:millitop_tv/services/billing_notice_coordinator.dart';
import 'package:millitop_tv/widgets/billing_notice_dialog.dart';
import 'package:millitop_tv/widgets/tv_input_scope.dart';

const candidate = BillingNoticeCandidate(
  accountId: 'fixture-account',
  pendingCount: 1,
  invoice: AccountInvoice(
    id: 'fixture-invoice',
    number: 'TEST',
    title: 'Test invoice',
    description: '',
    status: 'unpaid',
    currency: 'USD',
    total: '1500',
    paid: '0',
    remaining: '1500',
    canPay: true,
  ),
);

Future<void> mount(
  WidgetTester tester,
  List<BillingNoticeAction> chosen,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(960, 540);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      builder: (context, child) => TvInputScope(enabled: true, child: child!),
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            key: const ValueKey('open-test-notice'),
            child: const Text('Open test notice'),
            onPressed: () => showDialog<BillingNoticeAction>(
              context: context,
              builder: (dialogContext) => BillingNoticeDialog(
                candidate: candidate,
                autofocusLater: true,
                onChoose: (action) {
                  chosen.add(action);
                  Navigator.of(dialogContext).pop(action);
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final pair in <String, BillingNoticeAction>{
    'later': BillingNoticeAction.later,
    'view': BillingNoticeAction.viewBill,
    'pay': BillingNoticeAction.pay,
    'close': BillingNoticeAction.close,
  }.entries) {
    testWidgets(
      'real billing dialog ${pair.key} receives Select exactly once',
      (tester) async {
        final chosen = <BillingNoticeAction>[];
        await mount(tester, chosen);
        await tester.tap(find.byKey(const ValueKey('open-test-notice')));
        await tester.pumpAndSettle();
        final button = find.byKey(ValueKey('billing-notice-${pair.key}'));
        final label = find
            .descendant(of: button, matching: find.byType(Text))
            .first;
        Focus.of(tester.element(label)).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(chosen, [pair.value]);
        expect(find.byType(BillingNoticeDialog), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets('billing dialog can repeatedly open navigate and dismiss', (
    tester,
  ) async {
    final chosen = <BillingNoticeAction>[];
    await mount(tester, chosen);
    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byKey(const ValueKey('open-test-notice')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final close = find.byKey(const ValueKey('billing-notice-later'));
      final label = find
          .descendant(of: close, matching: find.byType(Text))
          .first;
      Focus.of(tester.element(label)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(chosen.length, i + 1);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('focused filled and text actions have white non-accent borders', (
    tester,
  ) async {
    final chosen = <BillingNoticeAction>[];
    await mount(tester, chosen);
    await tester.tap(find.byKey(const ValueKey('open-test-notice')));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(BillingNoticeDialog));
    final theme = Theme.of(context);
    for (final style in [
      theme.filledButtonTheme.style!,
      theme.textButtonTheme.style!,
      theme.outlinedButtonTheme.style!,
      theme.iconButtonTheme.style!,
    ]) {
      final side = style.side!.resolve({WidgetState.focused})!;
      expect(side.color, Colors.white);
      expect(side.width, 4);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
