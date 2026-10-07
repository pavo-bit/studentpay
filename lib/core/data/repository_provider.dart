import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/supabase_bootstrap.dart';
import '../../features/shared/repositories.dart';
import '../../data/supabase/supabase_auth_repository.dart';
import '../../data/supabase/supabase_goal_repository.dart';
import '../../data/supabase/supabase_payment_request_repository.dart';
import '../../data/supabase/supabase_split_debt_repository.dart';
import '../../data/supabase/supabase_transaction_repository.dart';

import '../../features/profile/data/profile_repository.dart';
import '../../data/supabase/supabase_profile_repository.dart';
import '../../features/auth/data/demo_auth_repository.dart';
import '../../features/auth/data/session_store.dart';

/// Central repository factory — the ONLY place that branches on mock vs
/// Supabase. UI/controllers ask for interfaces here and never scatter
/// `if (useSupabase)` checks.
///
/// - No --dart-define credentials → demo repositories (dev/tests/offline).
/// - With credentials + initialized client → Supabase repositories.
/// Switching AUTH modes never touches screens, controllers, or routing.
abstract final class RepositoryProvider {
  static bool get useSupabase => SupabaseBootstrap.initialized;

  static AuthRepository auth([SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseAuthRepository(c);
    return DemoAuthRepository();
  }

  static TransactionRepository transactions([SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseTransactionRepository(c);
    return const MockTransactionRepository();
  }

  static PaymentRepository payments([SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabasePaymentRepository(c);
    return const MockPaymentRepository();
  }

  static SplitRepository splits([SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseSplitRepository(c);
    return const MockSplitRepository();
  }

  static DebtRepository debts([SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseDebtRepository(c);
    return const MockDebtRepository();
  }

  static GoalRepository goals([SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseGoalRepository(c);
    return const MockGoalRepository();
  }

  static PaymentRequestRepository paymentRequests(
      [SupabaseClient? client]) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabasePaymentRequestRepository(c);
    return const _DemoPaymentRequestRepository();
  }

  static FinancialRepository financial() => const MockFinancialRepository();

  static ProfileRepository profile(
      {SupabaseClient? client, SessionStore? sessions}) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseProfileRepository(c);
    return DemoProfileRepository(sessions);
  }

  static FinancialPrefsRepository financialPrefs(
      {SupabaseClient? client, SessionStore? sessions}) {
    final c = client ?? SupabaseBootstrap.client;
    if (c != null) return SupabaseFinancialPrefsRepository(c);
    return DemoFinancialPrefsRepository(sessions);
  }

  /// Device preferences are local in both modes (per-uid namespaced).
  static LocalPrefsRepository prefs({SessionStore? sessions}) =>
      LocalPrefsRepository(sessions);
}

/// Demo-mode money requests: in-memory obligations only, never ledger rows.
class _DemoPaymentRequestRepository implements PaymentRequestRepository {
  const _DemoPaymentRequestRepository();

  @override
  Future<List<MoneyRequest>> fetchAll() async => const [];

  @override
  Future<MoneyRequest> createRequest({
    required String recipientId,
    required double amount,
    String? note,
    String? idempotencyKey,
  }) async =>
      MoneyRequest(
        id: idempotencyKey ??
            'demo-req-${DateTime.now().millisecondsSinceEpoch}',
        requesterId: 'demo-user',
        recipientId: recipientId,
        amount: amount,
        note: note,
      );

  @override
  Future<void> cancelRequest(String requestId) async {}

  @override
  Future<MoneyRequest?> markRequestPaid(
    String requestId, {
    String? reference,
  }) async =>
      null;
}
