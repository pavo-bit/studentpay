import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'engines.dart';
import '../../features/shared/models.dart';
import '../../features/shared/repositories.dart';
import '../../core/utils/formatters.dart';
import '../sync/finance_cache.dart';

/// Deterministic, in-memory financial state for the prototype.
///
/// RULE (§62): widgets never author financial numbers. Every balance,
/// safe-to-spend, runway, wellness and alert value on Home/Pay/Activity/Goals
/// originates here (mock mode) or from Supabase repositories (prod mode).
/// The Agent may explain these numbers but never produces them.
///
/// Mutations are the ONLY way state changes:
///   payment → transaction → safe/runway/goal-impact recalculated → notify.
class FinanceEngine extends ChangeNotifier {
  double balance;
  double safeToday;
  double spentToday;
  double normalDaily;
  double monthSpent;
  double monthReceived;
  double savedThisMonth;
  DateTime runway;
  DateTime nextAllowance;
  int budgetScore;
  int savingsScore;
  int stabilityScore;
  int bufferScore;
  final List<ActivityTxn> freshTxns = [];

  FinanceEngine({
    this.balance = 4250,
    this.safeToday = 233,
    this.spentToday = 850,
    this.normalDaily = 340,
    this.monthSpent = 7750,
    this.monthReceived = 12000,
    this.savedThisMonth = 0,
    DateTime? runway,
    DateTime? nextAllowance,
    this.budgetScore = 82,
    this.savingsScore = 71,
    this.stabilityScore = 73,
    this.bufferScore = 76,
  })  : runway = runway ?? DateTime.now().add(const Duration(days: 12)),
        nextAllowance =
            nextAllowance ?? DateTime.now().add(const Duration(days: 25));

  factory FinanceEngine.fromMocks() {
    const fin = MockFinancialRepository();
    final s = fin.snapshot();
    return FinanceEngine(
      balance: s.availableBalance,
      safeToday: s.safeToSpendToday,
      spentToday: s.heavySpentToday,
      normalDaily: s.heavySpentToday / s.heavyMultiplier,
      budgetScore: s.budgetScore,
      savingsScore: s.savingsScore,
      stabilityScore: s.stabilityScore,
      bufferScore: s.bufferScore,
    );
  }

  /// Backend truth adoption (Supabase mode only): replaces the locally
  /// seeded opening balance with the authoritative wallet balance, then
  /// notifies once. Never called in demo mode; never writes anything back
  /// to the backend — seeding is strictly a read path. Projections
  /// (safe/runway/scores) keep evolving from ledger events afterwards.
  bool _seededFromBackend = false;
  bool get seededFromBackend => _seededFromBackend;

  void seedAuthoritative({required double balance}) {
    this.balance = balance;
    _seededFromBackend = true;
    notifyListeners();
  }

  // ---------- derived state ----------

  bool get heavySpending => spentToday >= normalDaily * 1.5;
  double get paceMultiplier =>
      normalDaily <= 0 ? 1 : spentToday / normalDaily;

  /// Stable | Elevated | Heavy | Critical — never color-alone.
  String get mood {
    if (balance <= safeToday || _daysToRunway <= 2) return 'Critical';
    if (heavySpending) return 'Heavy';
    if (spentToday > normalDaily) return 'Elevated';
    return 'Stable';
  }

  String get moodMessage {
    switch (mood) {
      case 'Critical':
        return 'Your current pace may leave you short before your next allowance.';
      case 'Heavy':
        return 'You\'ve had a heavier spending day. Let\'s see what changed.';
      case 'Elevated':
        return 'Your spending is a little higher than usual.';
      case 'Stable':
      default:
        return 'Your money is looking stable this week.';
    }
  }

  int get _daysToRunway =>
      runway.difference(DateTime.now()).inDays.clamp(0, 366);

  String get runwayLabel => '${runway.day} ${_mon(runway.month)}';

  int get wellnessScore =>
      ((budgetScore + savingsScore + stabilityScore + bufferScore) / 4)
          .round();

  double get safePacePerDay {
    final days = nextAllowance.difference(DateTime.now()).inDays + 1;
    if (days <= 0) return 0;
    return (balance / days);
  }

  FinancialSnapshot get snapshot => FinancialSnapshot(
        availableBalance: balance,
        balanceDeltaPct: 12,
        safeToSpendToday: safeToday,
        projectedRunOutLabel: runwayLabel,
        projectedRunOutSub: '$_daysToRunway days before month end',
        heavySpending: heavySpending,
        heavySpentToday: spentToday,
        heavyMultiplier: paceMultiplier,
        wellnessScore: wellnessScore,
        budgetScore: budgetScore,
        savingsScore: savingsScore,
        stabilityScore: stabilityScore,
        bufferScore: bufferScore,
      );

