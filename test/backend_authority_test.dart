import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/core/data/repository_provider.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/data/supabase/reconciliation.dart';
import 'package:student_pay/features/auth/data/demo_auth_repository.dart';
import 'package:student_pay/features/auth/data/session_store.dart';
import 'package:student_pay/features/auth/presentation/auth_controller.dart';
import 'package:student_pay/features/payments/domain/payment_service.dart';
import 'package:student_pay/features/shared/models.dart';
import 'package:student_pay/features/shared/repositories.dart';

Future<SessionStore> freshStore() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return SessionStore.debug(prefs);
}

/// Demo repo that counts backend-init calls and can fail them.
class _TrackingDemoRepo extends DemoAuthRepository {
  int ensureCalls = 0;
  bool throwOnEnsure = false;

  @override
  Future<void> ensureAppRecords({
    String? fullName,
    String? college,
    String? course,
    String? academicYear,
    String? livingSituation,
  }) async {
    ensureCalls++;
    if (throwOnEnsure) throw Exception('offline');
  }
}

void main() {
  group('Authenticated first-launch initialization', () {
    test('bootstrap with a signed-in session ensures app records once',
        () async {
      final repo = _TrackingDemoRepo()..markSignedIn();
      final ctrl = AuthFlowController(
          repo: repo, sessions: await freshStore());
      await ctrl.bootstrap();
      expect(repo.ensureCalls, 1);
      // No profile yet → onboarding continues at profile step.
      expect(ctrl.status, AuthStatus.profileIncomplete);
    });

    test('successful OTP verify ensures app records', () async {
      final repo = _TrackingDemoRepo();
      final ctrl = AuthFlowController(
          repo: repo, sessions: await freshStore());
      expect(await ctrl.sendOtp('1234567890'), isTrue);
      expect(await ctrl.verify('1234'), isTrue);
      expect(repo.ensureCalls, 1);
    });

    test('failing record init never breaks login', () async {
      final repo = _TrackingDemoRepo()..throwOnEnsure = true;
      final ctrl = AuthFlowController(
          repo: repo, sessions: await freshStore());
      expect(await ctrl.sendOtp('1234567890'), isTrue);
      expect(await ctrl.verify('1234'), isTrue);
      expect(repo.ensureCalls, 1);
      expect(ctrl.status, AuthStatus.profileIncomplete);
    });

    test('saving profile and baseline re-ensures records', () async {
      final repo = _TrackingDemoRepo()..markSignedIn();
      final ctrl = AuthFlowController(
          repo: repo, sessions: await freshStore());
      await ctrl.bootstrap();
      expect(repo.ensureCalls, 1);
      await ctrl.saveProfile(const StudentProfile(
        fullName: 'Test Student',
        college: 'Test College',
        course: 'BSc',
        academicYear: '1st',
        livingSituation: 'Hostel',
      ));
      expect(repo.ensureCalls, 2);
      await ctrl.saveFinancialBaseline(const FinancialProfile(
        monthlyIncome: 10000,
        fixedCommitments: 4000,
        savingsTarget: 1000,
        currentBalance: 4250,
      ));
      expect(repo.ensureCalls, 3);
    });
  });

  group('Auth state tracking', () {
    test('external sign-out clears local state without backend round-trip',
        () async {
      final repo = _TrackingDemoRepo();
      final ctrl = AuthFlowController(
          repo: repo, sessions: await freshStore());
      expect(await ctrl.sendOtp('1234567890'), isTrue);
      expect(await ctrl.verify('1234'), isTrue);
      ctrl.handleExternalSignOut();
      expect(ctrl.status, AuthStatus.unauthenticated);
      expect(ctrl.profile, isNull);
      expect(ctrl.fullPhone, isEmpty);
      // No sign-out RPC attempted (would loop the auth stream).
      expect(repo.ensureCalls, 1);
    });

    test('handleExternalSignOut on a fresh controller is safe', () {
      final ctrl = AuthFlowController(repo: DemoAuthRepository());
      ctrl.handleExternalSignOut();
      expect(ctrl.status, AuthStatus.unauthenticated);
    });
  });

  group('Engine backend seeding', () {
    test('seedAuthoritative adopts balance once and notifies', () {
      final engine = FinanceEngine.fromMocks();
      var notified = 0;
      engine.addListener(() => notified++);
      expect(engine.seededFromBackend, isFalse);
      engine.seedAuthoritative(balance: 9876);
      expect(engine.balance, 9876);
      expect(engine.seededFromBackend, isTrue);
      expect(notified, 1);
    });

    test('demo repositories report no authoritative balance', () async {
      expect(
          await const MockTransactionRepository().fetchWalletBalance(),
          isNull);
      expect(await RepositoryProvider.paymentRequests().markRequestPaid('x'),
          isNull);
    });
  });

  group('Reconciliation findings', () {
    test('parses RPC finding rows, tolerates unknown checks', () {
      final f = IntegrityFinding.fromJson({
        'check': 'wallet_balance_drift',
        'entity': 'wallets',
        'entity_id': 'abc',
        'detail': 'stored=100 computed=90',
      });
      expect(f.check, 'wallet_balance_drift');
      expect(f.toString(), contains('wallet_balance_drift'));
      final unknown = IntegrityFinding.fromJson({});
      expect(unknown.check, 'unknown');
    });
  });

  group('Payment backend wiring', () {
    test('forEngine attaches no backend in demo, executes locally',
        () async {
      final engine = FinanceEngine.fromMocks();
      final service = PaymentService.forEngine(engine);
      expect(service.backend, isNull);
      final created = service.createIntent(
          amount: 100, recipient: 'Rahul', category: 'Food');
      expect(created.intent, isNotNull);
      service.confirm(created.intent!);
      final result =
          await service.executeAuthoritative(created.intent!);
      expect(result.succeeded, isTrue);
      expect(engine.balance, 4250 - 100);
    });
  });
}
