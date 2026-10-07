// Deterministic response builder: verified tool results → typed card.
//
// This is the response of record. The language layer may only replace
// headline/text; every number here comes from a ToolResult produced by the
// deterministic engine. No fixtures, no invented figures, no LLM input.

import '../../../core/finance/engines.dart';
import '../llm/agent_response_contract.dart';
import '../../payments/domain/payment_failure.dart';
import '../../payments/domain/payment_agent.dart';
import '../domain/agent_models.dart';
import 'agent_tool_registry.dart';
import 'agent_tool_result.dart';

/// Turns the tool loop's envelopes into a typed [AgentResponse].
///
/// Reads exclusively from [ToolResult] payloads, so a failed or missing tool
/// degrades the card honestly (an explicit "unavailable" note) instead of
/// inventing a value.
class AgentResponseBuilderImpl {
  const AgentResponseBuilderImpl();

  Future<AgentResponse> build(
    List<ToolResult<Object?>> results,
    AgentIntent intent,
    Map<String, String> args,
  ) async {
    switch (intent) {
      case AgentIntent.afford:
        return _afford(results, args);
      case AgentIntent.safeToday:
        return _safeToday(results);
      case AgentIntent.whyRunningOut:
        return _spendBreakdown(results);
      case AgentIntent.goalStatus:
        return _goalStatus(results);
      case AgentIntent.groupBalances:
        return _groupBalances(results);
      case AgentIntent.logExpense:
      case AgentIntent.splitExpense:
        return _expenseDraft(results, args);
      case AgentIntent.paymentFailed:
        return _paymentFailed(args);
      case AgentIntent.outOfScope:
        return DeterministicTemplates.outOfScope();
      case AgentIntent.unknown:
        return _clarify(args['hint']);
    }
  }

  T? _data<T>(List<ToolResult<Object?>> results, String tool) {
    for (final r in results) {
      if (r.tool == tool && r.ok) {
        final d = r.data;
        if (d is T) return d;
      }
    }
    return null;
  }

  /// "I could not verify this" is the honest answer when a tool failed.
  AgentResponse _unverified(String what) => AgentResponse(
        type: AgentResponseType.text,
        headline: 'I could not verify $what right now',
        text: 'I did not get a verified figure for this, so I will not '
            'estimate one. Your data is safe — please try again shortly.',
        usedTools: const ['router'],
      );

  AgentResponse _afford(List<ToolResult<Object?>> results, Map<String, String> args) {
    final sim = _data<SimulationFacts>(results, AgentToolName.simulatePurchase);
    final budget =
        _data<SafeBudgetFacts>(results, AgentToolName.getSafeBudget);
    final snap = _data<SnapshotFacts>(results, AgentToolName.getSnapshot);
    if (sim == null) {
      return _unverified('this purchase');
    }
    final price = double.tryParse(args['amount'] ?? '');
    final item = args['item'] ?? 'Item';
    final tight = sim.verdict != SimVerdict.comfortable;

    return AgentResponse(
      type: AgentResponseType.purchaseSimulation,
      headline: switch (sim.verdict) {
        SimVerdict.comfortable => 'This one is comfortable',
        SimVerdict.tight => 'That purchase would make the month tighter',
        SimVerdict.notNow => 'This would eat into essentials',
      },
      text: tight
          ? 'Your safe spending room would be used up by this.'
          : 'This fits inside your safe spending room.',
      simulation: PurchaseSimulation(
        item: item,
        price: price ?? sim.amount,
        category: 'Shopping',
        balanceBefore: sim.balanceBefore,
        safeBefore: sim.safeBefore,
        runOutBefore: sim.runOutBefore,
        balanceAfter: sim.balanceAfter,
        safeAfter: sim.safeAfter,
        runOutAfter: sim.runOutAfter,
        verdict: switch (sim.verdict) {
          SimVerdict.comfortable => 'Comfortable',
          SimVerdict.tight => 'Tight',
          SimVerdict.notNow => 'Not now',
        },
        verdictText: switch (sim.verdict) {
          SimVerdict.comfortable =>
            'This purchase leaves your month on track.',
          SimVerdict.tight =>
            'You can make this purchase, but it would make the rest of the '
                'month tighter.',
          SimVerdict.notNow =>
            'This would leave too little for your upcoming commitments.',
        },
        goalDelayDays: sim.runwayShiftDays,
      ),
      actions: const [
        AgentAction('wait_until_allowance', 'Wait until allowance'),
        AgentAction('continue_purchase', 'Buy anyway'),
      ],
      usedTools: [
        AgentToolName.simulatePurchase,
        if (budget != null) AgentToolName.getSafeBudget,
        if (snap != null) AgentToolName.getSnapshot,
      ],
      evidence: const [
        'simulation.safe_daily_after',
        'simulation.run_out_after',
        'simulation.balance_after',
      ],
    );
  }