  /// Authoritative hydration: overwrites every field from a persisted or
  /// server snapshot (server wins on conflict) and notifies once.
  /// The ONLY sanctioned bulk-write path for boot/sync/logout flows.
  void hydrate({
    required double balance,
    required double safeToday,
    required double spentToday,
    required double normalDaily,
    required double monthSpent,
    required double monthReceived,
    required double savedThisMonth,
    required DateTime runway,
    required DateTime nextAllowance,
    required int budgetScore,
    required int savingsScore,
    required int stabilityScore,
    required int bufferScore,
    required List<ActivityTxn> freshTxns,
  }) {
    this.balance = balance;
    this.safeToday = safeToday;
    this.spentToday = spentToday;
    this.normalDaily = normalDaily;
    this.monthSpent = monthSpent;
    this.monthReceived = monthReceived;
    this.savedThisMonth = savedThisMonth;
    this.runway = runway;
    this.nextAllowance = nextAllowance;
    this.budgetScore = budgetScore.clamp(0, 100);
    this.savingsScore = savingsScore.clamp(0, 100);
    this.stabilityScore = stabilityScore.clamp(0, 100);
    this.bufferScore = bufferScore.clamp(0, 100);
    this.freshTxns
      ..clear()
      ..addAll(freshTxns);
    notifyListeners();
  }

  /// Current numeric state as a cacheable snapshot (no secrets).
  WalletSnapshot walletSnapshot() => WalletSnapshot(
        balance: balance,
        safeToday: safeToday,
        spentToday: spentToday,
        normalDaily: normalDaily,
        monthSpent: monthSpent,
        monthReceived: monthReceived,
        savedThisMonth: savedThisMonth,
        runway: runway,
        nextAllowance: nextAllowance,
        budgetScore: budgetScore,
        savingsScore: savingsScore,
        stabilityScore: stabilityScore,
        bufferScore: bufferScore,
      );

  /// Resets all state from [other] (logout isolation). Notifies once.
  void replaceWith(FinanceEngine other) {
    hydrate(
      balance: other.balance,
      safeToday: other.safeToday,
      spentToday: other.spentToday,
      normalDaily: other.normalDaily,
      monthSpent: other.monthSpent,
      monthReceived: other.monthReceived,
      savedThisMonth: other.savedThisMonth,
      runway: other.runway,
      nextAllowance: other.nextAllowance,
      budgetScore: other.budgetScore,
      savingsScore: other.savingsScore,
      stabilityScore: other.stabilityScore,
      bufferScore: other.bufferScore,
      freshTxns: other.freshTxns,
    );
  }

  // ---------- mutations (each notifies once) ----------

  ActivityTxn recordPayment({
    required String merchant,
    required double amount,
    String category = 'Food',
  }) {
    final overshoot = amount > safeToday;
    balance = (balance - amount).clamp(0, 1e12);
    safeToday = (safeToday - amount).clamp(0, 1e12);
    spentToday += amount;
    monthSpent += amount;
    if (overshoot) budgetScore = (budgetScore - 2).clamp(0, 100);
    final days = (amount / (normalDaily <= 0 ? 1 : normalDaily)).floor();
    runway = runway.subtract(Duration(days: days));
    final txn = ActivityTxn(
      id: 'e${DateTime.now().millisecondsSinceEpoch}',
      title: merchant,
      category: category,
      dayGroup: 'Today',
      timeLabel: _nowLabel(),
      amount: -amount,
      isCredit: false,
      reference: 'SP-${DateTime.now().millisecondsSinceEpoch % 100000000}',
      balanceAfter: balance,
      safeAfter: safeToday,
    );
    freshTxns.insert(0, txn);
    notifyListeners();
    return txn;
  }

  void recordTopUp({required double amount, String source = 'Allowance'}) {
    balance += amount;
    safeToday += amount;
    monthReceived += amount;
    bufferScore = (bufferScore + 1).clamp(0, 100);
    freshTxns.insert(
      0,
      ActivityTxn(
        id: 'e${DateTime.now().millisecondsSinceEpoch}',
        title: source,
        category: 'Received',
        dayGroup: 'Today',
        timeLabel: _nowLabel(),
        amount: amount,
        isCredit: true,
        reference:
            'SP-${DateTime.now().millisecondsSinceEpoch % 100000000}',
        balanceAfter: balance,
        safeAfter: safeToday,
      ),
    );
    notifyListeners();
  }

