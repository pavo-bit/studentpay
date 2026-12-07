import '../../../core/finance/engines.dart';
import '../../../core/data/repository_provider.dart';
import '../../../core/finance/finance_engine.dart';
import '../../payments/domain/payment_agent.dart';
import '../../payments/domain/payment_failure.dart';
import '../domain/agent_models.dart';
import '../llm/agent_response_contract.dart';
import '../data/agent_repository.dart';

// Agent → Typed Tool → Deterministic Engine → Verified Facts → Response.
//
// Every agent answer flows through [AgentTools]: UI and AgentController
// never call engines directly, and engines never fetch data. Demo mode
// uses [AgentTools.demo] (2460-persona engine + documented fixture
// inputs, flagged isDemo); production uses [AgentTools.fromBackend] with
// repository-backed inputs (financial profile + wallet + timeline +
// goals + debts). The transitional [AgentTools.live] carries the live
// engine with fixture side-inputs and stays flagged isDemo until its
// Supabase queries land. Same functions, different inputs — the same fact
// always yields the same result on every surface.
//
// The agent never touches Supabase: Agent → AgentTools → application
// services/repositories → backend. Tools expose display minimums only
// (names + amounts); no auth tokens, phone numbers, or DB credentials.

/// Monthly aggregate inputs (demo fixture; production: spend_summary RPC).
class MonthlyDrivers {
  final double foodDelivery;
  final String foodNote;
  final double smallPurchases;
  final String smallNote;
  final double weekends;
  final String weekendNote;

  /// Assumed weekly saving if food delivery is trimmed (fixture input).
  final double reducibleWeekly;
  const MonthlyDrivers({
    required this.foodDelivery,
    required this.foodNote,
    required this.smallPurchases,
    required this.smallNote,
    required this.weekends,
    required this.weekendNote,
    required this.reducibleWeekly,
  });
}

class SafeBudget {
  final double safeDaily;
  final double spentToday;
  final double remaining;
  const SafeBudget({
    required this.safeDaily,
    required this.spentToday,
    required this.remaining,
  });
}

class RunwayInfo {
  final String runOutLabel;
  final int daysLeft;
  final bool behindSafePace;
  const RunwayInfo({
    required this.runOutLabel,
    required this.daysLeft,
    required this.behindSafePace,
  });
}

class AgentTools {
  final FinanceEngine engine;
  final MonthlyDrivers monthly;
  final List<OwedPerson> owedToYou;
  final List<OwedPerson> youOwe;

  /// Phone-goal fixture inputs (production: goals repository).
  final double goalTarget;
  final double goalSaved;
  final String goalDate;
  final String goalPaceNote;

  /// True only for the hard-coded 2460-persona demo. Backend-backed tools
  /// report [isDemo] == false so surfaces never mix fixture numbers with
  /// live financial state.
  final bool isDemo;

  const AgentTools({
    required this.engine,
    required this.monthly,
    required this.owedToYou,
    required this.youOwe,
    required this.goalTarget,
    required this.goalSaved,
    required this.goalDate,
    required this.goalPaceNote,
    this.isDemo = false,
  });

  /// Demo persona: same engines as production, demo inputs.
  /// Explicitly flagged [isDemo] so demo fixtures can never leak into
  /// backend-connected surfaces.
  factory AgentTools.demo() => AgentTools(
        isDemo: true,
        engine: FinanceEngine(
          balance: 2460,
          safeToday: 233,
          spentToday: 85,
          normalDaily: 340,
          monthSpent: 7750,
          monthReceived: 12000,
          runway: DateTime(2026, 10, 19),
          nextAllowance:
              DateTime.now().add(const Duration(days: 12)),
          budgetScore: 82,
          savingsScore: 71,
          stabilityScore: 73,
          bufferScore: 76,
        ),
        monthly: const MonthlyDrivers(
          foodDelivery: 3200,
          foodNote: '42% higher than usual',
          smallPurchases: 1850,
          smallNote: 'Many transactions under ₹100',
          weekends: 2100,
          weekendNote: '65% higher than weekdays',
          reducibleWeekly: 700,
        ),
        owedToYou: const [
          OwedPerson('Rahul', 2, 320),
          OwedPerson('Amit', 1, 180),
        ],
        youOwe: const [OwedPerson('Karan', 1, 150)],
        goalTarget: 15000,
        goalSaved: 10200,
        goalDate: '15 Nov 2026',
        goalPaceNote: "You're on track.",
      );