  AgentResponse _safeToday(List<ToolResult<Object?>> results) {
    final budget =
        _data<SafeBudgetFacts>(results, AgentToolName.getSafeBudget);
    if (budget == null) return _unverified('your safe spending');
    final runway = _data<RunwayFacts>(results, AgentToolName.getRunway);
    return AgentResponse(
      type: AgentResponseType.safeSpend,
      headline: 'Your safe spending room today',
      text: 'Based on your balance, commitments and how the month is going.',
      safeSpend: SafeSpendFigures(
        spent: budget.spentToday,
        safe: budget.safeDaily,
      ),
      actions: const [AgentAction('see_spending', 'See food spending')],
      usedTools: [
        AgentToolName.getSafeBudget,
        if (runway != null) AgentToolName.getRunway,
      ],
      evidence: const ['budget.safe_daily', 'spend.today'],
    );
  }

  AgentResponse _spendBreakdown(List<ToolResult<Object?>> results) {
    final summary =
        _data<SpendSummaryFacts>(results, AgentToolName.spendSummary);
    if (summary == null) return _unverified('your spending pattern');
    if (summary.drivers.isEmpty) {
      return const AgentResponse(
        type: AgentResponseType.text,
        headline: 'Not enough history yet',
        text: 'I need a few more recorded transactions before I can point to '
            'a pattern. Keep logging expenses and I will show you what stands '
            'out.',
        usedTools: ['spend_summary'],
      );
    }
    final comparison =
        _data<PeriodComparisonFacts>(results, AgentToolName.comparePeriods);
    final runway = _data<RunwayFacts>(results, AgentToolName.getRunway);

    // The lever is derived from real ranked categories, not a fixture note.
    final top = summary.drivers.first;
    final leverDays = summary.avgDailySpent <= 0
        ? 0
        : (top.amount / summary.avgDailySpent * 0.1).ceil().clamp(1, 30);

    return AgentResponse(
      type: AgentResponseType.spendingBreakdown,
      headline: 'Where your money is going fastest',
      text: comparison != null
          ? 'Your tracked spend is ${comparison.deltaPct.abs().round()}% '
              '${comparison.deltaAmount >= 0 ? 'higher' : 'lower'} than '
              'your previous period.'
          : 'These are your largest tracked categories so far.',
      drivers: summary.drivers,
      biggestLever:
          'Trimming ${top.title.toLowerCase()} by about a tenth would give '
          'you roughly $leverDays extra days of room.',
      actions: const [AgentAction('see_spending', 'See food spending')],
      usedTools: [
        AgentToolName.spendSummary,
        if (comparison != null) AgentToolName.comparePeriods,
        if (runway != null) AgentToolName.getRunway,
      ],
      evidence: const [
        'breakdown.top_categories',
        'breakdown.month_total',
      ],
    );
  }

  AgentResponse _goalStatus(List<ToolResult<Object?>> results) {
    final goals = _data<GoalFacts>(results, AgentToolName.getGoals);
    if (goals == null) return _unverified('your goal progress');
    final proj =
        _data<GoalProjectionFacts>(results, AgentToolName.goalProjection);
    return AgentResponse(
      type: AgentResponseType.goalProgress,
      headline: goals.feasibleAtPace
          ? 'Your goal is on track at this pace'
          : 'Your goal needs a higher pace than this month allows',
      text: goals.paceNote,
      goal: GoalStatus(
        name: goals.name,
        target: goals.target,
        saved: goals.saved,
        progressPct: goals.progressPct,
        projectedDate: proj != null && proj.daysToFinish >= 0
            ? 'in ${proj.daysToFinish} days'
            : goals.projectedDate,
        paceNote: goals.paceNote,
      ),
      actions: const [
        AgentAction('see_recommendations', 'See recommendations')
      ],
      usedTools: [
        AgentToolName.getGoals,
        if (proj != null) AgentToolName.goalProjection,
      ],
      evidence: const ['goals.progress', 'goals.pace'],
    );
  }

