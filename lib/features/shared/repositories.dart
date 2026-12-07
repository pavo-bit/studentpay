import 'models.dart';
import '../../core/constants/app_constants.dart';

/// Auth abstraction — Supabase OTP implements this in production,
/// [DemoAuthRepository] in development/demo.
enum OnboardingState { needsProfile, needsFinancial, complete }

/// Typed authentication failures for friendly, non-technical error copy.
enum AuthFailure {
  unknownPhone,
  invalidOtp,
  emptyOtp,
  expiredOtp,
  tooManyAttempts,
  network,
  server,
}

class AuthException2 implements Exception {
  final AuthFailure failure;
  const AuthException2(this.failure);
}

abstract class AuthRepository {
  const AuthRepository();
  Future<void> sendOtp(String fullPhone);
  Future<bool> verifyOtp(String fullPhone, String code);

  /// Supabase-backed impls override these; mocks inherit no-op defaults
  /// so existing tests keep compiling.
  Future<void> signOut() async {}
  Stream<bool> authStateChanges() => Stream.value(false);
  bool get isSignedIn => false;
  bool get usesEmailOtp => false;
  String? get currentUserId => null;

  /// Remote onboarding check (Supabase profiles/financial_profiles).
  /// Returns null when the backend cannot answer (demo/offline) so the
  /// controller falls back to local session flags.
  Future<OnboardingState?> fetchOnboardingState() async => null;

  /// Ensures profile + financial_profile + wallet rows exist exactly once.
  /// All-optional so first-login bootstrap (no profile yet) only ensures
  /// the non-profile rows; implementations must skip the profile upsert
  /// when [fullName] is null/empty to preserve new-vs-returning detection.
  /// No-op default keeps demo/mocks compiling and offline-safe.
  Future<void> ensureAppRecords({
    String? fullName,
    String? college,
    String? course,
    String? academicYear,
    String? livingSituation,
  }) async {}
}

/// Backwards-compatible alias for code that referenced the old mock.
/// New code should use [DemoAuthRepository] via [RepositoryProvider.auth].
class MockAuthRepository extends AuthRepository {
  MockAuthRepository();
  int _attempts = 0;

  @override
  Future<void> sendOtp(String fullPhone) async {
    await Future.delayed(const Duration(milliseconds: 900));
    if (fullPhone != AppConstants.demoFullPhone) {
      throw const AuthException2(AuthFailure.unknownPhone);
    }
    _attempts = 0;
  }

  @override
  Future<bool> verifyOtp(String fullPhone, String code) async {
    await Future.delayed(const Duration(milliseconds: 1100));
    if (fullPhone != AppConstants.demoFullPhone) {
      throw const AuthException2(AuthFailure.unknownPhone);
    }
    if (code.isEmpty) throw const AuthException2(AuthFailure.emptyOtp);
    if (_attempts >= AppConstants.maxOtpAttempts) {
      throw const AuthException2(AuthFailure.tooManyAttempts);
    }
    if (code == AppConstants.demoOtp) {
      _attempts = 0;
      return true;
    }
    _attempts++;
    if (_attempts >= AppConstants.maxOtpAttempts) {
      throw const AuthException2(AuthFailure.tooManyAttempts);
    }
    return false;
  }
}

abstract class FinancialRepository {
  FinancialSnapshot snapshot();
  FinancialProfile baseline();
}

class MockFinancialRepository implements FinancialRepository {
  const MockFinancialRepository();
  @override
  FinancialSnapshot snapshot() => const FinancialSnapshot(
        availableBalance: 4250,
        balanceDeltaPct: 12,
        safeToSpendToday: 233,
        projectedRunOutLabel: 'Oct 19',
        projectedRunOutSub: '12 days before month end',
        heavySpending: true,
        heavySpentToday: 850,
        heavyMultiplier: 2.5,
        wellnessScore: 78,
        budgetScore: 82,
        savingsScore: 71,
        stabilityScore: 73,
        bufferScore: 76,
      );

  @override
  FinancialProfile baseline() => const FinancialProfile(
        monthlyIncome: 10000,
        fixedCommitments: 4000,
        savingsTarget: 1000,
        currentBalance: 4250,
      );
}

abstract class TransactionRepository {
  const TransactionRepository();
  List<Txn> recent();

  /// Full Activity timeline (grouped by day in UI).
  List<ActivityTxn> timeline() => const [];

  double monthSpent() => 0;

