import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/payments/domain/payment_failure.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_kinds.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/payments/domain/payment_state_machine.dart';
import 'package:student_pay/features/shared/repositories.dart';

PaymentService service(
  FinanceEngine engine, {
  SimulationMode mode = SimulationMode.success,
}) =>
    PaymentService.demo(engine, mode: mode);

FinanceEngine engine() => FinanceEngine.fromMocks();

void main() {
  group('Payment validation', () {
    test('valid intent passes', () {
      final s = service(engine());
      final r = s.createIntent(amount: 200, recipient: 'Rahul');
      expect(r.intent, isNotNull);
      expect(r.code, isNull);
    });

    test('zero and negative amounts rejected', () {
      final s = service(engine());
      expect(s.createIntent(amount: 0, recipient: 'Rahul').code,
          PaymentFailureCode.invalidAmount);
      expect(s.createIntent(amount: -50, recipient: 'Rahul').code,
          PaymentFailureCode.invalidAmount);
    });

    test('malformed amounts and precision rejected', () {
      final s = service(engine());
      expect(s.createIntent(amount: double.nan, recipient: 'Rahul').code,
          PaymentFailureCode.invalidAmount);
      expect(
          s.createIntent(amount: double.infinity, recipient: 'Rahul')
              .code,
          PaymentFailureCode.invalidAmount);
      expect(s.createIntent(amount: 10.999, recipient: 'Rahul').code,
          PaymentFailureCode.invalidAmount);
      expect(s.createIntent(amount: 10.99, recipient: 'Rahul').code,
          isNull);
    });

    test('unsupported currency rejected', () {
      final s = service(engine());
      expect(
          s
              .createIntent(
                  amount: 100, recipient: 'Rahul', currency: 'USD')
              .code,
          PaymentFailureCode.invalidAmount);
    });

    test('unknown category rejected, controlled list enforced', () {
      final s = service(engine());
      expect(
          s
              .createIntent(
                  amount: 100,
                  recipient: 'Rahul',
                  category: 'Crypto')
              .code,
          PaymentFailureCode.invalidAmount);
      for (final c in PaymentCategories.spending) {
        expect(PaymentCategories.isKnown(c), isTrue);
      }
    });

    test('empty and unknown recipients rejected', () {
      final s = service(engine());
      expect(s.createIntent(amount: 100, recipient: '').code,
          PaymentFailureCode.recipientNotFound);
      expect(s.createIntent(amount: 100, recipient: '   ').code,
          PaymentFailureCode.recipientNotFound);
      expect(
          s
              .createIntent(amount: 100, recipient: 'Stranger XYZ')
              .code,
          PaymentFailureCode.recipientNotFound);
    });

    test('self payment rejected (You + current user, any case)', () {
      final s = service(engine(), );
      expect(s.createIntent(amount: 100, recipient: 'You').code,
          PaymentFailureCode.selfPayment);
      expect(s.createIntent(amount: 100, recipient: 'you').code,
          PaymentFailureCode.selfPayment);
      final named = PaymentService.demo(engine(),
          currentUser: 'Mayuresh');
      expect(
          named
              .createIntent(amount: 100, recipient: 'mayuresh')
              .code,
          PaymentFailureCode.selfPayment);
    });
  });

  group('Payment state machine', () {
    test('happy path transitions', () {
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.created, PaymentEvent.confirm),
          PaymentLifecycle.confirmed);
      expect(
          PaymentStateMachine.next(PaymentLifecycle.confirmed,
              PaymentEvent.startProcessing),
          PaymentLifecycle.processing);
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.processing, PaymentEvent.succeed),
          PaymentLifecycle.success);
    });

    test('failure, pending, cancel and resolve paths', () {
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.processing, PaymentEvent.fail),
          PaymentLifecycle.failed);
      expect(
          PaymentStateMachine.next(PaymentLifecycle.processing,
              PaymentEvent.markPending),
          PaymentLifecycle.pending);
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.pending, PaymentEvent.resolve),
          PaymentLifecycle.processing);
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.created, PaymentEvent.cancel),
          PaymentLifecycle.cancelled);
    });

    test('illegal transitions return null', () {
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.created, PaymentEvent.succeed),
          isNull);
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.success, PaymentEvent.confirm),
          isNull);
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.failed, PaymentEvent.startProcessing),
          isNull);
      expect(
          PaymentStateMachine.next(
              PaymentLifecycle.cancelled, PaymentEvent.resolve),
          isNull);
      expect(PaymentStateMachine.isTerminal(PaymentLifecycle.success),
          isTrue);
      expect(PaymentStateMachine.isTerminal(PaymentLifecycle.processing),
          isFalse);
    });
  });

  group('Gateway modes', () {
    test('each SimulationMode maps to its outcome', () async {
      final table = {
        SimulationMode.success: (PaymentGatewayOutcome o) =>
            o.succeeded && !o.isPending,
        SimulationMode.insufficientBalance: (PaymentGatewayOutcome o) =>
            o.failureCode == PaymentFailureCode.insufficientBalance,
        SimulationMode.recipientUnavailable: (PaymentGatewayOutcome o) =>
            o.failureCode == PaymentFailureCode.recipientUnavailable,
        SimulationMode.recipientNotFound: (PaymentGatewayOutcome o) =>
            o.failureCode == PaymentFailureCode.recipientNotFound,
        SimulationMode.duplicate: (PaymentGatewayOutcome o) =>
            o.failureCode == PaymentFailureCode.duplicatePayment,
        SimulationMode.pending: (PaymentGatewayOutcome o) => o.isPending,
        SimulationMode.genericFailure: (PaymentGatewayOutcome o) =>
            o.failureCode == PaymentFailureCode.simulationFailed,
      };
      for (final e in table.entries) {
        final g = SimulatedPaymentGateway(mode: e.key);
        final out = await g.charge(PaymentIntent.create(
            amount: 100, recipient: 'Rahul'));
        expect(e.value(out), isTrue, reason: e.key.name);
      }
    });

    test('offline short-circuits, unknown recipient fails in success mode',
        () async {
      final g = SimulatedPaymentGateway()..offline = true;
      final out = await g.charge(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(out.failureCode, PaymentFailureCode.offline);

      final g2 = SimulatedPaymentGateway();
      final out2 = await g2.charge(
          PaymentIntent.create(amount: 100, recipient: 'Nobody'));
      expect(out2.failureCode, PaymentFailureCode.recipientNotFound);
    });
  });

  group('Ledger + idempotency', () {
    test('success debits once; double submit reuses single ledger event',
        () async {
      final e = engine();
      final s = service(e);
      final before = e.balance;
      final intent = PaymentIntent.create(amount: 500, recipient: 'Rahul');
      final first = await s.execute(intent);
      expect(first.succeeded, isTrue);
      expect(e.balance, before - 500);
      expect(e.freshTxns.length, 1);

      final second = await s.execute(intent);
      expect(second.succeeded, isFalse);
      expect(second.failureCode, PaymentFailureCode.duplicatePayment);
      expect(e.balance, before - 500);
      expect(e.freshTxns.length, 1);
    });

    test('retry after success is blocked; renewed retry works', () async {
      final e = engine();
      final s = service(e);
      final ok = await s.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(ok.succeeded, isTrue);

      final again = await s.retry(ok);
      expect(again.succeeded, isTrue); // returns original untouched
      expect(e.freshTxns.length, 1);

      final failSvc = service(engine(),
          mode: SimulationMode.genericFailure);
      final failed = await failSvc.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(failed.succeeded, isFalse);
      // Renewed retry uses a fresh key through the same gateway mode.
      final retried = await failSvc.retry(failed);
      expect(retried.succeeded, isFalse);
      expect(
          retried.intent.idempotencyKey,
          isNot(failed.intent.idempotencyKey));
    });

    test('failed payment leaves balance, safe and runway untouched',
        () async {
      final e = engine();
      final beforeBalance = e.balance;
      final beforeSafe = e.safeToday;
      final beforeRunway = e.runway;
      final s = service(e, mode: SimulationMode.recipientUnavailable);
      final r = await s.execute(
          PaymentIntent.create(amount: 300, recipient: 'Rahul'));
      expect(r.succeeded, isFalse);
      expect(r.balanceAffected, isFalse);
      expect(e.balance, beforeBalance);
      expect(e.safeToday, beforeSafe);
      expect(e.runway, beforeRunway);
      expect(e.freshTxns, isEmpty);
    });

    test('pending creates no transaction', () async {
      final e = engine();
      final s = service(e, mode: SimulationMode.pending);
      final r = await s.execute(
          PaymentIntent.create(amount: 300, recipient: 'Rahul'));
      expect(r.isPending, isTrue);
      expect(r.succeeded, isFalse);
      expect(e.freshTxns, isEmpty);
      expect(e.balance, 4250);
    });

    test('cancelled and expired intents never touch money', () async {
      final e = engine();
      final s = service(e);
      final cancelled = await s.execute(PaymentIntent.create(
          amount: 100, recipient: 'Rahul', cancelled: true));
      expect(cancelled.failureCode, PaymentFailureCode.paymentCancelled);

      final expired = await s.execute(PaymentIntent.create(
        amount: 100,
        recipient: 'Rahul',
        createdAt: DateTime.now().subtract(const Duration(hours: 1)),
        validFor: const Duration(minutes: 1),
      ));
      expect(expired.failureCode, PaymentFailureCode.paymentExpired);
      expect(e.freshTxns, isEmpty);
      expect(e.balance, 4250);
    });
  });

  group('FinanceEngine propagation', () {
    test('payment recalculates safe, runway, wellness inputs and mood',
        () async {
      final e = engine();
      final safeBefore = e.safeToday;
      final s = service(e);
      await s.execute(
          PaymentIntent.create(amount: 120, recipient: 'Campus Canteen'));
      expect(e.balance, 4250 - 120);
      expect(e.safeToday, lessThan(safeBefore));
      expect(e.spentToday, greaterThan(0));
      // Alert mood re-evaluates from the same state.
      expect(['Stable', 'Elevated', 'Heavy', 'Critical'],
          contains(e.mood));
      expect(e.snapshot.availableBalance, e.balance);
      expect(e.snapshot.safeToSpendToday, e.safeToday);
    });
  });

  group('Add money (simulated top-up)', () {
    test('successful top-up credits balance with simulated label',
        () async {
      final e = engine();
      final s = service(e);
      final r = await s.topUp(amount: 1000);
      expect(r.succeeded, isTrue);
      expect(e.balance, 5250);
      expect(r.transaction?.isCredit, isTrue);
      expect(r.transaction?.category, 'TopUp');
    });

    test('duplicate top-up key credits once; invalid rejected', () async {
      final e = engine();
      final s = service(e);
      const key = 'topup_test_key';
      final first = await s.topUp(amount: 500, idempotencyKey: key);
      expect(first.succeeded, isTrue);
      final second = await s.topUp(amount: 500, idempotencyKey: key);
      expect(second.succeeded, isFalse);
      expect(second.failureCode, PaymentFailureCode.duplicatePayment);
      expect(e.balance, 4250 + 500);

      final bad = await s.topUp(amount: 0);
      expect(bad.succeeded, isFalse);
      expect(bad.failureCode, PaymentFailureCode.invalidAmount);
    });
  });

  group('Request money (no balance movement)', () {
    test('create → pending record, balance unchanged', () {
      final e = engine();
      final s = service(e);
      final created = s.createRequest(
          recipient: 'Rahul', amount: 300, reason: 'dinner split');
      expect(created.request, isNotNull);
      expect(created.request!.status, PaymentRequestStatus.pending);
      expect(e.balance, 4250);
      expect(e.freshTxns, isEmpty);
    });

    test('invalid request rejected', () {
      final s = service(engine());
      expect(s.createRequest(recipient: '', amount: 300).code,
          PaymentFailureCode.recipientNotFound);
      expect(s.createRequest(recipient: 'Rahul', amount: 0).code,
          PaymentFailureCode.invalidAmount);
    });

    test('accept routes through the debit pipeline', () async {
      final e = engine();
      final s = service(e);
      final created = s.createRequest(recipient: 'Rahul', amount: 300);
      final r = await s.acceptRequest(created.request!.id);
      expect(r.succeeded, isTrue);
      expect(e.balance, 4250 - 300);
      s.declineRequest(created.request!.id);
    });
  });

  group('Settlement (debt changes only after success)', () {
    test('success records settlement; failure leaves engine untouched',
        () async {
      final e = engine();
      final s = service(e);
      final ok = await s.settleDebt(person: 'Aman', amount: 250);
      expect(ok.succeeded, isTrue);
      expect(e.balance, 4250 - 250);

      final e2 = engine();
      final failing =
          service(e2, mode: SimulationMode.genericFailure);
      final bad =
          await failing.settleDebt(person: 'Aman', amount: 250);
      expect(bad.succeeded, isFalse);
      expect(e2.balance, 4250);
    });
  });

  group('QR payload', () {
    test('round-trip preserves recipient, rejects bad input', () {
      const p = QrPayload(
          userId: 'student_123',
          displayName: 'Rahul',
          handle: 'rahul@studentpay');
      final back = QrPayload.tryParse(p.encode());
      expect(back?.userId, 'student_123');
      expect(back?.displayName, 'Rahul');

      expect(QrPayload.tryParse('https://upi/pay?id=1'), isNull);
      expect(QrPayload.tryParse('studentpay://pay?v=2&uid=a&name=b'),
          isNull);
      expect(QrPayload.tryParse('studentpay://pay?v=1&uid=&name=b'),
          isNull);
      // Financial smuggling rejected.
      expect(
          QrPayload.tryParse(
              'studentpay://pay?v=1&uid=a&name=b&amount=500'),
          isNull);
      expect(
          QrPayload.tryParse(
              'studentpay://pay?v=1&uid=a&name=b&otp=123'),
          isNull);
      // Allowlist rejects unknown parameters too (C3).
      expect(
          QrPayload.tryParse(
              'studentpay://pay?v=1&uid=a&name=b&redirect=https://evil.test'),
          isNull);
    });

    test('resolver maps payloads, handles and names; rejects self/unknown',
        () {
      final s = service(engine());
      const p = QrPayload(
          userId: 'student_123',
          displayName: 'Rahul',
          handle: 'rahul@studentpay');
      expect(s.resolveRecipient(p.encode()).recipient, 'Rahul');
      expect(s.resolveRecipient('rahul@studentpay').recipient, 'Rahul');
      expect(s.resolveRecipient('Aman').recipient, 'Aman');
      expect(s.resolveRecipient('Stranger').code,
          PaymentFailureCode.recipientNotFound);
      expect(s.resolveRecipient('').code,
          PaymentFailureCode.recipientNotFound);
      expect(s.resolveRecipient('You').code,
          PaymentFailureCode.selfPayment);
    });
  });

  group('Lifecycle + observability', () {
    test('success emits created/confirmed/processing/success trail',
        () async {
      final e = engine();
      final s = service(e);
      final created =
          s.createIntent(amount: 100, recipient: 'Rahul', from: 'test');
      expect(created.intent, isNotNull);
      s.confirm(created.intent!, from: 'test');
      await s.execute(created.intent!, source: 'test');
      final types = s.lifecycle.map((l) => l.type).toList();
      for (final t in [
        'payment_created',
        'payment_confirmed',
        'payment_processing',
        'payment_success',
        'ledger_recorded',
        'finance_recalculated',
      ]) {
        expect(types, contains(t));
      }
      expect(
          s.attempts.succeeded.length, 1);
      expect(
          s.logger.events
              .where((l) => l.type == 'payment_failed'),
          isEmpty);
    });

    test('failures log typed events without touching the ledger',
        () async {
      final e = engine();
      final s = service(e, mode: SimulationMode.genericFailure);
      final r = await s.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(r.failure?.balanceAffected, isFalse);
      expect(s.logger.events.single.failureCode, 'SIMULATION_FAILED');
      expect(s.attempts.failed.length, 1);
      expect(e.freshTxns, isEmpty);
    });
  });

  group('Backend hook (Supabase-ready, demo-local default)', () {
    test('backend records with idempotency key; reference attached',
        () async {
      final seen = <String>[];
      final backend = _FakeBackend(seen);
      final e = engine();
      final s = PaymentService(
          engine: e,
          gateway: SimulatedPaymentGateway(),
          backend: backend);
      final r = await s.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(r.succeeded, isTrue);
      expect(seen, contains(r.intent.idempotencyKey));
      expect(r.reference, startsWith('SRV-'));
      expect(e.balance, 4150);
    });

    test('throwing backend never corrupts local success', () async {
      final e = engine();
      final s = PaymentService(
        engine: e,
        gateway: SimulatedPaymentGateway(),
        backend: _ThrowingBackend(),
      );
      final r = await s.execute(
          PaymentIntent.create(amount: 100, recipient: 'Rahul'));
      expect(r.succeeded, isTrue);
      expect(e.balance, 4150);
      expect(
          s.lifecycle.map((l) => l.type), contains('backend_sync_failed'));
    });
  });

  group('Payment sources are controlled', () {
    test('every spec source resolves and round-trips', () {
      for (final v in [
        'qr', 'phone', 'send_money', 'request_money', 'add_money',
        'split', 'settlement', 'agent', 'merchant',
      ]) {
        expect(PaymentSource.fromValue(v).value, v);
      }
      expect(PaymentSource.fromValue('bitcoin'),
          PaymentSource.merchant);
    });
  });
}

class _FakeBackend extends PaymentRepository {
  final List<String> seenKeys;
  _FakeBackend(this.seenKeys);
  @override
  Future<bool> pay({required double amount, required String merchant}) async =>
      true;

  @override
  Future<PaymentReceipt> payAuthoritative({
    required double amount,
    required String merchant,
    String? idempotencyKey,
  }) async {
    if (idempotencyKey != null) seenKeys.add(idempotencyKey);
    return PaymentReceipt(
        reference: 'SRV-$idempotencyKey', amount: amount, status: 'completed');
  }
}

class _ThrowingBackend extends PaymentRepository {
  @override
  Future<bool> pay({required double amount, required String merchant}) async =>
      throw Exception('offline');

  @override
  Future<PaymentReceipt> payAuthoritative({
    required double amount,
    required String merchant,
    String? idempotencyKey,
  }) async =>
      throw Exception('offline');
}