  void recordGoalContribution({required double amount}) {
    balance = (balance - amount).clamp(0, 1e12);
    safeToday = (safeToday - amount).clamp(0, 1e12);
    savedThisMonth += amount;
    savingsScore = (savingsScore + 1).clamp(0, 100);
    notifyListeners();
  }

  /// Records a settlement transfer and returns its ledger transaction.
  /// Exactly one balance movement per call: callers must not ALSO route
  /// the same money through [recordPayment] (see PaymentService.settleDebt).
  ActivityTxn recordSettlement(
      {required double amount,
      required bool youPay,
      String person = ''}) {
    if (youPay) {
      balance = (balance - amount).clamp(0, 1e12);
      safeToday = (safeToday - amount).clamp(0, 1e12);
    } else {
      balance += amount;
    }
    stabilityScore = (stabilityScore + 1).clamp(0, 100);
    final txn = ActivityTxn(
      id: 'stl_${DateTime.now().millisecondsSinceEpoch}',
      title: person.isEmpty
          ? 'Settlement'
          : (youPay ? 'Paid $person' : 'Received from $person'),
      category: 'Settlement',
      dayGroup: 'Today',
      timeLabel: _nowLabel(),
      amount: youPay ? -amount : amount,
      isCredit: !youPay,
      reference:
          'SP-STL-${DateTime.now().millisecondsSinceEpoch % 100000000}',
      balanceAfter: balance,
      safeAfter: safeToday,
    );
    freshTxns.insert(0, txn);
    notifyListeners();
    return txn;
  }

  // ---------- impact previews (pure, no mutation) ----------
  ({double afterBalance, double afterSafe, DateTime afterRunway}) preview(
      double amount) {
    // Burn-basis shift shared with SimulationEngine's date arithmetic;
    // the simulation itself uses the safe-room basis (see engines.dart).
    final days = RunwayEngine.shiftDays(
        amount, normalDaily <= 0 ? 1 : normalDaily,
        roundUp: false);
    return (
      afterBalance: (balance - amount).clamp(0, 1e12),
      afterSafe: (safeToday - amount).clamp(0, 1e12),
      afterRunway: RunwayEngine.applyShift(runway, days),
    );
  }

  /// Recalculates derived state from edited financial INPUTS
  /// (allowance, fixed costs, savings target, allowance day).
  ///
  /// Boundary (§10/§24): [p.currentBalance] is IGNORED — ledger truth
  /// comes from recorded payments/top-ups, never from preferences.
  /// Only [safeToday] and [runway] are recomputed, via [BudgetEngine]
  /// and [RunwayEngine]; scores keep evolving through ledger events.
  /// Single notify → Home re-renders with the new values.
  void applyFinancialProfile(FinancialProfile p, {DateTime? today}) {
    final now = today ?? DateTime.now();
    final next = _nextAllowance(now, p.allowanceDay);
    final daysLeft =
        max(1, RunwayEngine.daysUntil(now, next));
    final reserve = max(0.0, p.savingsTarget - savedThisMonth);
    final plan = BudgetEngine.plan(BudgetInput(
      balance: balance,
      fixedCommitments: p.fixedCommitments,
      plannedAllocations: 0,
      savingsCommitment: reserve,
      remainingDays: daysLeft,
    ));
    safeToday = plan.safeDaily.clamp(0, balance);
    runway = RunwayEngine.project(
      balance: balance,
      dailyBurn: max(1.0, normalDaily),
      today: now,
    ).runOut;
    notifyListeners();
  }

  static DateTime _nextAllowance(DateTime now, int allowanceDay) {
    final d = allowanceDay.clamp(1, 28);
    if (now.day < d) return DateTime(now.year, now.month, d);
    final nx = DateTime(now.year, now.month + 1, 1);
    return DateTime(nx.year, nx.month, d);
  }

  /// Public clock label for receipts/logs.
  static String nowLabel() => _nowLabel();

  static String _nowLabel() {    final n = DateTime.now();
    final h = n.hour % 12 == 0 ? 12 : n.hour % 12;
    final ap = n.hour >= 12 ? 'PM' : 'AM';
    return '$h:${n.minute.toString().padLeft(2, '0')} $ap';
  }

  static String _mon(int m) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m.clamp(1, 12)];
}

class FinanceScope extends InheritedNotifier<FinanceEngine> {
  const FinanceScope({
    super.key,
    required FinanceEngine engine,
    required super.child,
  }) : super(notifier: engine);

  static FinanceEngine? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FinanceScope>()?.notifier;
}

/// Human summary for tests/logs — never shown raw to users.
String financeSummary(FinanceEngine e) =>
    'balance=${inr(e.balance)} safe=${inr(e.safeToday)} mood=${e.mood}';