  // ---- Supabase-backed async contracts (defaults = sync mock data) ----
  Future<List<ActivityTxn>> fetchTimeline(
      {String? category,
      String? query,
      int limit = 200,
      int offset = 0}) async {
    var list = timeline();
    if (category != null && category != 'All') {
      list = list.where((t) => t.category == category).toList();
    }
    if (query != null && query.trim().isNotEmpty) {
      final needle = query.trim().toLowerCase();
      list = list
          .where((t) =>
              t.title.toLowerCase().contains(needle) ||
              t.category.toLowerCase().contains(needle))
          .toList();
    }
    if (offset < 0) return const [];
    if (offset >= list.length) return const [];
    final end = (offset + limit).clamp(0, list.length);
    return list.sublist(offset, end);
  }
  Future<List<Txn>> fetchRecent() async => recent();
  Future<double> fetchMonthSpent() async => monthSpent();

  /// Authoritative wallet balance for seeding the local projection engine.
  /// Null in demo/offline (engine keeps its local state). Supabase impl
  /// reads the owner-scoped `wallets` row — never written client-side.
  Future<double?> fetchWalletBalance() async => null;
}

class MockTransactionRepository extends TransactionRepository {
  const MockTransactionRepository();
  @override
  List<Txn> recent() => const [
        Txn(
            title: 'Campus Canteen',
            subtitle: 'Food · Today, 1:42 PM',
            amount: -120,
            avatarLabel: 'C',
            isCredit: false),
        Txn(
            title: 'Rahul',
            subtitle: 'Received · Today, 11:20 AM',
            amount: 300,
            avatarLabel: 'R',
            isCredit: true),
        Txn(
            title: 'Mess',
            subtitle: 'Food · Today, 9:10 AM',
            amount: -480,
            avatarLabel: 'M',
            isCredit: false),
      ];

  @override
  List<ActivityTxn> timeline() => const [
        ActivityTxn(
            id: 't1',
            title: 'Campus Canteen',
            category: 'Food',
            dayGroup: 'Today',
            timeLabel: '1:42 PM',
            amount: -120,
            isCredit: false,
            reference: 'SP-84210113',
            balanceAfter: 4130,
            safeAfter: 113),
        ActivityTxn(
            id: 't2',
            title: 'Rahul',
            category: 'Received',
            dayGroup: 'Today',
            timeLabel: '11:20 AM',
            amount: 300,
            isCredit: true,
            reference: 'SP-84210087',
            balanceAfter: 4250,
            safeAfter: 233),
        ActivityTxn(
            id: 't3',
            title: 'Mess',
            category: 'Food',
            dayGroup: 'Today',
            timeLabel: '9:10 AM',
            amount: -480,
            isCredit: false,
            reference: 'SP-84210012',
            balanceAfter: 3950,
            safeAfter: 180),
        ActivityTxn(
            id: 't4',
            title: 'Bus',
            category: 'Transport',
            dayGroup: 'Today',
            timeLabel: '8:22 AM',
            amount: -40,
            isCredit: false,
            reference: 'SP-84210001',
            balanceAfter: 4430,
            safeAfter: 210),
        ActivityTxn(
            id: 't5',
            title: 'Amazon',
            category: 'Shopping',
            dayGroup: 'Yesterday',
            timeLabel: '8:14 PM',
            amount: -499,
            isCredit: false,
            reference: 'SP-84190077',
            balanceAfter: 4470,
            safeAfter: 225),
        ActivityTxn(
            id: 't6',
            title: 'Aman',
            category: 'Sent',
            dayGroup: 'Yesterday',
            timeLabel: '4:32 PM',
            amount: -250,
            isCredit: false,
            reference: 'SP-84190054',
            balanceAfter: 4969,
            safeAfter: 240),
        ActivityTxn(
            id: 't7',
            title: 'Mobile Recharge',
            category: 'Utilities',
            dayGroup: 'Yesterday',
            timeLabel: '1:15 PM',
            amount: -299,
            isCredit: false,
            reference: 'SP-84190031',
            balanceAfter: 5219,
            safeAfter: 248),
      ];

  @override
  double monthSpent() => 7750;
}

abstract class PaymentRepository {
  const PaymentRepository();

  /// True only for backends whose RPC is the ledger of record.
  /// Mock/demo repositories return false so demo truth stays local.
  bool get isAuthoritative => false;

  Future<bool> pay({required double amount, required String merchant});

  /// Authoritative payment via trusted backend op. Returns backend reference.
  /// Default delegates to legacy bool API for mocks.
  /// [idempotencyKey] MUST be supplied by callers for safe retry; when null
  /// the Supabase impl generates one (single-attempt only).
  Future<PaymentReceipt> payAuthoritative({
    required double amount,
    required String merchant,
    String? idempotencyKey,
  }) async {
    final ok = await pay(amount: amount, merchant: merchant);
    if (!ok) throw Exception('payment-failed');
    return PaymentReceipt(
      reference: 'MOCK-${DateTime.now().millisecondsSinceEpoch}',
      amount: amount,
      status: 'completed',
    );
  }