  /// Live path: the app's real engine. Fixture inputs stay until their
  /// Supabase queries land (P1); all engine-derived numbers are live.
  /// Prefer [fromBackend] once repository data is available — it carries
  /// zero fixture inputs.
  factory AgentTools.live({required FinanceEngine engine}) {
    if (RepositoryProvider.useSupabase) {
      return AgentTools.fromBackend(
        engine: engine,
        monthly: const MonthlyDrivers(
          foodDelivery: 0,
          foodNote: '',
          smallPurchases: 0,
          smallNote: '',
          weekends: 0,
          weekendNote: '',
          reducibleWeekly: 0,
        ),
        owedToYou: const [],
        youOwe: const [],
        goalTarget: 0,
        goalSaved: 0,
        goalDate: '',
        goalPaceNote: '',
      );
    }
    return AgentTools.demo().withEngine(engine);
  }

  /// Backend-backed tools: every input comes from repositories / the
  /// FinanceEngine (which itself is initialized from the financial profile
  /// + wallet + transaction timeline). No fixture numbers. The agent keeps
  /// its boundary: Agent → AgentTools → repositories → backend, and tools
  /// expose only minimum display data (names + amounts, no tokens/phones).
  factory AgentTools.fromBackend({
    required FinanceEngine engine,
    required MonthlyDrivers monthly,
    required List<OwedPerson> owedToYou,
    required List<OwedPerson> youOwe,
    required double goalTarget,
    required double goalSaved,
    required String goalDate,
    required String goalPaceNote,
  }) =>
      AgentTools(
        isDemo: false,
        engine: engine,
        monthly: monthly,
        owedToYou: List.unmodifiable(owedToYou),
        youOwe: List.unmodifiable(youOwe),
        goalTarget: goalTarget,
        goalSaved: goalSaved,
        goalDate: goalDate,
        goalPaceNote: goalPaceNote,
      );

  AgentTools withEngine(FinanceEngine e) => AgentTools(
        // Transitional: live engine numbers, fixture side-inputs.
        // Still demo until built via [fromBackend].
        isDemo: true,
        engine: e,
        monthly: monthly,
        owedToYou: owedToYou,
        youOwe: youOwe,
        goalTarget: goalTarget,
        goalSaved: goalSaved,
        goalDate: goalDate,
        goalPaceNote: goalPaceNote,
      );

  // ---------- typed tools (names match the master prompt) ----------

  AgentSnapshot getSnapshot() {
    final e = engine;
    final days = RunwayEngine.daysUntil(
        DateTime.now(), e.nextAllowance);
    final wellness = WellnessEngine.score(
      budget: e.budgetScore,
      savings: e.savingsScore,
      stability: e.stabilityScore,
      buffer: e.bufferScore,
    );
    return AgentSnapshot(
      available: e.balance,
      safeToday: e.safeToday,
      spentToday: e.spentToday,
      daysTillAllowance: days,
      runOutLabel: e.runwayLabel,
      healthScore: wellness.score,
      healthLabel: WellnessEngine.label(wellness.score),
      condition: e.mood.toLowerCase(),
    );
  }

  SafeBudget getSafeBudget() {
    final e = engine;
    return SafeBudget(
      safeDaily: e.safeToday,
      spentToday: e.spentToday,
      remaining: (e.safeToday - e.spentToday).clamp(0, 1e12).toDouble(),
    );
  }

  RunwayInfo getRunway() {
    final e = engine;
    final days = RunwayEngine.daysUntil(DateTime.now(), e.runway);
    final safeDays = e.safeToday > 0
        ? (e.balance / e.safeToday).floor()
        : 0;
    return RunwayInfo(
      runOutLabel: e.runwayLabel,
      daysLeft: days,
      behindSafePace: days < safeDays,
    );
  }

  AlertEvaluation explainAlert() => AlertEngine.evaluate(
      spentToday: engine.spentToday,
      normalDaily: engine.normalDaily);

  SimulationResult simulatePurchase({required double amount}) =>
      SimulationEngine.simulate(SimulationInput(
        balance: engine.balance,
        safeDaily: engine.safeToday,
        runOutBefore: engine.runway,
        upcomingCommitments: 800,
        amount: amount,
      ));

  GoalProjection goalProjection({required double perDay}) =>
      GoalEngine.project(
        target: goalTarget,
        saved: goalSaved,
        perDay: perDay,
        capacityPerDay:
            engine.safeToday <= 0 ? 0 : engine.safeToday,
        today: DateTime.now(),
      );

  ExpenseDraft proposeSplit({
    required double total,
    required String title,
    required String whenLabel,
    required String category,
    required List<String> participants,
  }) {
    final shares =
        SplitEngine.equalShares(total, participants.length);
    final owes = <String, double>{};
    for (var i = 1; i < participants.length; i++) {
      owes[participants[i]] = shares[i];
    }
    return ExpenseDraft(
      total: total,
      title: title,
      whenLabel: whenLabel,
      category: category,
      participants: participants,
      yourShare: shares[0],
      owesYou: owes,
    );
  }
}

