import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/payments/presentation/pages/add_money_page.dart';
import 'package:student_pay/features/payments/presentation/pages/payment_detail_page.dart';
import 'package:student_pay/features/payments/presentation/pages/request_money_page.dart';
import 'package:student_pay/features/payments/presentation/pages/scan_page.dart';
import 'package:student_pay/features/payments/presentation/pages/send_money_page.dart';

/// Pumps [child] with a live engine the test can assert against.
Widget scoped(Widget child, FinanceEngine engine) => MaterialApp(
      home: FinanceScope(engine: engine, child: child),
    );

void main() {
  group('Send money flow', () {
    testWidgets(
        'Pay → Send → Rahul → Preview → Confirm → Success updates engine',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const SendMoneyPage(), engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Rahul'));
      await tester.pumpAndSettle();
      expect(find.text('To Rahul'), findsOneWidget);

      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm & send'), findsOneWidget);

      await tester.tap(find.text('Confirm & send'));
      await tester.pump(); // processing view
      expect(find.text('Processing payment...'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));

      expect(find.text('Payment successful ✓'), findsOneWidget);
      expect(find.textContaining('SIMULATED PAYMENT'), findsWidgets);
      expect(find.text('View receipt'), findsOneWidget);
      expect(engine.balance, 4250 - 200);
      expect(engine.safeToday, 233 - 200);
      expect(engine.freshTxns.length, 1);
    });

    testWidgets('View Activity opens from success', (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const SendMoneyPage(), engine));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rahul'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & send'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tester.tap(find.text('View Activity'));
      await tester.pumpAndSettle();
      expect(find.text('Activity'), findsWidgets);
    });
  });

  group('QR payment flow', () {
    testWidgets('Scan → manual handle resolves to Studentpe flow',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const ScanPage(), engine));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'rahul@studentpe');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Same common payment flow, sourced from QR.
      expect(find.text('Rahul'), findsWidgets);
      expect(find.text('Continue'), findsOneWidget);
    });

    testWidgets('unknown handle shows typed error, no navigation',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const ScanPage(), engine));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'stranger99');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.textContaining("couldn't find"), findsOneWidget);
      expect(find.text('Scan & Pay'), findsOneWidget);
    });

    testWidgets(
        'denied permission retry transitions to camera stage (not stuck loading)',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const ScanPage(), engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Simulate denied permission'));
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsOneWidget);

      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.text('Starting camera...'), findsNothing);
      expect(find.text('Enter manually instead'), findsOneWidget);
    });

    testWidgets('simulated scanner resolves demo QR to Canteen flow',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const ScanPage(), engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Use simulated scanner instead'));
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.pumpAndSettle();

      final simBtn = find.text('Simulate successful scan');
      await tester.ensureVisible(simBtn);
      await tester.tap(simBtn);
      await tester.pumpAndSettle();

      expect(find.text('Canteen'), findsWidgets);
      expect(find.text('Continue'), findsOneWidget);
    });
  });

  group('Add money flow', () {
    testWidgets('Add → Confirm → success credits balance once',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(const AddMoneyPage(), engine));
      await tester.pumpAndSettle();
      expect(find.textContaining('SIMULATED PAYMENT'), findsOneWidget);

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.text('Money added ✓'), findsOneWidget);
      expect(engine.balance, 5250);
      expect(engine.freshTxns.length, 1);
    });
  });

  group('Request money flow', () {
    testWidgets('Request → sent, balance untouched', (tester) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(
          scoped(const RequestMoneyPage(), engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Rahul').first);
      await tester.pump();
      await tester.tap(find.text('Send request'));
      await tester.pumpAndSettle(const Duration(seconds: 5));

      expect(find.text('Request sent ✓'), findsOneWidget);
      expect(find.textContaining('Request ID'), findsOneWidget);
      expect(engine.balance, 4250);
      expect(engine.freshTxns, isEmpty);
    });
  });

  group('Failed payment flow', () {
    testWidgets('gateway failure → typed screen, ledger untouched',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      final failing = PaymentService(
          engine: engine,
          gateway:
              SimulatedPaymentGateway(mode: SimulationMode.genericFailure));
      await tester.pumpWidget(scoped(
          PaymentDetailPage(
              merchant: 'Rahul',
              suggestedAmount: 100,
              service: failing),
          engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue payment'));
      await tester.pumpAndSettle(const Duration(seconds: 5));

      expect(find.text("Payment couldn't be completed"),
          findsOneWidget);
      expect(engine.balance, 4250);
      expect(engine.freshTxns, isEmpty);
    });

    testWidgets('pending shows pending state, no transaction',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      final pendingSvc = PaymentService(
          engine: engine,
          gateway: SimulatedPaymentGateway(mode: SimulationMode.pending));
      await tester.pumpWidget(scoped(
          PaymentDetailPage(
              merchant: 'Rahul',
              suggestedAmount: 100,
              service: pendingSvc),
          engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue payment'));
      // Gateway latency elapses; the pending screen itself spins forever,
      // so settle manually instead of pumpAndSettle.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('Payment pending'), findsOneWidget);
      expect(engine.freshTxns, isEmpty);
      expect(engine.balance, 4250);
    });
  });

  group('Duplicate submission', () {
    testWidgets('confirm-while-processing cannot double-submit', (
      tester,
    ) async {
      final engine = FinanceEngine.fromMocks();
      await tester.pumpWidget(scoped(
          PaymentDetailPage(merchant: 'Rahul', suggestedAmount: 100),
          engine));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue payment'));
      // Processing replaces the form immediately: the confirm control is
      // gone, so a second tap is impossible while the charge is in flight.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Processing payment...'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.text('Continue payment'), findsNothing);
      expect(engine.freshTxns.length, 1);
    });
  });
}
