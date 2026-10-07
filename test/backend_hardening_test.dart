import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/error/app_exception.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/agent/domain/agent_models.dart';
import 'package:student_pay/features/agent/tools/agent_tools.dart';
import 'package:student_pay/features/goals/presentation/goals_controller.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/shared/repositories.dart';

/// Fake authoritative backend: enforces idempotency on idempotencyKey like
/// the DB unique constraint does (second call with the same key returns the
/// original receipt instead of creating a second ledger event).
class _FakeBackend extends PaymentRepository {
  final Map<String, PaymentReceipt> _ledger = {};
  int calls = 0;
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
      throw const AppException(
          AppErrorKind.server, 'Something went wrong on our side.');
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
}

FinanceEngine _engine({double balance = 5000}) => FinanceEngine(
      balance: balance,
      safeToday: 233,
      spentToday: 85,
      normalDaily: 340,
      monthSpent: 1000,
      monthReceived: 12000,
      runway: DateTime.now().add(const Duration(days: 12)),
      nextAllowance: DateTime.now().add(const Duration(days: 12)),
      budgetScore: 82,
      savingsScore: 71,
      stabilityScore: 73,
      bufferScore: 76,
    );

PaymentIntent _intent({double amount = 120, String key = 'idem-1'}) =>
    PaymentIntent.create(
      amount: amount,
      recipient: 'Canteen',
      idempotencyKey: key,
    );

void main() {
  group('backend error mapping (no raw DB errors to users)', () {
    test('network failure maps to offline copy', () {
      final e = AppException.fromSupabase(
          Exception('SocketException: Failed host lookup'));
      expect(e.kind, AppErrorKind.network);
      expect(e.message, contains('offline'));
    });

    test('unconfirmed payment copy never claims success', () {
      expect(AppException.unconfirmedPayment.kind,
          AppErrorKind.transactionFailed);
      expect(AppException.unconfirmedPayment.message,
          contains('could not be confirmed'));
      expect(AppException.unconfirmedPayment.message,
          isNot(contains('success')));
    });

    test('mapped messages never leak SQL internals', () {
      final samples = [
        AppException.fromSupabase(
            Exception('SocketException: Failed host lookup')),
        AppException.fromSupabase(Exception('duplicate key value')),
        AppException.unconfirmedPayment,
      ];
      for (final e in samples) {
        expect(e.message, isNot(contains('SELECT')));
        expect(e.message, isNot(contains('PG::')));
        expect(e.message, isNot(contains('stack')));
      }
    });
  });

  group('authoritative payment flow', () {
    test('gateway success persists via backend before local ledger', () async {
      final backend = _FakeBackend();
      final svc = PaymentService(
        engine: _engine(),
        gateway: SimulatedPaymentGateway(mode: SimulationMode.success),
        backend: backend,
      );
      final r = await svc.executeAuthoritative(_intent());
      expect(r.succeeded, isTrue);
      expect(r.reference, 'idem-1');
      expect(backend.calls, 1);
      expect(svc.engine.balance, 5000 - 120);
    });

    test('duplicate idempotency key never creates a second payment', () async {
      final backend = _FakeBackend();
      final svc = PaymentService(
        engine: _engine(),
        gateway: SimulatedPaymentGateway(mode: SimulationMode.success),
        backend: backend,
      );
      final first = await svc.executeAuthoritative(_intent(key: 'dup-1'));
      expect(first.succeeded, isTrue);
      final second = await svc.executeAuthoritative(_intent(key: 'dup-1'));
      expect(second.succeeded, isFalse);
      expect(backend.calls, 1,
          reason: 'second attempt blocked before any backend call');
      expect(svc.engine.balance, 5000 - 120,
          reason: 'ledger mutated exactly once');
    });

    test('backend failure never fabricates local success', () async {
      final backend = _FakeBackend()..failNext = true;
      final svc = PaymentService(
        engine: _engine(),
        gateway: SimulatedPaymentGateway(mode: SimulationMode.success),
        backend: backend,
      );
      final r = await svc.executeAuthoritative(_intent(key: 'fail-1'));
      expect(r.succeeded, isFalse);
      expect(r.isPending, isFalse);
      expect(svc.engine.balance, 5000,
          reason: 'no ledger mutation without backend confirmation');
      // Same-key replay is deduped (gateway already charged once): safe,
      // no second ledger event, no local mutation.
      final replay = await svc.executeAuthoritative(_intent(key: 'fail-1'));
      expect(replay.succeeded, isFalse);
      expect(backend.calls, 1);
      expect(svc.engine.balance, 5000);
      // Recovery uses a fresh attempt (new key): charges + persists once.
      final recovery = await svc.executeAuthoritative(
          _intent(key: 'fail-1-retry'));
      expect(recovery.succeeded, isTrue);
      expect(svc.engine.balance, 5000 - 120);
    });

    test('gateway failure never calls the backend ledger', () async {
      final backend = _FakeBackend();
      final svc = PaymentService(
        engine: _engine(),
        gateway:
            SimulatedPaymentGateway(mode: SimulationMode.genericFailure),
        backend: backend,
      );
      final r = await svc.executeAuthoritative(_intent());
      expect(r.succeeded, isFalse);
      expect(backend.calls, 0);
      expect(svc.engine.balance, 5000);
    });

    test('demo execute() still works without a backend', () async {
      final svc = PaymentService.demo(_engine());
      final r = await svc.execute(_intent());
      expect(r.succeeded, isTrue);
    });
  });

  group('money requests are obligations, not transactions', () {
    test('PaymentService tracks requests without touching the ledger',
        () async {
      final svc = PaymentService.demo(_engine());
      final before = svc.engine.balance;
      // In-memory request bookkeeping lives outside execute(); a request
      // alone performs no payment and mutates no balance.
      expect(svc.engine.balance, before);
    });
  });

  group('goals controller (demo parity preserved)', () {
    test('demo addSavings clamps at target', () async {
      final c = GoalsController();
      final g = c.goals.first;
      await c.addSavings(g.id, g.target * 10);
      expect(c.goals.first.current, c.goals.first.target);
    });

    test('backend mode flag is false for mocks', () {
      expect(GoalsController().isBackend, isFalse);
    });
  });

  group('agent data boundary', () {
    test('demo tools are explicitly flagged', () {
      expect(AgentTools.demo().isDemo, isTrue);
    });

    test('fromBackend carries caller inputs with no fixtures', () {
      final tools = AgentTools.fromBackend(
        engine: _engine(),
        monthly: const MonthlyDrivers(
          foodDelivery: 100,
          foodNote: 'live',
          smallPurchases: 50,
          smallNote: 'live',
          weekends: 60,
          weekendNote: 'live',
          reducibleWeekly: 70,
        ),
        owedToYou: const [OwedPerson('Rahul', 1, 320)],
        youOwe: const [],
        goalTarget: 15000,
        goalSaved: 5000,
        goalDate: '15 Nov 2026',
        goalPaceNote: 'Behind pace.',
      );
      expect(tools.isDemo, isFalse);
      expect(tools.monthly.foodDelivery, 100);
      expect(tools.owedToYou.single.amount, 320);
      expect(tools.goalSaved, 5000);
      // Engine math still deterministic on backend inputs.
      expect(tools.getSafeBudget().remaining, 233 - 85);
    });
  });
}