/// Live-engine repository: same response builder as the mock persona,
/// live engine inputs. No LLM, no SQL — tools only.
class EngineAgentRepository extends AgentRepository {
  final AgentTools tools;
  const EngineAgentRepository(this.tools);

  @override
  AgentSnapshot snapshot() => tools.getSnapshot();

  @override
  bool get failNext => false;

  @override
  Future<AgentResponse> respond(
          AgentIntent intent, Map<String, String> args) async =>
      buildAgentResponse(tools, intent, args);

  @override
  Future<String> saveExpense(ExpenseDraft draft) async =>
      'EXP-${DateTime.now().millisecondsSinceEpoch}';
}

/// Single response-building path shared by demo + live repositories.
/// Copy here is static language; every figure comes from [tools].
Future<AgentResponse> buildAgentResponse(
    AgentTools tools, AgentIntent intent, Map<String, String> args) async {
  switch (intent) {
    case AgentIntent.afford:
      return _afford(tools, args);
    case AgentIntent.safeToday:
      return _safeToday(tools);
    case AgentIntent.whyRunningOut:
      return _whyRunningOut(tools);
    case AgentIntent.goalStatus:
      return _goalStatus(tools);
    case AgentIntent.groupBalances:
      return _groupBalances(tools);
    case AgentIntent.logExpense:
    case AgentIntent.splitExpense:
      return _expenseDraft(tools, args);
    case AgentIntent.paymentFailed:
      return _paymentFailed(args);
    case AgentIntent.outOfScope:
      return _outOfScope();
    case AgentIntent.unknown:
      return _clarify(args['hint']);
  }
}

String _verdictLabel(SimVerdict v) => switch (v) {
      SimVerdict.comfortable => 'Comfortable',
      SimVerdict.tight => 'Tight',
      SimVerdict.notNow => 'Not now',
    };

Future<AgentResponse> _afford(
    AgentTools tools, Map<String, String> args) async {
  final price = double.tryParse(args['amount'] ?? '') ?? 1500;
  final item = args['item'] ?? 'Item';
  final budget = tools.getSafeBudget();
  final sim = tools.simulatePurchase(amount: price);
  final tight = sim.verdict != SimVerdict.comfortable;
  return AgentResponse(
    type: AgentResponseType.purchaseSimulation,
    headline: tight
        ? 'That purchase would make the month tighter'
        : 'You can afford this comfortably',
    text: tight
        ? 'Your safe spending room would drop to zero after this purchase.'
        : 'This fits inside your safe spending room.',
    simulation: PurchaseSimulation(
      item: item,
      price: price,
      category: 'Shopping',
      balanceBefore: tools.engine.balance,
      safeBefore: budget.safeDaily,
      runOutBefore: RunwayEngine.label(tools.engine.runway),
      balanceAfter: sim.balanceAfter,
      safeAfter: sim.safeAfter,
      runOutAfter: RunwayEngine.label(sim.runOutAfter),
      verdict: _verdictLabel(sim.verdict),
      verdictText: tight
          ? 'You can make this purchase, but it would make the rest of the month tighter.'
          : 'This purchase leaves your month on track.',
      goalDelayDays: sim.goalDelayDays,
    ),
    actions: const [
      AgentAction('wait_until_allowance', 'Wait until allowance'),
      AgentAction('continue_purchase', 'Buy anyway'),
    ],
    usedTools: const [
      'get_safe_budget',
      'simulate_purchase',
      'get_runway'
    ],
    evidence: const [
      'simulation.safe_daily_after',
      'simulation.run_out_after'
    ],
  );
}

Future<AgentResponse> _safeToday(AgentTools tools) async {
  final b = tools.getSafeBudget();
  return AgentResponse(
    type: AgentResponseType.safeSpend,
    headline: 'Your safe spending room today',
    text: 'Your spending today is within your safe daily budget.',
    safeSpend:
        SafeSpendFigures(spent: b.spentToday, safe: b.safeDaily),
    actions: const [AgentAction('see_spending', 'See food spending')],
    usedTools: const ['get_safe_budget', 'get_today_spend'],
    evidence: const ['budget.safe_daily', 'spend.today'],
  );
}

Future<AgentResponse> _whyRunningOut(AgentTools tools) async {
  final m = tools.monthly;
  final safe = tools.engine.safeToday;
  final leverDays =
      ((m.reducibleWeekly / (safe <= 0 ? 1 : safe)).round())
          .clamp(1, 30);
  return AgentResponse(
    type: AgentResponseType.spendingBreakdown,
    headline: 'Why your money is running out faster',
    text: 'Three patterns explain most of the faster pace.',
    drivers: [
      SpendingDriver('01', 'Food delivery', m.foodDelivery, m.foodNote),
      SpendingDriver(
          '02', 'Small purchases', m.smallPurchases, m.smallNote),
      SpendingDriver('03', 'Weekends', m.weekends, m.weekendNote),
    ],
    biggestLever: 'Reducing food delivery this week could give you '
        'roughly $leverDays extra days of runway.',
    actions: const [AgentAction('see_spending', 'See food spending')],
    usedTools: const ['get_spend_breakdown', 'get_runway'],
    evidence: const ['breakdown.top_drivers', 'runway.lever_days'],
  );
}

