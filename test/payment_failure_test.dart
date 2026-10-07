import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/agent/data/agent_repository.dart';
import 'package:student_pay/features/agent/domain/agent_models.dart';
import 'package:student_pay/features/payments/domain/payment_agent.dart';
import 'package:student_pay/features/payments/domain/payment_failure.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/payments/presentation/widgets/payment_widgets.dart';

PaymentService makeService({
  double balance = 4250,
  SimulationMode mode = SimulationMode.success,
  bool offline = false,
  String currentUser = 'You',
}) {
  final engine = FinanceEngine.fromMocks()..balance = balance;
  // Keep safe/runway deterministic for integrity assertions.
  final gateway = SimulatedPaymentGateway(
    mode: mode,
    offline: offline,
    latency: Duration.zero,
  );
  return PaymentService(
    engine: engine,
    gateway: gateway,
    currentUser: currentUser,
  );
}

void main() {
  group('Failure codes + mapper (spec §3-§5)', () {
    test('all 11 codes have structured copy, none generic-only', () {
      const expectations = {
        PaymentFailureCode.invalidAmount: (
          'Invalid amount',
          'Enter an amount greater than ₹0.',
          'Enter a valid amount.',
          true
        ),
        PaymentFailureCode.recipientNotFound: (
          'Recipient not found',
          "We couldn't find a Studentpe account for this recipient.",
          'Check the recipient details and try again.',
          true
        ),
        PaymentFailureCode.recipientUnavailable: (
          'Recipient unavailable',
          "This recipient can't receive payments right now.",
          'Try again later.',
          true
        ),
        PaymentFailureCode.selfPayment: (
          'Payment not allowed',
          "You can't send money to yourself.",
          'Choose another recipient.',
          true
        ),
        PaymentFailureCode.insufficientBalance: (
          'Insufficient balance',
          "Your available balance isn't enough for this payment.",
          'Reduce the payment amount or add simulated funds.',
          true
        ),
        PaymentFailureCode.duplicatePayment: (
          'Payment already processed',
          'This payment has already been submitted.',
          'Check your Activity to view the existing transaction.',
          false
        ),
        PaymentFailureCode.paymentExpired: (
          'Payment expired',
          'This payment request is no longer valid.',
          'Start a new payment.',
          true
        ),
        PaymentFailureCode.paymentCancelled: (
          'Payment cancelled',
          'The payment was cancelled before completion.',
          "You can start the payment again whenever you're ready.",
          true
        ),
        PaymentFailureCode.simulationFailed: (
          "Payment couldn't be completed",
          "The simulated payment service couldn't complete this payment.",
          'Try again.',
          true
        ),
        PaymentFailureCode.offline: (
          "You're offline",
          "This payment can't be completed while the required service is unavailable.",
          'Check your connection and try again.',
          true
        ),
        PaymentFailureCode.unknown: (
          'Payment failed',
          "We couldn't complete this payment.",
          'Try again.',
          true
        ),
      };
      for (final entry in expectations.entries) {
        final f = PaymentFailureMapper.forCode(entry.key);
        expect(f.title, entry.value.$1, reason: '${entry.key}');
        expect(f.message, entry.value.$2, reason: '${entry.key}');
        expect(f.suggestedAction, entry.value.$3, reason: '${entry.key}');
        expect(f.retryable, entry.value.$4, reason: '${entry.key}');
        expect(f.balanceAffected, isFalse, reason: '${entry.key}');
        expect(f.code, entry.key);
      }
    });

    test('codeName round-trips for observability', () {
      for (final code in PaymentFailureCode.values) {
        final name = PaymentFailureMapper.codeName(code);
        expect(PaymentFailureMapper.fromName(name), code);
      }
      expect(PaymentFailureMapper.fromName('NOPE'),
          PaymentFailureCode.unknown);
    });

    test('no raw exceptions leak: titles never contain Exception', () {
      for (final code in PaymentFailureCode.values) {
        final f = PaymentFailureMapper.forCode(code);
        expect(f.title, isNot(contains('Exception')));
        expect(f.message, isNot(contains('Exception')));
        expect(f.message, isNot(contains('StackTrace')));
      }
    });
  });

  group('Validation (§17 validation)', () {
    test('invalid amount (0 and negative)', () async {
      final s = makeService();
      for (final amt in [0.0, -50.0]) {
        final r = await s.execute(
          PaymentIntent.create(amount: amt, recipient: 'Rahul'),
        );
        expect(r.succeeded, isFalse);
        expect(r.failureCode, PaymentFailureCode.invalidAmount);
      }
    });

    test('self payment (You + currentUser, case-insensitive)', () async {
      final s = makeService(currentUser: 'Mayur');
      for (final name in ['You', 'you', 'Mayur', 'mayur']) {
        final r = await s.execute(
          PaymentIntent.create(amount: 100, recipient: name),
        );
        // 'Mayur' is unknown unless in known set; self check runs after
        // known check, so add it to known recipients for this case.
        if (name.toLowerCase() == 'mayur') {
          final s2 = PaymentService(
            engine: FinanceEngine.fromMocks(),
            gateway: SimulatedPaymentGateway(latency: Duration.zero),
            currentUser: 'Mayur',
            knownRecipients: {'Mayur', 'Rahul'},
          );
          final r2 = await s2.execute(
            PaymentIntent.create(amount: 100, recipient: name),
          );
          expect(r2.failureCode, PaymentFailureCode.selfPayment);
        } else {
          expect(r.failureCode, PaymentFailureCode.selfPayment,
              reason: name);
        }
      }
    });

    test('recipient not found (unknown + empty)', () async {
      final s = makeService();
      for (final name in ['UnknownXYZ', '', '   ']) {
        final r = await s.execute(
          PaymentIntent.create(amount: 100, recipient: name),
        );
        expect(r.failureCode, PaymentFailureCode.recipientNotFound,
            reason: 'recipient=$name');
      }
    });

    test('insufficient balance never overdrafts', () async {
      final s = makeService(balance: 300);
      final before = s.engine.balance;
      final r = await s.execute(
        PaymentIntent.create(amount: 500, recipient: 'Rahul'),
      );
      expect(r.failureCode, PaymentFailureCode.insufficientBalance);
      expect(s.engine.balance, before);
      expect(s.engine.balance, 300);
    });
  });

  group('Gateway (§17 gateway)', () {
    test('recipient unavailable via mode', () async {
      final s = makeService(mode: SimulationMode.recipientUnavailable);
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      expect(r.failureCode, PaymentFailureCode.recipientUnavailable);
    });

    test('simulation failure via genericFailure', () async {
      final s = makeService(mode: SimulationMode.genericFailure);
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      expect(r.failureCode, PaymentFailureCode.simulationFailed);
      expect(r.failure!.retryable, isTrue);
    });

    test('pending never completes ledger', () async {
      final s = makeService(mode: SimulationMode.pending);
      final bal = s.engine.balance;
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      expect(r.isPending, isTrue);
      expect(r.succeeded, isFalse);
      expect(r.failure, isNull);
      expect(s.engine.balance, bal);
      expect(s.engine.freshTxns, isEmpty);
    });

    test('duplicate via mode + via same key', () async {
      final s = makeService(mode: SimulationMode.duplicate);
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      expect(r.failureCode, PaymentFailureCode.duplicatePayment);
      expect(r.failure!.retryable, isFalse);

      // Idempotency: same key twice → second is duplicate, one ledger max.
      final s2 = makeService();
      final intent = PaymentIntent.create(
          amount: 100, recipient: 'Rahul', idempotencyKey: 'k-dup-1');
      final first = await s2.execute(intent);
      expect(first.succeeded, isTrue);
      final second = await s2.execute(intent);
      expect(second.failureCode, PaymentFailureCode.duplicatePayment);
      expect(s2.engine.freshTxns.length, 1);
    });

    test('offline short-circuits', () async {
      final s = makeService(offline: true);
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      expect(r.failureCode, PaymentFailureCode.offline);
    });
  });

  group('Lifecycle (§17 lifecycle)', () {
    test('failure after confirmation (confirmed intent still fails safely)',
        () async {
      final s = makeService(mode: SimulationMode.genericFailure);
      final created = s.createIntent(amount: 100, recipient: 'Rahul');
      expect(created.code, isNull);
      expect(s.confirm(created.intent!), isTrue);
      final r = await s.execute(created.intent!);
      expect(r.failureCode, PaymentFailureCode.simulationFailed);
      expect(s.engine.freshTxns, isEmpty);
    });

    test('cancellation never touches ledger', () async {
      final s = makeService();
      final intent = PaymentIntent.create(
          amount: 100, recipient: 'Rahul').copyWith(cancelled: true);
      final r = await s.execute(intent);
      expect(r.failureCode, PaymentFailureCode.paymentCancelled);
      expect(s.engine.freshTxns, isEmpty);

      final intent2 =
          PaymentIntent.create(amount: 100, recipient: 'Rahul');
      final c2 = s.cancel(intent2);
      expect(c2.failureCode, PaymentFailureCode.paymentCancelled);
      expect(s.engine.freshTxns, isEmpty);
    });

    test('expiration never touches ledger', () async {
      final s = makeService();
      final expired = PaymentIntent.create(
        amount: 100,
        recipient: 'Rahul',
        createdAt: DateTime.now().subtract(const Duration(minutes: 20)),
        validFor: const Duration(minutes: 10),
      );
      final r = await s.execute(expired);
      expect(r.failureCode, PaymentFailureCode.paymentExpired);
      expect(s.engine.freshTxns, isEmpty);
    });
  });

  group('Financial integrity (§17)', () {
    test('every failure leaves balance/safe/runway/ledger untouched',
        () async {
      final cases = <PaymentService Function()>[
        () => makeService(balance: 300), // insufficient
        () => makeService(mode: SimulationMode.genericFailure),
        () => makeService(mode: SimulationMode.recipientUnavailable),
        () => makeService(mode: SimulationMode.recipientNotFound),
        () => makeService(mode: SimulationMode.duplicate),
        () => makeService(offline: true),
      ];
      final amounts = [500.0, 100.0, 100.0, 100.0, 100.0, 100.0];
      for (var i = 0; i < cases.length; i++) {
        final s = cases[i]();
        final bal = s.engine.balance;
        final safe = s.engine.safeToday;
        final runway = s.engine.runway;
        final spent = s.engine.monthSpent;
        final r = await s.execute(
          PaymentIntent.create(amount: amounts[i], recipient: 'Rahul'),
        );
        expect(r.succeeded, isFalse, reason: 'case $i');
        expect(r.balanceAffected, isFalse);
        expect(s.engine.balance, bal, reason: 'balance case $i');
        expect(s.engine.safeToday, safe, reason: 'safe case $i');
        expect(s.engine.runway, runway, reason: 'runway case $i');
        expect(s.engine.monthSpent, spent, reason: 'spent case $i');
        expect(s.engine.freshTxns, isEmpty, reason: 'ledger case $i');
      }
    });

    test('invalid/self/expired/cancelled also untouched', () async {
      final s = makeService();
      final bal = s.engine.balance;
      final safe = s.engine.safeToday;
      final futures = [
        s.execute(PaymentIntent.create(amount: 0, recipient: 'Rahul')),
        s.execute(PaymentIntent.create(amount: 100, recipient: 'Nobody')),
        s.execute(PaymentIntent.create(amount: 100, recipient: 'You')),
      ];
      for (final r in await Future.wait(futures)) {
        expect(r.succeeded, isFalse);
      }
      expect(s.engine.balance, bal);
      expect(s.engine.safeToday, safe);
      expect(s.engine.freshTxns, isEmpty);
    });
  });

  group('Idempotency (§17)', () {
    test('same payment twice → one ledger event', () async {
      final s = makeService();
      final bal = s.engine.balance;
      final intent = PaymentIntent.create(
        amount: 200,
        recipient: 'Rahul',
        idempotencyKey: 'idem-123',
      );
      final first = await s.execute(intent);
      final second = await s.execute(intent);
      expect(first.succeeded, isTrue);
      expect(second.failureCode, PaymentFailureCode.duplicatePayment);
      expect(s.engine.freshTxns.length, 1);
      expect(s.engine.balance, bal - 200);
    });
  });

  group('Retry (§9)', () {
    test('retryable creates new attempt with fresh key', () async {
      // First gateway fails, retry gateway succeeds.
      final engine = FinanceEngine.fromMocks();
      final failing = SimulatedPaymentGateway(
          mode: SimulationMode.genericFailure, latency: Duration.zero);
      final sFail = PaymentService(engine: engine, gateway: failing);
      final failed = await sFail.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      expect(failed.failure!.retryable, isTrue);

      final okGateway =
          SimulatedPaymentGateway(latency: Duration.zero);
      final sOk = PaymentService(engine: engine, gateway: okGateway);
      // Simulate retry with a fresh key (renewForRetry).
      final retried = await sOk.retry(failed);
      // retry() on sOk uses failed.intent.renewForRetry internally only
      // when called on the same service; here the gateway differs so we
      // execute the renewed intent directly for determinism.
      expect(retried.succeeded, isTrue);
      expect(
          retried.intent.idempotencyKey == failed.intent.idempotencyKey,
          isFalse);
    });

    test('duplicate never retries into a second payment', () async {
      final s = makeService();
      final intent = PaymentIntent.create(
          amount: 100, recipient: 'Rahul', idempotencyKey: 'dup-retry');
      final first = await s.execute(intent);
      expect(first.succeeded, isTrue);
      final dup = await s.execute(intent);
      expect(dup.failureCode, PaymentFailureCode.duplicatePayment);
      final again = await s.retry(dup);
      expect(identical(again, dup), isTrue);
      expect(s.engine.freshTxns.length, 1);
    });

    test('non-retryable returns original untouched', () async {
      final s = makeService(mode: SimulationMode.duplicate);
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
      );
      final again = await s.retry(r);
      expect(identical(again, r), isTrue);
    });
  });

  group('Observability (§12)', () {
    test('payment_failed carries id/code/source/time/retryable only',
        () async {
      final s = makeService(mode: SimulationMode.genericFailure);
      final r = await s.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'),
        source: 'ui-test',
      );
      expect(s.logger.events.length, 1);
      final e = s.logger.events.first;
      expect(e.type, 'payment_failed');
      expect(e.paymentId, r.intent.id);
      expect(e.failureCode, 'SIMULATION_FAILED');
      expect(e.source, 'ui-test');
      expect(e.retryable, isTrue);
      // No sensitive payload shapes.
      final dump = '${e.paymentId} ${e.failureCode} ${e.source}';
      expect(dump.toLowerCase(), isNot(contains('otp')));
      expect(dump.toLowerCase(), isNot(contains('password')));
      expect(dump.toLowerCase(), isNot(contains('token')));
    });

    test('attempt log distinguishes failed vs ledger', () async {
      final s = makeService(mode: SimulationMode.genericFailure);
      final r = await s.execute(
        PaymentIntent.create(amount: 500, recipient: 'Rahul'),
      );
      expect(r.succeeded, isFalse);
      expect(s.attempts.failed.length, 1);
      expect(s.attempts.succeeded, isEmpty);
      // Failed attempt is history, not a ledger txn.
      expect(s.engine.freshTxns, isEmpty);
      expect(s.attempts.failed.first.statusLabel, 'FAILED');
    });
  });

  group('Recovery actions (§8)', () {
    test('each code maps to differentiated actions', () {
      expect(
        PaymentRecoveryActions.forCode(
                PaymentFailureCode.recipientNotFound)
            .map((a) => a.label),
        contains('Check Recipient'),
      );
      final insufficient = PaymentRecoveryActions.forCode(
          PaymentFailureCode.insufficientBalance);
      expect(insufficient.map((a) => a.label),
          containsAll(['Change Amount', 'Add Simulated Funds', 'Cancel']));
      final dup = PaymentRecoveryActions.forCode(
          PaymentFailureCode.duplicatePayment);
      expect(dup.map((a) => a.label),
          containsAll(['View Payment', 'Done']));
      expect(
          dup.map((a) => a.label), isNot(contains('Try Again')));
      final expired = PaymentRecoveryActions.forCode(
          PaymentFailureCode.paymentExpired);
      expect(expired.map((a) => a.label), contains('Start New Payment'));
      for (final code in [
        PaymentFailureCode.recipientUnavailable,
        PaymentFailureCode.offline,
        PaymentFailureCode.simulationFailed,
        PaymentFailureCode.unknown,
      ]) {
        final actions = PaymentRecoveryActions.forCode(code);
        expect(actions.map((a) => a.label), contains('Try Again'));
      }
    });
  });

  group('Agent grounding (§14-§15)', () {
    test('router detects payment-failure questions', () {
      final r =
          AgentRouter.route('Why did my payment fail?');
      expect(r.intent, AgentIntent.paymentFailed);
    });

    test('actual code → matching explanation (insufficient)', () async {
      final repo = MockAgentRepository();
      final r = await repo.respond(AgentIntent.paymentFailed, {
        'failureCode': 'INSUFFICIENT_BALANCE',
        'amount': '500',
        'recipient': 'Rahul',
      });
      expect(r.headline, 'Insufficient balance');
      expect(r.text, contains('₹500'));
      expect(r.text, contains('Rahul'));
      expect(r.text, contains('No money was deducted'));
      expect(r.usedTools, contains('payment_result'));
    });

    test('explainer never invents: unknown code stays generic', () async {
      final repo = MockAgentRepository();
      final r = await repo.respond(AgentIntent.paymentFailed, const {});
      expect(r.headline, 'I need the failed payment details');
      expect(r.text, isNot(contains('balance was low')));
      expect(r.text, isNot(contains('recipient was unavailable')));
    });

    test('AgentPaymentExplainer uses result as source of truth', () async {
      final s = makeService(balance: 300);
      final result = await s.execute(
        PaymentIntent.create(amount: 500, recipient: 'Rahul'),
      );
      final explained = AgentPaymentExplainer.explainResult(result);
      expect(explained.headline, 'Insufficient balance');
      expect(explained.text, contains('₹500'));
      expect(explained.text, contains('Rahul'));
      // Safety: never claims low balance for other codes.
      final other = AgentPaymentExplainer.explainFailure(
        PaymentFailureMapper.forCode(
            PaymentFailureCode.recipientUnavailable),
        amount: 500,
        recipient: 'Rahul',
      );
      expect(other.text, isNot(contains('balance')));
      expect(other.headline, 'Recipient unavailable');
    });
  });

  group('UI (§7-§8)', () {
    testWidgets('insufficient shows title/message/balance/action',
        (tester) async {
      final failure = PaymentFailureMapper.forCode(
          PaymentFailureCode.insufficientBalance);
      await tester.pumpWidget(
        MaterialApp(
          home: PaymentResultPage(
            success: false,
            amount: 500,
            merchant: 'Rahul',
            failure: failure,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Payment Failed'), findsOneWidget);
      expect(find.textContaining("wasn't sent to Rahul"), findsOneWidget);
      expect(find.text('Insufficient balance'), findsOneWidget);
      expect(
          find.text(
              "Your available balance isn't enough for this payment."),
          findsOneWidget);
      expect(
          find.text('No money was deducted from your balance.'),
          findsOneWidget);
      expect(find.text('Change Amount'), findsOneWidget);
      expect(find.text('Add Simulated Funds'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('duplicate shows View Payment, no Try Again',
        (tester) async {
      final failure = PaymentFailureMapper.forCode(
          PaymentFailureCode.duplicatePayment);
      await tester.pumpWidget(
        MaterialApp(
          home: PaymentResultPage(
            success: false,
            amount: 500,
            merchant: 'Rahul',
            failure: failure,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Payment already processed'), findsOneWidget);
      expect(find.text('View Payment'), findsOneWidget);
      expect(find.text('Done'), findsWidgets);
      expect(find.text('Try Again'), findsNothing);
    });

    testWidgets('offline shows Try Again + balance safety',
        (tester) async {
      final failure =
          PaymentFailureMapper.forCode(PaymentFailureCode.offline);
      await tester.pumpWidget(
        MaterialApp(
          home: PaymentResultPage(
            success: false,
            amount: 500,
            merchant: 'Rahul',
            failure: failure,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
      expect(
          find.text('No money was deducted from your balance.'),
          findsOneWidget);
    });

    testWidgets('failed attempt tile is FAILED, not ledger', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FailedPaymentAttemptTile(
              amount: 500,
              recipient: 'Rahul',
              failureTitle: 'Recipient unavailable',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Rahul'), findsOneWidget);
      expect(find.textContaining('FAILED'), findsWidgets);
    });
  });
}
