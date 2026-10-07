class StudentProfile {
  final String fullName;
  final String college;
  final String course;
  final String academicYear;
  final String livingSituation;
  const StudentProfile({
    required this.fullName,
    required this.college,
    required this.course,
    required this.academicYear,
    required this.livingSituation,
  });
}

class FinancialProfile {
  final double monthlyIncome;
  final double fixedCommitments;
  final double savingsTarget;
  final double currentBalance;

  /// Day of month the allowance arrives (1–28). Drives the engine's
  /// recalculation window. Defaults to the 1st; never edits ledger truth.
  final int allowanceDay;
  const FinancialProfile({
    required this.monthlyIncome,
    required this.fixedCommitments,
    required this.savingsTarget,
    required this.currentBalance,
    this.allowanceDay = 1,
  });

  double get flexibleMoney =>
      (monthlyIncome - fixedCommitments - savingsTarget)
          .clamp(0, double.infinity);
}

class FinancialSnapshot {
  final double availableBalance;
  final double balanceDeltaPct;
  final double safeToSpendToday;
  final String projectedRunOutLabel;
  final String projectedRunOutSub;
  final bool heavySpending;
  final double heavySpentToday;
  final double heavyMultiplier;
  final int wellnessScore;
  final int budgetScore;
  final int savingsScore;
  final int stabilityScore;
  final int bufferScore;
  const FinancialSnapshot({
    required this.availableBalance,
    required this.balanceDeltaPct,
    required this.safeToSpendToday,
    required this.projectedRunOutLabel,
    required this.projectedRunOutSub,
    required this.heavySpending,
    required this.heavySpentToday,
    required this.heavyMultiplier,
    required this.wellnessScore,
    required this.budgetScore,
    required this.savingsScore,
    required this.stabilityScore,
    required this.bufferScore,
  });
}

class Txn {
  final String title;
  final String subtitle;
  final double amount; // negative = spent, positive = received
  final String avatarLabel;
  final bool isCredit;
  const Txn({
    required this.title,
    required this.subtitle,
    required this.amount,
    required this.avatarLabel,
    required this.isCredit,
  });
}

class Contact {
  final String name;
  final String initials;
  const Contact({required this.name, required this.initials});
}

// ---------- Activity & Goals domain (Supabase-ready) ----------

/// Rich transaction used by Activity timeline + detail.
/// Maps to a future `transactions` table (RLS by owner).
class ActivityTxn {
  final String id;
  final String title;
  final String category; // Food, Transport, Shopping, Education, Utilities, Other
  final String dayGroup; // Today, Yesterday
  final String timeLabel; // 1:42 PM
  final double amount; // negative = spent, positive = received
  final bool isCredit;
  final String method;
  final String reference;
  final double balanceAfter;
  final double safeAfter;

  /// Ledger lifecycle state: completed | pending | failed | cancelled.
  /// Failed/cancelled rows are history only — never successful movement.
  final String status;
  const ActivityTxn({
    required this.id,
    required this.title,
    required this.category,
    required this.dayGroup,
    required this.timeLabel,
    required this.amount,
    required this.isCredit,
    this.method = 'Studentpe',
    required this.reference,
    required this.balanceAfter,
    required this.safeAfter,
    this.status = 'completed',
  });

  String get subtitle => '$category · $dayGroup, $timeLabel';
}

class SplitParticipant {
  final String name;
  final double share;
  final bool settled;
  const SplitParticipant({
    required this.name,
    required this.share,
    this.settled = false,
  });
}

/// Expense group (shared-expense group). Owner creates; members read via
/// RLS; membership changes go through the `add_group_member` RPC.
class ExpenseGroup {
  final String id;
  final String name;
  final String? description;
  final String? ownerId;
  const ExpenseGroup({
    required this.id,
    required this.name,
    this.description,
    this.ownerId,
  });
}

/// Group membership row. Display names are intentionally absent: profiles
/// are owner-readable only, so other members render as truncated ids.
class GroupMember {
  final String groupId;
  final String userId;
  final String role; // owner | admin | member
  const GroupMember({
    required this.groupId,
    required this.userId,
    this.role = 'member',
  });

  bool get isOwnerOrAdmin => role == 'owner' || role == 'admin';
}

/// Group/shared expense. Maps to future `splits` + `split_participants`.
class SplitExpense {
  final String id;
  final String title;
  final double total;
  final double paidByYou;
  final double yourShare;
  final List<SplitParticipant> participants;

  /// Owning group when loaded from the backend; null for legacy fixtures.
  final String? groupId;
  const SplitExpense({
    required this.id,
    required this.title,
    required this.total,
    required this.paidByYou,
    required this.yourShare,
    required this.participants,
    this.groupId,
  });

  int get pendingCount => participants.where((p) => !p.settled).length;
  double get toSettle => (total - yourShare).clamp(0, 1e9);
}

/// Money owed between people. Maps to future `debts` table.
class DebtEntry {
  final String id;
  final String person;
  final double amount;
  final bool owedToYou; // true = they owe you, false = you owe them
  final String? dueLabel;
  const DebtEntry({
    required this.id,
    required this.person,
    required this.amount,
    required this.owedToYou,
    this.dueLabel,
  });
}

/// Savings goal. Maps to future `goals` + `goal_contributions`.
class Goal {
  final String id;
  final String name;
  final double current;
  final double target;
  final String? targetDateLabel;
  final String iconName;
  const Goal({
    required this.id,
    required this.name,
    required this.current,
    required this.target,
    this.targetDateLabel,
    this.iconName = 'savings',
  });

  double get progress => target <= 0 ? 0 : (current / target).clamp(0, 1);
  int get progressPct => (progress * 100).round();
  double get remaining => (target - current).clamp(0, 1e12);
}

enum AuthStatus {
  unauthenticated,
  sendingOtp,
  otpSent,
  verifyingOtp,
  authenticated,
  profileIncomplete,
  creatingProfile,
  settingFinancialBaseline,
  ready,
  error,
}

enum PaymentStatus { idle, preview, processing, success, failure }