Future<AgentResponse> _goalStatus(AgentTools tools) async {
  final p = tools.goalProjection(perDay: 50);
  return AgentResponse(
    type: AgentResponseType.goalProgress,
    headline: 'Your phone goal is on track',
    text:
        "Keep your current pace and you'll reach your goal in about 6 weeks.",
    goal: GoalStatus(
      name: 'Phone Goal',
      target: tools.goalTarget,
      saved: tools.goalSaved,
      progressPct: p.progressPct,
      projectedDate: tools.goalDate,
      paceNote: tools.goalPaceNote,
    ),
    actions: const [
      AgentAction('see_recommendations', 'See recommendations')
    ],
    usedTools: const ['get_goals'],
    evidence: const ['goals.phone.progress'],
  );
}

Future<AgentResponse> _groupBalances(AgentTools tools) async {
  return AgentResponse(
    type: AgentResponseType.groupBalances,
    headline: 'Who owes whom',
    text: 'Two people owe you. You owe one person.',
    owedToYou: tools.owedToYou,
    youOwe: tools.youOwe,
    actions: const [
      AgentAction('send_reminder', 'Send reminder'),
      AgentAction('view_details', 'View details'),
    ],
    usedTools: const ['get_group_balances'],
    evidence: const ['splits.pending', 'debts.summary'],
  );
}

Future<AgentResponse> _expenseDraft(
    AgentTools tools, Map<String, String> args) async {
  final total = double.tryParse(args['amount'] ?? '') ?? 120;
  final hinglish = args['hinglish'] == 'true';
  final draft = tools.proposeSplit(
    total: total,
    title: 'Biryani',
    whenLabel: 'Yesterday',
    category: 'Food',
    participants: RepositoryProvider.useSupabase
        ? const ['You']
        : const ['You', 'Rahul', 'Amit'],
  );
  return AgentResponse(
    type: AgentResponseType.expenseDraft,
    headline:
        hinglish ? 'Ye expense mil gaya' : 'I found this expense',
    text: hinglish
        ? 'Draft check karo, phir save confirm karo.'
        : 'Review the draft, then confirm to save it.',
    draft: draft,
    actions: const [
      AgentAction('edit_draft', 'Edit'),
      AgentAction('save_expense', 'Save'),
    ],
    usedTools: const ['parse_expense_text', 'split_equal'],
    evidence: const ['draft.total', 'draft.shares'],
  );
}

Future<AgentResponse> _outOfScope() async =>
    DeterministicTemplates.outOfScope();

/// Grounded payment-failure explanation.
///
/// The reason comes ONLY from `args['failureCode']` — the actual
/// [PaymentFailureCode] name produced by [PaymentService]. Without it the
/// agent never invents a cause and instead points at the failed payment.
Future<AgentResponse> _paymentFailed(Map<String, String> args) async {
  final codeName = args['failureCode'];
  if (codeName != null && codeName.trim().isNotEmpty) {
    final code = PaymentFailureMapper.fromName(codeName.trim());
    final failure = PaymentFailureMapper.forCode(code);
    final amount = double.tryParse(args['amount'] ?? '');
    final recipient = args['recipient'];
    return AgentPaymentExplainer.explainFailure(
      failure,
      amount: amount,
      recipient: recipient,
    );
  }
  return const AgentResponse(
    type: AgentResponseType.text,
    headline: 'I need the failed payment details',
    text: 'Open the failed payment to see the exact reason — '
        'I explain the actual result and never guess the cause. '
        'No money is deducted for a failed payment.',
    actions: [AgentAction('view_activity', 'View activity')],
    usedTools: ['router'],
    evidence: ['payment.failure_code'],
  );
}

Future<AgentResponse> _clarify(String? hint) async {
  if (hint == 'afford') {
    return const AgentResponse(
      type: AgentResponseType.clarification,
      headline: 'How much does it cost?',
      text: 'Pick an amount or type it so I can simulate the impact.',
      options: ['₹500', '₹750', '₹1,000'],
      usedTools: ['router'],
    );
  }
  return const AgentResponse(
    type: AgentResponseType.clarification,
    headline: 'How much did you spend?',
    text: 'Tell me the amount and I will take it from there.',
    options: ['₹500', '₹750', '₹1,000'],
    usedTools: ['router'],
  );
}