  /// Authoritative wallet top-up (credit). Mock default: no-op success.
  Future<PaymentReceipt> topUpAuthoritative({
    required double amount,
    String? idempotencyKey,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    return PaymentReceipt(
      reference: idempotencyKey ??
          'MOCK-TOPUP-${DateTime.now().millisecondsSinceEpoch}',
      amount: amount,
      status: 'completed',
    );
  }

  /// Server-side recipient lookup by user ID (returns display name when
  /// the recipient exists and has an active wallet, or null).
  Future<String?> resolveRecipientName(String userId) async => null;

  /// Atomic wallet-to-wallet transfer via `transfer_funds` RPC.
  Future<PaymentReceipt> transferAuthoritative({
    required String recipientId,
    required double amount,
    required String idempotencyKey,
    String? note,
  }) async {
    return payAuthoritative(
      amount: amount,
      merchant: recipientId,
      idempotencyKey: idempotencyKey,
    );
  }
}

/// Authoritative result returned by the trusted backend operation.
/// UI must render these fields — never fabricate success locally.
class PaymentReceipt {
  final String transactionId;
  final String reference;
  final double amount;
  final double? balanceAfter;
  final String status;
  final DateTime? createdAt;
  const PaymentReceipt({
    this.transactionId = '',
    required this.reference,
    required this.amount,
    this.balanceAfter,
    required this.status,
    this.createdAt,
  });
}

class MockPaymentRepository extends PaymentRepository {
  const MockPaymentRepository();
  @override
  Future<bool> pay({required double amount, required String merchant}) async {
    await Future.delayed(const Duration(milliseconds: 1600));
    return true;
  }
}

class MockDirectory {
  static List<Contact> frequent() => const [
        Contact(name: 'Rahul', initials: 'R'),
        Contact(name: 'Aman', initials: 'A'),
        Contact(name: 'Priya', initials: 'P'),
        Contact(name: 'Canteen', initials: 'C'),
        Contact(name: 'Mess', initials: 'M'),
        Contact(name: 'Hostel', initials: 'H'),
      ];
}

// ---------- Activity: splits & debts ----------

abstract class SplitRepository {
  const SplitRepository();
  List<SplitExpense> all();

  Future<List<SplitExpense>> fetchAll() async => all();
  Future<SplitExpense> createGroupExpense({
    required String groupId,
    required double totalAmount,
    required String description,
    required List<Map<String, dynamic>> splits,
    String? idempotencyKey,
  }) =>
      throw UnimplementedError('Supabase mode required');

  /// Owning groups for the group picker. Empty in demo; Supabase mode
  /// reads owner/member-scoped `expense_groups`.
  Future<List<ExpenseGroup>> fetchGroups() async => const [];

  /// Creates a group owned by the caller (owner auto-member via trigger).
  /// Requires backend + membership; demo throws honestly.
  Future<ExpenseGroup> createGroup({
    required String name,
    String? description,
  }) =>
      throw UnimplementedError('Supabase mode required');

  Future<List<GroupMember>> fetchMembers(String groupId) async =>
      const [];

  /// Owner/admin-gated `add_group_member` RPC. Validates the user id shape
  /// client-side; ownership is enforced server-side.
  Future<void> addMember({
    required String groupId,
    required String userId,
  }) =>
      throw UnimplementedError('Supabase mode required');
}

class MockSplitRepository extends SplitRepository {
  const MockSplitRepository();
  @override
  List<SplitExpense> all() => const [
        SplitExpense(
          id: 's1',
          title: 'Dinner with Friends',
          total: 1200,
          paidByYou: 1200,
          yourShare: 300,
          participants: [
            SplitParticipant(name: 'You', share: 300, settled: true),
            SplitParticipant(name: 'Rahul', share: 300, settled: false),
            SplitParticipant(name: 'Aman', share: 300, settled: true),
            SplitParticipant(name: 'Priya', share: 300, settled: false),
          ],
        ),
        SplitExpense(
          id: 's2',
          title: 'Auto to Campus',
          total: 240,
          paidByYou: 240,
          yourShare: 60,
          participants: [
            SplitParticipant(name: 'You', share: 60, settled: true),
            SplitParticipant(name: 'Aman', share: 60, settled: false),
            SplitParticipant(name: 'Rahul', share: 60, settled: false),
            SplitParticipant(name: 'Priya', share: 60, settled: false),
          ],
        ),
      ];
}

abstract class DebtRepository {
  const DebtRepository();
  List<DebtEntry> all();
  double owedToYou();
  double youOwe();

