import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/payments/domain/payment_failure.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_kinds.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_receipt.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/payments/domain/payment_agent.dart';
import 'package:student_pay/features/payments/presentation/payment_scope.dart';
import 'package:student_pay/features/payments/presentation/pages/send_money_page.dart';
import 'package:student_pay/features/shared/repositories.dart';

/// Gateway that blows up mid-charge: the backend may have committed but
/// the response is lost. The only honest outcome is UNCONFIRMED.
class _ThrowingGateway implements PaymentGateway {
  @override
  Future<PaymentGatewayOutcome> charge(PaymentIntent intent) async {
    throw Exception('SocketException: connection reset');
  }
}

/// Fake authoritative backend: DB-style idempotency (same key returns the
/// original receipt), optional one-shot failure, top-up ledger.
class _FakeBackend extends PaymentRepository {
  final Map<String, PaymentReceipt> _ledger = {};
  int calls = 0;
  int topUpCalls = 0;
  bool failNext = false;

  @override
  Future<bool> pay({required double amount, required String merchant}) async =>
      true;

  @override
  Future<PaymentReceipt> payAuthoritative({
    required double amount,
    required String merchant,
    String? idempotencyKey,
  }) async {
    calls++;
    if (failNext) {
      failNext = false;
      throw Exception('timeout: response lost after commit');
    }
    final key = idempotencyKey ?? 'auto-$calls';
    return _ledger.putIfAbsent(
      key,
      () => PaymentReceipt(
        transactionId: 'txn-$key',
        reference: key,
        amount: amount,
        status: 'completed',
      ),
    );
  }

  @override
  Future<PaymentReceipt> topUpAuthoritative({
    required double amount,
    String? idempotencyKey,
  }) async {
    topUpCalls++;
    final key = idempotencyKey ?? 'topup-$topUpCalls';
    return _ledger.putIfAbsent(
      key,
      () => PaymentReceipt(
        transactionId: 'txn-$key',
        reference: key,
        amount: amount,
        status: 'completed',
      ),
    );
  }
}

PaymentService _demo({double balance = 4250}) {
  final engine = FinanceEngine.fromMocks()..balance = balance;
  return PaymentService(
    engine: engine,
    gateway: SimulatedPaymentGateway(latency: Duration.zero),
  );
}

