// Agent domain: intents, pipeline states, structured responses.
//
// The UI renders AgentResponse — never raw LLM text. All financial
// numbers arrive inside typed fields produced by the deterministic finance
// engine; language/explanation is the only LLM-owned layer. This file has
// zero Flutter imports so the contract can be shared with backend/tool
// code later.

/// High-level Agent availability.
enum AgentStatus { ready, analyzing, offline, error }

/// Pipeline stages. The UI renders a different state for each — no fake
/// "thinking" animation. Stages map 1:1 to real async work in the
/// controller/repository (mock delays stand in for tool latency in demo).
enum AgentProcessingState {
  idle,
  submitting,
  loadingContext,
  runningTools,
  buildingResponse,
  verifyingResponse,
  success,
  error,
  offlineFallback,
}

/// Per-tool progress shown in the processing card.
enum ToolStepState { pending, active, done }

class ToolStep {
  final String tool;
  final String label;
  final ToolStepState state;
  const ToolStep(this.tool, this.label, [this.state = ToolStepState.pending]);

  ToolStep copyWith({ToolStepState? state}) =>
      ToolStep(tool, label, state ?? this.state);
}

/// What the user wants. Produced by [AgentRouter] (keyword rules today,
/// NLU/LLM later) or directly by quick-action taps.
enum AgentIntent {
  afford,
  safeToday,
  whyRunningOut,
  goalStatus,
  groupBalances,
  logExpense,
  splitExpense,
  paymentFailed,
  outOfScope,
  unknown,
}

/// Structured response payload. Exactly one [type] is set per response; the
/// renderer switches on it to pick a card widget.
enum AgentResponseType {
  text,
  purchaseSimulation,
  safeSpend,
  spendingBreakdown,
  goalProgress,
  expenseDraft,
  groupBalances,
  clarification,
  error,
  offlineFallback,
}

/// Explicit, non-vague action offered to the student. Write actions
/// ([saveExpense], [sendReminder]) always open a confirmation step first —
/// the controller never mutates data silently.
class AgentAction {
  final String type;
  final String label;
  const AgentAction(this.type, this.label);
}

/// Deterministic finance context consumed by Agent UI. Production source:
/// FinancialRepository + TransactionRepository + GoalRepository composed
/// server-side. Demo source: [MockAgentRepository].
class AgentSnapshot {
  final double available;
  final double safeToday;
  final double spentToday;
  final int daysTillAllowance;
  final String runOutLabel;
  final int healthScore;
  final String healthLabel;
  final String condition;

  /// stable | elevated | heavy | critical — drives greeting + tone.
  const AgentSnapshot({
    required this.available,
    required this.safeToday,
    required this.spentToday,
    required this.daysTillAllowance,
    required this.runOutLabel,
    required this.healthScore,
    required this.healthLabel,
    required this.condition,
  });

  double get safeRemaining => (safeToday - spentToday).clamp(0, 1e12);
}

class PurchaseSimulation {
  final String item;
  final double price;
  final String category;
  final double balanceBefore;
  final double safeBefore;
  final String runOutBefore;
  final double balanceAfter;
  final double safeAfter;
  final String runOutAfter;
  final String verdict;
  final String verdictText;
  final int goalDelayDays;
  const PurchaseSimulation({
    required this.item,
    required this.price,
    required this.category,
    required this.balanceBefore,
    required this.safeBefore,
    required this.runOutBefore,
    required this.balanceAfter,
    required this.safeAfter,
    required this.runOutAfter,
    required this.verdict,
    required this.verdictText,
    required this.goalDelayDays,
  });
}

class SpendingDriver {
  final String rank;
  final String title;
  final double amount;
  final String detail;
  const SpendingDriver(this.rank, this.title, this.amount, this.detail);
}

class OwedPerson {
  final String name;
  final int pendingCount;
  final double amount;
  const OwedPerson(this.name, this.pendingCount, this.amount);
}

class ExpenseDraft {
  final double total;
  final String title;
  final String whenLabel;
  final String category;
  final List<String> participants;
  final double yourShare;
  final Map<String, double> owesYou;
  const ExpenseDraft({
    required this.total,
    required this.title,
    required this.whenLabel,
    required this.category,
    required this.participants,
    required this.yourShare,
    required this.owesYou,
  });
}

class GoalStatus {
  final String name;
  final double target;
  final double saved;
  final int progressPct;
  final String projectedDate;
  final String paceNote;
  const GoalStatus({
    required this.name,
    required this.target,
    required this.saved,
    required this.progressPct,
    required this.projectedDate,
    required this.paceNote,
  });

  double get remaining => (target - saved).clamp(0, 1e12);
}

/// Engine-verified safe-spend figures backing the safe-spend card.
/// Always populated by the repository for safeSpend responses.
class SafeSpendFigures {
  final double spent;
  final double safe;
  const SafeSpendFigures({required this.spent, required this.safe});

  double get remaining => (safe - spent).clamp(0, 1e12);
  double get progress => safe <= 0 ? 0 : (spent / safe).clamp(0, 1);
}

class AgentResponse {
  final String version;
  final AgentResponseType type;
  final String headline;
  final String text;

  // Optional payloads — only the ones matching [type] are set.
  final PurchaseSimulation? simulation;
  final List<SpendingDriver>? drivers;
  final String? biggestLever;
  final GoalStatus? goal;
  final ExpenseDraft? draft;
  final SafeSpendFigures? safeSpend;
  final List<OwedPerson>? owedToYou;
  final List<OwedPerson>? youOwe;
  final List<String>? options;

  final List<AgentAction> actions;
  final List<String> usedTools;
  final List<String> evidence;

  const AgentResponse({
    this.version = '1.0',
    required this.type,
    required this.headline,
    required this.text,
    this.simulation,
    this.drivers,
    this.biggestLever,
    this.goal,
    this.draft,
    this.safeSpend,
    this.owedToYou,
    this.youOwe,
    this.options,
    this.actions = const [],
    this.usedTools = const [],
    this.evidence = const [],
  });

  /// Language-layer swap only: card payloads (all engine numbers) are
  /// never touched — only verified headline/text may be replaced.
  AgentResponse copyWith({String? headline, String? text}) =>
      AgentResponse(
        version: version,
        type: type,
        headline: headline ?? this.headline,
        text: text ?? this.text,
        simulation: simulation,
        drivers: drivers,
        biggestLever: biggestLever,
        goal: goal,
        draft: draft,
        safeSpend: safeSpend,
        owedToYou: owedToYou,
        youOwe: youOwe,
        options: options,
        actions: actions,
        usedTools: usedTools,
        evidence: evidence,
      );
}

enum AgentRole { user, agent }

class AgentMessage {
  final AgentRole role;
  final String text;
  final AgentResponse? response;
  final bool confirmed;

  /// Snapshot of tool steps for a completed turn (lets history show
  /// what ran without re-animating).
  final List<String>? completedTools;
  const AgentMessage.user(this.text)
      : role = AgentRole.user,
        response = null,
        confirmed = false,
        completedTools = null;
  const AgentMessage.agent({
    required this.text,
    this.response,
    this.confirmed = false,
    this.completedTools,
  }) : role = AgentRole.agent;
}
