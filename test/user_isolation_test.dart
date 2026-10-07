import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/core/notifications/app_notification.dart';
import 'package:student_pay/core/notifications/notification_store.dart';
import 'package:student_pay/core/sync/finance_cache.dart';
import 'package:student_pay/core/sync/secure_store.dart';
import 'package:student_pay/features/auth/data/session_store.dart';
import 'package:student_pay/features/payments/domain/payment_gateway.dart';
import 'package:student_pay/features/payments/domain/payment_intent_store.dart';
import 'package:student_pay/features/payments/domain/payment_models.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/profile/data/profile_models.dart';
import 'package:student_pay/features/profile/data/profile_repository.dart';
import 'package:student_pay/features/shared/models.dart';

/// User A → state → logout → User B → zero access to User A state.
/// Covers cache, session profile/financial, device prefs, notification
/// history, payment journal and in-memory service state.
Future<SharedPreferences> _prefs() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  test('A logs out, B sees zero A state anywhere', () async {
    final prefs = await _prefs();
    const alice = 'alice-uid';
    const bob = 'bob-uid';

    // ---- A builds financial state ----
    final sessions = SessionStore(prefs);
    await sessions.saveSession(alice);
    await sessions.saveProfile(
        alice,
        const StudentProfile(
            fullName: 'Alice',
            college: 'C',
            course: 'C',
            academicYear: '1st Year',
            livingSituation: 'Hostel'));
    await sessions.saveFinancial(
        alice,
        const FinancialProfile(
            monthlyIncome: 12000,
            fixedCommitments: 4000,
            savingsTarget: 1000,
            currentBalance: 4250));

    final cache = FinanceCache(prefs,
        secure: MemorySecureStore());
    await cache.saveWalletSnapshotSecure(
        alice, FinanceEngine.fromMocks().walletSnapshot());
    await cache.saveTransactionsSecure(alice, const []);
    await LocalPrefsRepository(sessions)
        .saveNotifications(alice, const NotificationPrefs());
    final notif = NotificationStore(prefs);
    await notif.record(
        alice,
        DeliveredNotification(
          key: 'k',
          title: 't',
          body: 'b',
          deepLink: 'studentpe://home',
          deliveredAt: DateTime(2026, 10, 5, 12),
        ));
    final journal = PaymentIntentJournal(prefs);
    final svcA = PaymentService(
      engine: FinanceEngine.fromMocks(),
      gateway:
          SimulatedPaymentGateway(latency: Duration.zero),
    );
    svcA.attachJournal(journal, alice);
    final r = await svcA.execute(
        PaymentIntent.create(amount: 100, recipient: 'Rahul'));
    expect(r.succeeded, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // ---- A logs out: every per-user store is wiped ----
    await sessions.clearSession(alice);
    await sessions.clearProfileData(alice);
    await cache.clearUser(alice);
    await notif.clearUser(alice);
    await journal.clearUser(alice);
    svcA.logger.clear();
    svcA.attempts.clear();

    // ---- B logs in on the same device ----
    await sessions.saveSession(bob);
    expect(sessions.sessionPhone, bob);
    expect(sessions.readProfile(bob), isNull);
    expect(cache.loadWalletSnapshot(bob), isNull);
    expect(cache.loadTransactions(bob), isEmpty);
    expect(await cache.loadWalletSnapshotSecure(bob), isNull);
    expect(
        await LocalPrefsRepository(sessions)
            .loadNotifications(bob),
        const NotificationPrefs());
    expect(await notif.history(bob), isEmpty);
    expect(await journal.loadAll(bob), isEmpty);

    // Fresh service instance: no attempts, no audit, no journal rows.
    final svcB = PaymentService(
      engine: FinanceEngine.fromMocks(),
      gateway:
          SimulatedPaymentGateway(latency: Duration.zero),
    );
    svcB.attachJournal(journal, bob);
    expect(svcB.attempts.all, isEmpty);
    expect(svcB.logger.audit, isEmpty);
    expect(await svcB.recoverUnresolved(), isEmpty);
    expect(svcB.engine.balance, 4250);
  });

  test('agent monthly context is namespaced per user', () async {
    final cache = FinanceCache(await _prefs());
    await cache.saveAgentMonthly('alice', {'spent': 100});
    expect(cache.loadAgentMonthly('bob'), isNull);
    await cache.clearUser('alice');
    expect(cache.loadAgentMonthly('alice'), isNull);
  });
}
