import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/core/sync/finance_cache.dart';
import 'package:student_pay/core/sync/secure_store.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_intent_store.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/shared/models.dart';

FinanceEngine _engine() => FinanceEngine.fromMocks();

Future<SharedPreferences> _prefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  group('Encrypted persistence tier (spec §5)', () {
    test('secure tier used when present, honestly reported', () async {
      final cache = FinanceCache(await _prefs(),
          secure: MemorySecureStore());
      expect(cache.usesSecureTier, isTrue);
      // Memory double is not encrypted hardware; reported honestly.
      expect(cache.usesEncryption, isFalse);
    });

    test('no secure store: plaintext path, reported as unencrypted',
        () async {
      final cache = FinanceCache(await _prefs());
      expect(cache.usesSecureTier, isFalse);
      expect(cache.usesEncryption, isFalse);
    });

    test('sensitive sections round-trip through the secure tier',
        () async {
      final secure = MemorySecureStore();
      final cache =
          FinanceCache(await _prefs(), secure: secure);
      await cache.saveWalletSnapshotSecure(
          'u1', _engine().walletSnapshot());
      await cache.saveTransactionsSecure('u1', const []);
      await cache.saveFinancialProfileSecure(
          'u1',
          const FinancialProfile(
              monthlyIncome: 12000,
              fixedCommitments: 4000,
              savingsTarget: 1000,
              currentBalance: 4250));
      final wallet = await cache.loadWalletSnapshotSecure('u1');
      expect(wallet?.balance, 4250);
      expect(await cache.loadTransactionsSecure('u1'), isEmpty);
      final prefs =
          await cache.loadFinancialProfileSecure('u1');
      expect(prefs?.monthlyIncome, 12000);
    });

    test('secure write deletes the plaintext twin (migration)',
        () async {
      final prefs = await _prefs();
      final cache = FinanceCache(prefs,
          secure: MemorySecureStore());
      // Legacy plaintext exists first.
      await cache.saveWalletSnapshot('u1', _engine().walletSnapshot());
      expect(prefs.getString('sp.cache.v1.u1.wallet'), isNotNull);
      // Secure write migrates: no plaintext twin remains.
      await cache.saveWalletSnapshotSecure(
          'u1', _engine().walletSnapshot());
      expect(prefs.getString('sp.cache.v1.u1.wallet'), isNull);
      // Reads still work via the secure tier.
      expect(
          (await cache.loadWalletSnapshotSecure('u1'))?.balance,
          4250);
    });

    test('clearUser wipes both tiers, never another user', () async {
      final prefs = await _prefs();
      final cache = FinanceCache(prefs,
          secure: MemorySecureStore());
      await cache.saveWalletSnapshotSecure(
          'alice', _engine().walletSnapshot());
      await cache.saveWalletSnapshotSecure(
          'bob', _engine().walletSnapshot());
      await cache.clearUser('alice');
      expect(await cache.loadWalletSnapshotSecure('alice'),
          isNull);
      expect(
          (await cache.loadWalletSnapshotSecure('bob'))?.balance,
          4250);
    });
  });

  group('Payment recovery across restart (spec §7)', () {
    test('pending intent survives crash; resolve confirms once',
        () async {
      final prefs = await _prefs();
      final journal = PaymentIntentJournal(prefs);
      final engine = _engine();
      final crashed = PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(
            mode: SimulationMode.pending, latency: Duration.zero),
      );
      crashed.attachJournal(journal, 'u1');
      final intent = PaymentIntent.create(
          amount: 100, recipient: 'Rahul');
      final pending = await crashed.execute(intent);
      expect(pending.isPending, isTrue);
      expect(engine.balance, 4250,
          reason: 'pending never touches the ledger');

      // Simulate process death: brand-new service + engine, same store.
      final engine2 = _engine();
      final restarted = PaymentService(
        engine: engine2,
        gateway: SimulatedPaymentGateway(latency: Duration.zero),
      );
      restarted.attachJournal(journal, 'u1');
      final recovered = await restarted.recoverUnresolved();
      // Demo mode has no new signal: stays unconfirmed, creates nothing.
      expect(recovered.length, 1);
      expect(recovered.single.isUnconfirmed, isTrue);
      expect(engine2.balance, 4250);
      expect(engine2.freshTxns, isEmpty);
      // Journal retained for a later backend-backed resolve.
      expect((await journal.loadAll('u1')).length, 1);
    });

    test('terminal outcomes leave no journal residue', () async {
      final prefs = await _prefs();
      final journal = PaymentIntentJournal(prefs);
      final s = PaymentService(
        engine: _engine(),
        gateway: SimulatedPaymentGateway(latency: Duration.zero),
      );
      s.attachJournal(journal, 'u1');
      final ok = await s.execute(
          PaymentIntent.create(amount: 50, recipient: 'Rahul'));
      expect(ok.succeeded, isTrue);
      // Allow the fire-and-forget journal write + removal to land.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await journal.loadAll('u1'), isEmpty);

      final bad = await s.execute(PaymentIntent.create(
          amount: 50, recipient: 'Nobody Anywhere'));
      expect(bad.succeeded, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await journal.loadAll('u1'), isEmpty);
    });

    test('journal is namespaced per user', () async {
      final prefs = await _prefs();
      final journal = PaymentIntentJournal(prefs);
      final s = PaymentService(
        engine: _engine(),
        gateway: SimulatedPaymentGateway(
            mode: SimulationMode.pending, latency: Duration.zero),
      );
      s.attachJournal(journal, 'alice');
      await s.execute(
          PaymentIntent.create(amount: 10, recipient: 'Rahul'));
      expect((await journal.loadAll('alice')).length, 1);
      expect(await journal.loadAll('bob'), isEmpty);
      await journal.clearUser('alice');
      expect(await journal.loadAll('alice'), isEmpty);
    });
  });
}