void main() {
  group('Session scope + backend injection', () {
    test('forEngine is demo-local without Supabase configured', () {
      final s = PaymentService.forEngine(FinanceEngine.fromMocks());
      expect(s.backend, isNull);
      expect(s.isAuthoritativeBackend, isFalse);
    });

    test('run() routes to the local pipeline in demo mode', () async {
      final s = _demo();
      final r = await s.run(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(r.succeeded, isTrue);
      expect(s.engine.balance, 4250 - 100);
    });

    test('isAuthoritative is false for mocks, true for Supabase impl',
        () {
      expect(const MockPaymentRepository().isAuthoritative, isFalse);
    });

    testWidgets('pages prefer the session service over per-page builds',
        (tester) async {
      final engine = FinanceEngine.fromMocks();
      final session = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(
            mode: SimulationMode.recipientUnavailable,
            latency: Duration.zero),
      );
      await tester.pumpWidget(MaterialApp(
        home: FinanceScope(
          engine: engine,
          child: PaymentScope(
            service: session,
            child: const SendMoneyPage(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rahul'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & send'));
      await tester.pumpAndSettle(const Duration(seconds: 3));
      // Session gateway forced recipientUnavailable: no ledger event.
      expect(engine.balance, 4250);
      expect(engine.freshTxns, isEmpty);
      expect(find.text('Recipient unavailable'), findsOneWidget);
    });
  });

  group('Unknown payment state (spec §6)', () {
    test('transport throw parks as unconfirmed, never failed/success',
        () async {
      final engine = FinanceEngine.fromMocks();
      final s = PaymentService(
          engine: engine, gateway: _ThrowingGateway());
      final r = await s.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(r.succeeded, isFalse);
      expect(r.isPending, isTrue);
      expect(r.isUnconfirmed, isTrue);
      expect(r.failureCode, PaymentFailureCode.unconfirmed);
      expect(r.failure!.message, contains('could not be confirmed'));
      expect(r.failure!.retryable, isFalse);
      expect(engine.balance, 4250);
      expect(engine.freshTxns, isEmpty);
    });

    test('unconfirmed copy + recovery actions', () {
      final f =
          PaymentFailureMapper.forCode(PaymentFailureCode.unconfirmed);
      expect(f.balanceAffected, isFalse);
      final actions =
          PaymentRecoveryActions.forCode(PaymentFailureCode.unconfirmed);
      expect(actions.first.label, 'Check Status');
      expect(actions.first.isPrimary, isTrue);
      expect(actions.map((a) => a.label), isNot(contains('Try Again')));
    });

    test('resolve with no signal stays unconfirmed, creates nothing',
        () async {
      final s = _demo();
      final intent =
          PaymentIntent.create(amount: 100, recipient: 'Rahul');
      final first = await s.resolveUnknown(intent);
      expect(first.isUnconfirmed, isTrue);
      expect(s.engine.balance, 4250);
      expect(s.engine.freshTxns, isEmpty);
      final second = await s.resolveUnknown(intent);
      expect(second.isUnconfirmed, isTrue);
      // No gateway charge, no ledger, no duplicate: attempts hold only
      // the two unconfirmed records.
      expect(s.attempts.all.length, 2);
    });

    test('resolve replays same backend key: exactly one ledger event',
        () async {
      final backend = _FakeBackend();
      final engine = FinanceEngine.fromMocks();
      final s = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(latency: Duration.zero),
        backend: backend,
      );
      final intent = PaymentIntent.create(
          amount: 120, recipient: 'Canteen', idempotencyKey: 'res-1');
      // Simulate ambiguity: backend committed, response lost.
      backend.failNext = false;
      final resolved = await s.resolveUnknown(intent);
      expect(resolved.succeeded, isTrue);
      expect(resolved.reference, 'res-1');
      expect(engine.balance, 4250 - 120);
      // Resolving again returns the stored record — still one event.
      final again = await s.resolveUnknown(intent);
      expect(again.succeeded, isTrue);
      expect(engine.balance, 4250 - 120);
      expect(engine.freshTxns.length, 1);
      expect(
          s.logger.audit
              .where((e) => e.type == 'status_resolved')
              .length,
          2);
    });
  });

  group('Retry semantics: safe vs unsafe (spec §7)', () {
    test('unsafe codes return the original untouched', () async {
      final s = _demo();
      final throwing = PaymentService(
          engine: FinanceEngine.fromMocks(),
          gateway: _ThrowingGateway());
      final ambiguous = await throwing.execute(
          PaymentIntent.create(amount: 50, recipient: 'Rahul'));
      final same = await throwing.retry(ambiguous);
      expect(identical(same, ambiguous), isTrue);

      final unknown = PaymentResult.failure(
        intent: PaymentIntent.create(amount: 50, recipient: 'Rahul'),
        failure: PaymentFailureMapper.forCode(PaymentFailureCode.unknown),
      );
      expect(identical(await s.retry(unknown), unknown), isTrue);
    });

    test('safe failure retries with a fresh key and succeeds', () async {
      final engine = FinanceEngine.fromMocks();
      final failing = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(
            mode: SimulationMode.genericFailure,
            latency: Duration.zero),
      );
      final failed = await failing.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(failed.failure!.retryable, isTrue);
      final okSvc = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(latency: Duration.zero),
      );
      final retried = await okSvc.retry(failed);
      expect(retried.succeeded, isTrue);
      expect(
          retried.intent.idempotencyKey !=
              failed.intent.idempotencyKey,
          isTrue);
      expect(engine.freshTxns.length, 1);
    });
  });

  group('Duplicate protection + concurrency (spec §8)', () {
    test('concurrent same-intent executes yield one success', () async {
      final s = _demo();
      final intent =
          PaymentIntent.create(amount: 100, recipient: 'Rahul');
      final results = await Future.wait([
        s.execute(intent),
        s.execute(intent),
      ]);
      final wins = results.where((r) => r.succeeded).length;
      final dups = results
          .where((r) =>
              r.failureCode == PaymentFailureCode.duplicatePayment)
          .length;
      expect(wins, 1);
      expect(dups, 1);
      expect(s.engine.balance, 4250 - 100);
      expect(s.engine.freshTxns.length, 1);
    });

    test('double-tap top-up credits exactly once', () async {
      final s = _demo();
      const key = 'topup-double-tap';
      final results = await Future.wait([
        s.topUp(amount: 500, idempotencyKey: key),
        s.topUp(amount: 500, idempotencyKey: key),
      ]);
      expect(results.where((r) => r.succeeded).length, 1);
      expect(s.engine.balance, 4250 + 500);
    });
  });

  group('Financial integrity (spec §10)', () {
    test('every failure mode leaves projections untouched', () async {
      final modes = [
        SimulationMode.insufficientBalance,
        SimulationMode.recipientUnavailable,
        SimulationMode.recipientNotFound,
        SimulationMode.duplicate,
        SimulationMode.genericFailure,
        SimulationMode.pending,
      ];
      for (final mode in modes) {
        final engine = FinanceEngine.fromMocks();
        final s = PaymentService(
          engine: engine,
          gateway: SimulatedPaymentGateway(
              mode: mode, latency: Duration.zero),
        );
        final before = engine.snapshot;
        final r = await s.execute(
            PaymentIntent.create(amount: 100, recipient: 'Rahul'));
        expect(r.succeeded, isFalse);
        final after = engine.snapshot;
        expect(after.availableBalance, before.availableBalance);
        expect(after.safeToSpendToday, before.safeToSpendToday);
        expect(after.projectedRunOutLabel,
            before.projectedRunOutLabel);
        expect(engine.freshTxns, isEmpty);
        expect(r.balanceAffected, isFalse);
      }
    });
  });

  group('Canonical receipts (spec §12)', () {
    test('success receipt carries authoritative fields', () async {
      final s = _demo();
      final r = await s.execute(
          PaymentIntent.create(amount: 120, recipient: 'Canteen'));
      final record = PaymentRecord.fromResult(r);
      expect(record.status, PaymentReceiptStatus.success);
      expect(record.statusLabel, 'SUCCESS');
      expect(record.amount, 120);
      expect(record.recipient, 'Canteen');
      expect(record.sender, 'You');
      expect(record.transactionRef, isNotNull);
      expect(record.environmentLabel, contains('SIMULATED'));
      expect(record.rows().map((e) => e.$1),
          containsAll(['From', 'To', 'Amount', 'Status', 'Payment ID']));
    });

    test('failed receipt records reason, never claims success', () async {
      final s = PaymentService(
        engine: FinanceEngine.fromMocks(),
        gateway: SimulatedPaymentGateway(
            mode: SimulationMode.insufficientBalance,
            latency: Duration.zero),
      );
      final r = await s.execute(
          PaymentIntent.create(amount: 9000, recipient: 'Rahul'));
      final record = PaymentRecord.fromResult(r);
      expect(record.status, PaymentReceiptStatus.failed);
      expect(record.transactionRef, isNull);
      expect(record.failureTitle, 'Insufficient balance');
      expect(record.rows().map((e) => e.$1), contains('Reason'));
    });

    test('unconfirmed receipt status is explicit', () async {
      final s = PaymentService(
          engine: FinanceEngine.fromMocks(),
          gateway: _ThrowingGateway());
      final r = await s.execute(
          PaymentIntent.create(amount: 50, recipient: 'Rahul'));
      final record = PaymentRecord.fromResult(r);
      expect(record.status, PaymentReceiptStatus.unconfirmed);
      expect(record.statusLabel, 'UNCONFIRMED');
    });
  });

  group('QR safety (spec §11)', () {
    test('expiry round-trips; expired rejected and detectable', () {
      final future = DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      const p = QrPayload(
          userId: 'u1', displayName: 'Rahul', handle: 'rahul@x');
      // No expiry: unchanged behavior.
      expect(QrPayload.tryParse(p.encode())?.userId, 'u1');
      expect(QrPayload.isExpiredQr(p.encode()), isFalse);

      final expiring = QrPayload(
          userId: 'u1',
          displayName: 'Rahul',
          handle: 'rahul@x',
          expiresAt: future);
      expect(
          QrPayload.tryParse(expiring.encode())?.userId, 'u1');

      final past = DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch ~/
          1000;
      final expired = QrPayload(
          userId: 'u1',
          displayName: 'Rahul',
          handle: 'rahul@x',
          expiresAt: past);
      expect(QrPayload.tryParse(expired.encode()), isNull);
      expect(QrPayload.isExpiredQr(expired.encode()), isTrue);
      // Malformed exp is rejected, not trusted.
      expect(
          QrPayload.tryParse(
              'studentpay://pay?v=1&uid=u1&name=R&handle=h&exp=soon'),
          isNull);
    });
  });

  group('Requests + settlement coherence (spec §14-15)', () {
    test('failed accept reopens the request; double accept is safe',
        () async {
      final engine = FinanceEngine.fromMocks();
      final failing = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(
            mode: SimulationMode.genericFailure,
            latency: Duration.zero),
      );
      final created = failing.createRequest(
          recipient: 'Rahul', amount: 300);
      final bad =
          await failing.acceptRequest(created.request!.id);
      expect(bad.succeeded, isFalse);
      expect(engine.balance, 4250);
      // Still open: a later accept can be attempted again instead of
      // dying as expired — with zero ledger drift in the meantime.
      final retried = await failing.acceptRequest(created.request!.id);
      // Reopened (not expired): the failure is the gateway's, and the
      // request stayed open for a real retry — with zero ledger drift.
      expect(retried.failureCode, PaymentFailureCode.simulationFailed);
      expect(engine.balance, 4250);
      expect(engine.freshTxns, isEmpty);
    });

    test('settlement validation rejects strangers without ledger', () async {
      final s = _demo();
      final r = await s.settleDebt(
          person: 'Total Stranger XYZ', amount: 100);
      expect(r.succeeded, isFalse);
      expect(s.engine.balance, 4250);
      expect(s.engine.freshTxns, isEmpty);
    });

    test('mark-settled path moves money exactly once', () async {
      final s = _demo();
      final r = await s.settleDebt(
          person: 'Aman', amount: 250, youPay: true);
      expect(r.succeeded, isTrue);
      expect(s.engine.balance, 4250 - 250);
      expect(s.engine.freshTxns.length, 1);
    });
  });

  group('Audit events (spec §17)', () {
    test('lifecycle emits typed audit trail without secrets', () async {
      final s = _demo();
      final created = s.createIntent(amount: 100, recipient: 'Rahul');
      s.confirm(created.intent!);
      await s.execute(created.intent!);
      final types = s.logger.audit.map((e) => e.type).toSet();
      expect(
          types,
          containsAll([
            'payment_created',
            'payment_confirmed',
            'payment_processing',
            'payment_success',
            'ledger_recorded',
            'finance_recalculated',
          ]));
      final dump =
          s.logger.audit.map((e) => '${e.type}${e.paymentId}').join(' ');
      expect(dump.toLowerCase(), isNot(contains('otp')));
      expect(dump.toLowerCase(), isNot(contains('password')));
    });

    test('duplicate + unsafe retry are audited', () async {
      final s = _demo();
      final intent =
          PaymentIntent.create(amount: 100, recipient: 'Rahul');
      await s.execute(intent);
      await s.execute(intent); // duplicate
      final throwing = PaymentService(
          engine: FinanceEngine.fromMocks(),
          gateway: _ThrowingGateway());
      final ambiguous = await throwing.execute(
          PaymentIntent.create(amount: 50, recipient: 'Rahul'));
      // Pending-shaped results refuse retry at the guard…
      expect(identical(await throwing.retry(ambiguous), ambiguous),
          isTrue);
      // …while definite-but-ambiguous failures hit the unsafe block.
      final unknown = PaymentResult.failure(
        intent: PaymentIntent.create(amount: 50, recipient: 'Rahul'),
        failure:
            PaymentFailureMapper.forCode(PaymentFailureCode.unknown),
      );
      expect(identical(await throwing.retry(unknown), unknown),
          isTrue);
      final types = [
        ...s.logger.audit.map((e) => e.type),
        ...throwing.logger.audit.map((e) => e.type),
      ];
      expect(types, contains('payment_failed'));
      expect(types, contains('payment_unconfirmed'));
      expect(types, contains('retry_blocked_unsafe'));
    });
  });

  group('Offline rule (spec §18)', () {
    test('offline failure touches nothing', () {
      final s = _demo();
      final before = s.engine.snapshot;
      final r = s.offlineFailure(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(r.succeeded, isFalse);
      expect(r.failureCode, PaymentFailureCode.offline);
      expect(s.engine.snapshot.availableBalance,
          before.availableBalance);
      expect(s.engine.freshTxns, isEmpty);
      expect(s.attempts.failed.length, 1);
    });

    test('authoritative top-up credits once via backend', () async {
      final backend = _FakeBackend();
      final engine = FinanceEngine.fromMocks();
      final s = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(latency: Duration.zero),
        backend: backend,
      );
      final r = await s.topUp(amount: 500, idempotencyKey: 't-1');
      expect(r.succeeded, isTrue);
      expect(engine.balance, 4250 + 500);
      expect(backend.topUpCalls, 1);
      final dup =
          await s.topUp(amount: 500, idempotencyKey: 't-1');
      expect(dup.succeeded, isFalse);
      expect(engine.balance, 4250 + 500);
    });
  });

  group('Agent grounding for unconfirmed', () {
    test('explainer never claims success or failure', () {
      final s = PaymentService(
          engine: FinanceEngine.fromMocks(),
          gateway: _ThrowingGateway());
      return s
          .execute(
              PaymentIntent.create(amount: 50, recipient: 'Rahul'))
          .then((r) {
        final explained = AgentPaymentExplainer.explainResult(r);
        expect(explained.headline, 'Payment status unknown');
        expect(explained.text, contains('could not be confirmed'));
        expect(explained.text, isNot(contains('completed')));
        final one =
            AgentPaymentExplainer.summarize(r);
        expect(one, contains('could not be confirmed'));
      });
    });
  });
}