  Future<List<DebtEntry>> fetchAll() async => all();
  Future<void> settleDebt(String debtId) =>
      throw UnimplementedError('Supabase mode required');
}

class MockDebtRepository extends DebtRepository {
  const MockDebtRepository();
  @override
  List<DebtEntry> all() => const [
        DebtEntry(id: 'd1', person: 'Rahul', amount: 300, owedToYou: true),
        DebtEntry(id: 'd2', person: 'Priya', amount: 550, owedToYou: true),
        DebtEntry(
            id: 'd3', person: 'Aman', amount: 250, owedToYou: false),
        DebtEntry(
            id: 'd4', person: 'Mess Group', amount: 70, owedToYou: false),
      ];
  @override
  double owedToYou() => 850;
  @override
  double youOwe() => 320;
}

// ---------- Money requests (obligations, never ledger transactions) ----------

/// Persistent money-request record (Supabase `payment_requests`).
/// A request never moves balances; only settlement creates ledger effects.
class MoneyRequest {
  final String id;
  final String requesterId;
  final String? recipientId;
  final String? recipientLabel;
  final double amount;
  final String? note;
  final String status;
  const MoneyRequest({
    required this.id,
    required this.requesterId,
    this.recipientId,
    this.recipientLabel,
    required this.amount,
    this.note,
    this.status = 'pending',
  });

  MoneyRequest copyWith({String? status}) => MoneyRequest(
        id: id,
        requesterId: requesterId,
        recipientId: recipientId,
        recipientLabel: recipientLabel,
        amount: amount,
        note: note,
        status: status ?? this.status,
      );
}

abstract class PaymentRequestRepository {
  const PaymentRequestRepository();

  Future<List<MoneyRequest>> fetchAll() async => const [];
  Future<MoneyRequest> createRequest({
    required String recipientId,
    required double amount,
    String? note,
    String? idempotencyKey,
  }) =>
      throw UnimplementedError('Supabase mode required');
  Future<void> cancelRequest(String requestId) async {}

  /// Recipient-confirmed settlement of a request (status → paid).
  /// Moves no money itself; the payer settles through the payment
  /// pipeline and the recipient marks paid afterwards. Default no-op
  /// keeps demo/offline compiling.
  Future<MoneyRequest?> markRequestPaid(
    String requestId, {
    String? reference,
  }) async =>
      null;
}

// ---------- Goals ----------

abstract class GoalRepository {
  const GoalRepository();
  List<Goal> all();

  // ---- Supabase-backed async contracts (defaults = sync mock data) ----
  Future<List<Goal>> fetchAll() async => all();
  Future<Goal> createGoal({
    required String name,
    required double target,
    DateTime? targetDate,
    String? category,
  }) =>
      throw UnimplementedError('Supabase mode required');
  Future<Goal> addSavings({
    required String goalId,
    required double amount,
    String? note,
    String? idempotencyKey,
  }) =>
      throw UnimplementedError('Supabase mode required');
  Future<Goal> editTarget({
    required String goalId,
    required double target,
  }) =>
      throw UnimplementedError('Supabase mode required');

  /// Owner-scoped delete. RLS + guard triggers allow removing the row;
  /// contributions cascade. Demo controllers remove locally instead.
  Future<void> deleteGoal({required String goalId}) =>
      throw UnimplementedError('Supabase mode required');
}

class MockGoalRepository extends GoalRepository {
  const MockGoalRepository();
  @override
  List<Goal> all() => const [
        Goal(
            id: 'g1',
            name: 'Laptop',
            current: 8000,
            target: 30000,
            targetDateLabel: 'Dec 31, 2025'),
        Goal(
            id: 'g2',
            name: 'Trip to Himalayas',
            current: 2500,
            target: 8000,
            targetDateLabel: 'May 15, 2026'),
        Goal(
            id: 'g3',
            name: 'Emergency Fund',
            current: 1000,
            target: 5000,
            targetDateLabel: null),
      ];
}

/// Pure-math planning helper (deterministic, no AI).
/// Extension point: replace with server-side projection later.
abstract final class GoalSimulationService {
  /// Whole days to finish at [perDay], given remaining amount.
  static int daysToFinish(double remaining, double perDay) {
    if (perDay <= 0) return -1;
    return (remaining / perDay).ceil();
  }
}