  AgentResponse _groupBalances(List<ToolResult<Object?>> results) {
    final group =
        _data<GroupBalanceFacts>(results, AgentToolName.getGroupBalances);
    if (group == null) return _unverified('your group balances');
    final owedCount = group.owedToYou.length;
    final oweCount = group.youOwe.length;
    return AgentResponse(
      type: AgentResponseType.groupBalances,
      headline: owedCount == 0 && oweCount == 0
          ? 'You are all settled'
          : 'Your open group balances',
      // Counts derive from the actual lists, never a hard-coded sentence.
      text: 'You are owed by $owedCount '
          '${owedCount == 1 ? 'person' : 'people'} and owe $oweCount '
          '${oweCount == 1 ? 'person' : 'people'}.',
      owedToYou: group.owedToYou,
      youOwe: group.youOwe,
      actions: const [
        AgentAction('send_reminder', 'Send reminder'),
        AgentAction('view_details', 'View details'),
      ],
      usedTools: [
        AgentToolName.getGroupBalances,
        if (group.settlementPlan.isNotEmpty)
          AgentToolName.settlementPlan,
      ],
      evidence: const ['debts.summary', 'settlements.transfer_count'],
    );
  }

  AgentResponse _expenseDraft(
      List<ToolResult<Object?>> results, Map<String, String> args) {
    final amount = double.tryParse(args['amount'] ?? '');
    if (amount == null) {
      return const AgentResponse(
        type: AgentResponseType.clarification,
        headline: 'How much was it?',
        text: 'Tell me the amount and I will prepare the draft for you to '
            'confirm. Nothing is saved until you tap save.',
        options: ['₹100', '₹250', '₹500'],
        usedTools: ['router'],
      );
    }
    final rawParticipants = args['participants'] ?? '';
    final participants = rawParticipants
        .split('|')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final people = participants.isEmpty ? const ['You'] : participants;

    final split = _data<SplitProposalFacts>(results, AgentToolName.proposeSplit);
    final shares = split?.shares ?? SplitEngine.equalShares(amount, people.length);

    final owesYou = <String, double>{};
    for (var i = 1; i < people.length; i++) {
      owesYou[people[i]] = shares[i];
    }
    return AgentResponse(
      type: AgentResponseType.expenseDraft,
      headline: args['hinglish'] == 'true'
          ? 'Ye expense mil gaya'
          : 'I prepared this expense',
      text: args['hinglish'] == 'true'
          ? 'Draft check karo, phir save confirm karo.'
          : 'Review the draft below, then confirm to save it. Nothing is '
              'recorded until you tap save.',
      draft: ExpenseDraft(
        total: amount,
        title: args['description'] ?? args['item'] ?? 'Expense',
        whenLabel: args['when'] ?? 'Today',
        category: args['category'] ?? 'Other',
        participants: people,
        yourShare: shares.first,
        owesYou: owesYou,
      ),
      actions: const [
        AgentAction('edit_draft', 'Edit'),
        AgentAction('save_expense', 'Save'),
      ],
      usedTools: [
        AgentToolName.parseExpenseText,
        if (split != null) AgentToolName.proposeSplit,
      ],
      evidence: const ['draft.total', 'draft.shares'],
    );
  }

  /// Grounded payment-failure explanation. The reason comes ONLY from the
  /// typed [PaymentFailureCode]; the model never gets to invent a cause.
  AgentResponse _paymentFailed(Map<String, String> args) {
    final codeName = args['failureCode'];
    if (codeName != null && codeName.trim().isNotEmpty) {
      final code = PaymentFailureMapper.fromName(codeName.trim());
      final failure = PaymentFailureMapper.forCode(code);
      return AgentPaymentExplainer.explainFailure(
        failure,
        amount: double.tryParse(args['amount'] ?? ''),
        recipient: args['recipient'],
      );
    }
    // No code → we cannot know the cause. Ask, never guess.
    return const AgentResponse(
      type: AgentResponseType.text,
      headline: 'I need the failed payment details',
      text: 'Open the failed payment to see the exact reason — I explain the '
          'actual result and never guess the cause. No money is deducted for '
          'a failed payment.',
      actions: [AgentAction('view_activity', 'View activity')],
      usedTools: ['router'],
      evidence: ['payment.failure_code'],
    );
  }

  AgentResponse _clarify(String? hint) {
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
      headline: 'What would you like to check?',
      text: 'Ask about your safe spending, spending pattern, goals or group '
          'balances — or tell me an expense to log.',
      options: [
        'How much can I spend today?',
        'Why am I running out?',
        'How is my goal going?',
      ],
      usedTools: ['router'],
    );
  }
}
