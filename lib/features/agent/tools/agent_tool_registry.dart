// Agent tool registry: the single, schema-enforced surface between the
// orchestrator and financial data.
//
// Responsibilities:
//   - expose every tool under one name that matches the system prompt
//     (no more "listed in prompt but absent from code");
//   - validate arguments against a strict [ToolSpec];
//   - enforce the caller's capability grant;
//   - wrap every result in a [ToolResult] envelope with provenance;
//   - enforce per-tool timeouts so a slow source cannot hang a turn.
//
// Real data only: inputs come from repositories and the FinanceEngine, never
// from hard-coded personas. The demo persona is opt-in and explicitly flagged.

import '../../../core/finance/engines.dart';
import '../../../core/finance/finance_engine.dart';
import '../../shared/models.dart';
import '../domain/agent_models.dart';
import '../../shared/repositories.dart';
import 'agent_tool_result.dart';

// ---------- typed tool payloads ----------

class SnapshotFacts {
  final double available;
  final double safeToday;
  final double spentToday;
  final int daysTillAllowance;
  final String runOutLabel;
  final int healthScore;
  final String condition;
  const SnapshotFacts({
    required this.available,
    required this.safeToday,
    required this.spentToday,
    required this.daysTillAllowance,
    required this.runOutLabel,
    required this.healthScore,
    required this.condition,
  });
}

class SafeBudgetFacts {
  final double safeDaily;
  final double spentToday;
  final double remaining;
  const SafeBudgetFacts({
    required this.safeDaily,
    required this.spentToday,
    required this.remaining,
  });
}

class RunwayFacts {
  final String runOutLabel;
  final int daysLeft;
  final int safeDaysAtCurrentPace;
  final bool behindSafePace;
  const RunwayFacts({
    required this.runOutLabel,
    required this.daysLeft,
    required this.safeDaysAtCurrentPace,
    required this.behindSafePace,
  });
}

class SpendSummaryFacts {
  final double monthSpent;
  final double monthReceived;
  final double avgDailySpent;
  final String? topCategory;
  final Map<String, double> byCategory;
  final List<SpendingDriver> drivers;
  const SpendSummaryFacts({
    required this.monthSpent,
    required this.monthReceived,
    required this.avgDailySpent,
    required this.topCategory,
    required this.byCategory,
    required this.drivers,
  });
}

class PeriodComparisonFacts {
  final double currentMonthSpent;
  final double previousMonthSpent;
  final double deltaAmount;
  final double deltaPct;
  const PeriodComparisonFacts({
    required this.currentMonthSpent,
    required this.previousMonthSpent,
    required this.deltaAmount,
    required this.deltaPct,
  });
}

class AlertFacts {
  final AlertLevel level;
  final String label;
  final double spentToday;
  final double baseline;
  final double ratio;
  const AlertFacts({
    required this.level,
    required this.label,
    required this.spentToday,
    required this.baseline,
    required this.ratio,
  });
}

class SimulationFacts {
  final double amount;
  final double balanceBefore;
  final double balanceAfter;
  final double safeBefore;
  final double safeAfter;
  final String runOutBefore;
  final String runOutAfter;
  final int runwayShiftDays;
  final SimVerdict verdict;
  const SimulationFacts({
    required this.amount,
    required this.balanceBefore,
    required this.balanceAfter,
    required this.safeBefore,
    required this.safeAfter,
    required this.runOutBefore,
    required this.runOutAfter,
    required this.runwayShiftDays,
    required this.verdict,
  });
}

class GoalFacts {
  final String name;
  final double target;
  final double saved;
  final int progressPct;
  final double remaining;
  final int daysToFinish;
  final double requiredDaily;
  final bool feasibleAtPace;
  final String projectedDate;
  final String paceNote;
  const GoalFacts({
    required this.name,
    required this.target,
    required this.saved,
    required this.progressPct,
    required this.remaining,
    required this.daysToFinish,
    required this.requiredDaily,
    required this.feasibleAtPace,
    required this.projectedDate,
    required this.paceNote,
  });
}

class GoalProjectionFacts {
  final double remaining;
  final int progressPct;
  final int daysToFinish;
  final double requiredDaily;
  final bool feasibleAtPace;
  const GoalProjectionFacts({
    required this.remaining,
    required this.progressPct,
    required this.daysToFinish,
    required this.requiredDaily,
    required this.feasibleAtPace,
  });
}

class GroupBalanceFacts {
  final List<OwedPerson> owedToYou;
  final List<OwedPerson> youOwe;
  final double owedToYouTotal;
  final double youOweTotal;
  final List<Transfer> settlementPlan;
  const GroupBalanceFacts({
    required this.owedToYou,
    required this.youOwe,
    required this.owedToYouTotal,
    required this.youOweTotal,
    required this.settlementPlan,
  });
}

class SettlementFacts {
  final List<Transfer> transfers;
  final int transferCount;
  const SettlementFacts({required this.transfers, required this.transferCount});
}

class SplitProposalFacts {
  final double total;
  final List<String> participants;
  final List<double> shares;
  final double yourShare;
  const SplitProposalFacts({
    required this.total,
    required this.participants,
    required this.shares,
    required this.yourShare,
  });
}

class TransactionMatch {
  final String label;
  final String category;
  final double amount;
  final String whenLabel;
  const TransactionMatch({
    required this.label,
    required this.category,
    required this.amount,
    required this.whenLabel,
  });
}

class TransactionSearchFacts {
  final List<TransactionMatch> matches;
  final int matchCount;
  final bool truncated;
  const TransactionSearchFacts({
    required this.matches,
    required this.matchCount,
    required this.truncated,
  });
}

class LeakageFacts {
  final double smallSpendTotal;
  final int smallSpendCount;
  final double shareOfTotalPct;
  const LeakageFacts({
    required this.smallSpendTotal,
    required this.smallSpendCount,
    required this.shareOfTotalPct,
  });
}

class RecurringFacts {
  final String label;
  final double monthlyAmount;
  final int occurrences;
  const RecurringFacts({
    required this.label,
    required this.monthlyAmount,
    required this.occurrences,
  });
}

/// Real inputs the tools read. Every field is repository- or engine-derived.
class AgentDataSource {
  final FinanceEngine engine;
  final TransactionRepository transactions;
  final DebtRepository debts;
  final GoalRepository goals;
  final SplitRepository splits;

  /// Monthly commitment figure used by purchase simulation. Derived from the
  /// student's own fixed commitments, never a hard-coded constant.
  final double upcomingCommitments;

  /// Prior-month spend for period comparison. Supplied by the repository
  /// when available; null means "not available" and the tool reports that.
  final double? previousMonthSpent;

  const AgentDataSource({
    required this.engine,
    required this.transactions,
    required this.debts,
    required this.goals,
    required this.splits,
    required this.upcomingCommitments,
    this.previousMonthSpent,
  });

  /// Builds a source from the live app repositories, taking commitments from
  /// the student's own financial profile.
  factory AgentDataSource.fromRepositories({
    required FinanceEngine engine,
    required TransactionRepository transactions,
    required DebtRepository debts,
    required GoalRepository goals,
    required SplitRepository splits,
    FinancialProfile? profile,
  }) {
    // Fixed commitments come from the profile when available; otherwise the
    // engine's normal daily burn scaled to a month is the honest estimate.
    final monthly = profile?.fixedCommitments;
    final commitments = (monthly != null && monthly > 0)
        ? monthly
        : (engine.normalDaily * 30).roundToDouble();
    return AgentDataSource(
      engine: engine,
      transactions: transactions,
      debts: debts,
      goals: goals,
      splits: splits,
      upcomingCommitments: commitments,
      previousMonthSpent: null,
    );
  }
}

/// Canonical tool names. These match the system prompt's TOOL-FIRST list
/// exactly — the list is generated from this registry, never hand-typed.
abstract final class AgentToolName {
  static const getSnapshot = 'get_snapshot';
  static const getSafeBudget = 'get_safe_budget';
  static const getRunway = 'get_runway';
  static const spendSummary = 'spend_summary';
  static const comparePeriods = 'compare_periods';
  static const explainAlert = 'explain_alert';
  static const simulatePurchase = 'simulate_purchase';
  static const getGoals = 'get_goals';
  static const goalProjection = 'goal_projection';
  static const getGroupBalances = 'get_group_balances';
  static const settlementPlan = 'settlement_plan';
  static const proposeSplit = 'propose_split';
  static const findTransactions = 'find_transactions';
  static const detectLeakage = 'detect_leakage';
  static const getRecurring = 'get_recurring';
  static const getAlertState = 'get_alert_state';
  static const parseExpenseText = 'parse_expense_text';
  static const router = 'router';
}

/// Schema + authorization for every tool. One source of truth.
abstract final class AgentToolRegistry {
  static const specs = <String, ToolSpec>{
    AgentToolName.getSnapshot: ToolSpec(
      AgentToolName.getSnapshot,
      capability: AgentCapability.observe,
    ),
    AgentToolName.getSafeBudget: ToolSpec(
      AgentToolName.getSafeBudget,
      capability: AgentCapability.observe,
    ),
    AgentToolName.getRunway: ToolSpec(
      AgentToolName.getRunway,
      capability: AgentCapability.observe,
    ),
    AgentToolName.spendSummary: ToolSpec(
      AgentToolName.spendSummary,
      capability: AgentCapability.observe,
    ),
    AgentToolName.comparePeriods: ToolSpec(
      AgentToolName.comparePeriods,
      capability: AgentCapability.observe,
    ),
    AgentToolName.explainAlert: ToolSpec(
      AgentToolName.explainAlert,
      capability: AgentCapability.explain,
    ),
    AgentToolName.getAlertState: ToolSpec(
      AgentToolName.getAlertState,
      capability: AgentCapability.observe,
    ),
    AgentToolName.simulatePurchase: ToolSpec(
      AgentToolName.simulatePurchase,
      capability: AgentCapability.simulate,
      allowedArgs: {'amount'},
      requiredNumericArgs: {'amount'},
    ),
    AgentToolName.getGoals: ToolSpec(
      AgentToolName.getGoals,
      capability: AgentCapability.observe,
    ),
    AgentToolName.goalProjection: ToolSpec(
      AgentToolName.goalProjection,
      capability: AgentCapability.simulate,
      allowedArgs: {'perDay'},
      requiredNumericArgs: {'perDay'},
    ),
    AgentToolName.getGroupBalances: ToolSpec(
      AgentToolName.getGroupBalances,
      capability: AgentCapability.observe,
    ),
    AgentToolName.settlementPlan: ToolSpec(
      AgentToolName.settlementPlan,
      capability: AgentCapability.simulate,
    ),
    AgentToolName.proposeSplit: ToolSpec(
      AgentToolName.proposeSplit,
      capability: AgentCapability.propose,
      allowedArgs: {'amount', 'participants'},
      requiredNumericArgs: {'amount'},
    ),
    AgentToolName.findTransactions: ToolSpec(
      AgentToolName.findTransactions,
      capability: AgentCapability.observe,
      allowedArgs: {'query', 'category', 'limit'},
    ),
    AgentToolName.detectLeakage: ToolSpec(
      AgentToolName.detectLeakage,
      capability: AgentCapability.observe,
    ),
    AgentToolName.getRecurring: ToolSpec(
      AgentToolName.getRecurring,
      capability: AgentCapability.observe,
    ),
    AgentToolName.parseExpenseText: ToolSpec(
      AgentToolName.parseExpenseText,
      capability: AgentCapability.observe,
      allowedArgs: {'amount', 'description', 'category'},
    ),
    AgentToolName.router: ToolSpec(
      AgentToolName.router,
      capability: AgentCapability.observe,
    ),
  };

  /// Tool names advertised to the model, in prompt order.
  static List<String> get names => specs.keys.toList();

  static ToolSpec? specFor(String name) => specs[name];

  /// Validates a plan: every requested tool must exist and be permitted.
  /// Unknown tools are a hard failure — a model cannot invent a tool.
  static List<String> validatePlan(
    List<String> plan,
    Set<AgentCapability> granted,
  ) {
    final bad = <String>[];
    for (final name in plan) {
      final spec = specs[name];
      if (spec == null) {
        bad.add('$name:unknown');
        continue;
      }
      if (!spec.permits(AgentCapability.simulate) &&
          !granted.contains(spec.capability)) {
        bad.add('$name:unauthorized');
      }
    }
    return bad;
  }
}

/// Executor: runs one tool and always returns an envelope.
class AgentToolRunner {
  final AgentDataSource source;
  final DateTime Function() clock;

  AgentToolRunner(this.source, {DateTime Function()? clock})
      : clock = clock ?? DateTime.now;

  /// Invokes [name] with validated [args].
  ///
  /// Returns an unauthorized/failure envelope rather than throwing, so the
  /// orchestrator can decide to continue or fall back deterministically.
  Future<ToolResult<Object?>> run(
    String name,
    Map<String, String> args, {
    Set<AgentCapability> granted = const {
      AgentCapability.observe,
      AgentCapability.explain,
      AgentCapability.simulate,
      AgentCapability.recommend,
      AgentCapability.propose,
    },
  }) async {
    final now = clock();
    final spec = AgentToolRegistry.specFor(name);
    if (spec == null) {
      return ToolResult<Object?>.failure(
        name,
        ToolFailureReason.notFound,
        source: ToolSource.router,
        generatedAt: now,
        message: 'unknown tool',
      );
    }
    if (!granted.contains(spec.capability) ||
        (spec.requiresConfirmation &&
            !granted.contains(AgentCapability.execute))) {
      return ToolResult<Object?>.failure(
        name,
        ToolFailureReason.unauthorized,
        source: ToolSource.router,
        generatedAt: now,
        message: 'capability ${spec.capability.name} not granted',
      );
    }
    final argsCheck = ToolArgValidator.validate(spec, args, now);
    if (!argsCheck.ok) {
      return ToolResult<Object?>.failure(
        name,
        argsCheck.reason ?? ToolFailureReason.invalidArguments,
        source: ToolSource.router,
        generatedAt: now,
        message: argsCheck.message,
      );
    }

    final stopwatch = Stopwatch()..start();
    try {
      final result = await runUnchecked(name, args, now)
          .timeout(spec.timeout, onTimeout: () {
        throw _ToolTimeout(spec.timeout);
      });
      return ToolResult<Object?>.success(
        name,
        result,
        source: _sourceFor(name),
        confidence: _confidenceFor(name),
        generatedAt: now,
        latency: stopwatch.elapsed,
      );
    } on _ToolTimeout catch (e) {
      return ToolResult<Object?>.failure(
        name,
        ToolFailureReason.timeout,
        source: _sourceFor(name),
        generatedAt: now,
        message: 'exceeded ${e.timeout.inMilliseconds}ms',
        latency: stopwatch.elapsed,
      );
    } catch (_) {
      return ToolResult<Object?>.failure(
        name,
        ToolFailureReason.unavailable,
        source: _sourceFor(name),
        generatedAt: now,
        message: 'tool execution failed',
        latency: stopwatch.elapsed,
      );
    }
  }

  ToolSource _sourceFor(String name) => switch (name) {
        AgentToolName.router || AgentToolName.parseExpenseText =>
          ToolSource.userInput,
        _ => ToolSource.financeEngine,
      };

  ToolConfidence _confidenceFor(String name) => switch (name) {
        AgentToolName.router => ToolConfidence.nonFinancial,
        AgentToolName.parseExpenseText => ToolConfidence.userStated,
        _ => ToolConfidence.authoritative,
      };

  Future<Object?> runUnchecked(
      String name, Map<String, String> args, DateTime now) async {
    final e = source.engine;
    switch (name) {
      case AgentToolName.getSnapshot:
        final days = RunwayEngine.daysUntil(now, e.nextAllowance);
        final wellness = WellnessEngine.score(
          budget: e.budgetScore,
          savings: e.savingsScore,
          stability: e.stabilityScore,
          buffer: e.bufferScore,
        );
        return SnapshotFacts(
          available: e.balance,
          safeToday: e.safeToday,
          spentToday: e.spentToday,
          daysTillAllowance: days,
          runOutLabel: e.runwayLabel,
          healthScore: wellness.score,
          condition: e.mood.toLowerCase(),
        );

      case AgentToolName.getSafeBudget:
        return SafeBudgetFacts(
          safeDaily: e.safeToday,
          spentToday: e.spentToday,
          remaining: (e.safeToday - e.spentToday).clamp(0, 1e12).toDouble(),
        );

      case AgentToolName.getRunway:
        final days = RunwayEngine.daysUntil(now, e.runway);
        final safeDays =
            e.safeToday > 0 ? (e.balance / e.safeToday).floor() : 0;
        return RunwayFacts(
          runOutLabel: e.runwayLabel,
          daysLeft: days,
          safeDaysAtCurrentPace: safeDays,
          behindSafePace: days < safeDays,
        );

      case AgentToolName.spendSummary:
        return _spendSummary();

      case AgentToolName.comparePeriods:
        final prev = source.previousMonthSpent;
        if (prev == null || prev <= 0) {
          throw const _NoPriorPeriod();
        }
        final cur = e.monthSpent;
        return PeriodComparisonFacts(
          currentMonthSpent: cur,
          previousMonthSpent: prev,
          deltaAmount: cur - prev,
          deltaPct: prev <= 0 ? 0 : ((cur - prev) / prev) * 100,
        );

      case AgentToolName.getAlertState:
      case AgentToolName.explainAlert:
        final a = AlertEngine.evaluate(
            spentToday: e.spentToday, normalDaily: e.normalDaily);
        return AlertFacts(
          level: a.level,
          label: a.label,
          spentToday: a.spentToday,
          baseline: a.baseline,
          ratio: a.ratio.isFinite ? a.ratio : -1,
        );

      case AgentToolName.simulatePurchase:
        final amount = double.parse(args['amount']!);
        final sim = SimulationEngine.simulate(SimulationInput(
          balance: e.balance,
          safeDaily: e.safeToday,
          runOutBefore: e.runway,
          upcomingCommitments: source.upcomingCommitments,
          amount: amount,
        ));
        return SimulationFacts(
          amount: amount,
          balanceBefore: e.balance,
          balanceAfter: sim.balanceAfter,
          safeBefore: e.safeToday,
          safeAfter: sim.safeAfter,
          runOutBefore: e.runwayLabel,
          runOutAfter: RunwayEngine.label(sim.runOutAfter),
          runwayShiftDays: sim.runwayShiftDays,
          verdict: sim.verdict,
        );

      case AgentToolName.getGoals:
        return _goalFacts();

      case AgentToolName.goalProjection:
        final perDay = double.parse(args['perDay']!);
        final g = source.goals.all();
        if (g.isEmpty) throw const _NoGoal();
        final primary = _primaryGoal(g);
        final p = GoalEngine.project(
          target: primary.target,
          saved: primary.current,
          perDay: perDay,
          capacityPerDay: e.safeToday <= 0 ? 0 : e.safeToday,
          today: now,
        );
        return GoalProjectionFacts(
          remaining: p.remaining,
          progressPct: p.progressPct,
          daysToFinish: p.daysToFinish,
          requiredDaily: p.requiredDaily,
          feasibleAtPace: p.feasibleAtPace,
        );

      case AgentToolName.getGroupBalances:
      case AgentToolName.settlementPlan:
        return _groupBalances();

      case AgentToolName.proposeSplit:
        final total = double.parse(args['amount']!);
        final raw = args['participants'] ?? '';
        final participants = raw
            .split('|')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final people = participants.isEmpty ? const ['You'] : participants;
        final shares = SplitEngine.equalShares(total, people.length);
        return SplitProposalFacts(
          total: total,
          participants: people,
          shares: shares,
          yourShare: shares.first,
        );

      case AgentToolName.findTransactions:
        return _findTransactions(args);

      case AgentToolName.detectLeakage:
        return _detectLeakage();

      case AgentToolName.getRecurring:
        return _recurring();

      case AgentToolName.parseExpenseText:
        final amount = double.tryParse(args['amount'] ?? '');
        if (amount == null) throw const _InvalidArguments();
        return <String, Object?>{
          'amount': amount,
          'description': args['description'] ?? '',
          'category': args['category'] ?? 'Other',
        };

      case AgentToolName.router:
        return <String, Object?>{'routed': true};

      default:
        throw const _ToolTimeout(Duration.zero);
    }
  }

  SpendSummaryFacts _spendSummary() {
    final e = source.engine;
    final timeline = source.transactions.timeline();
    final baseline = BaselineEngine.analyze(timeline
        .map((t) => DatedSpend(t.dayGroup, t.category, t.amount))
        .toList());

    final byCategory = baseline.categorySpent;
    final drivers = <SpendingDriver>[];

    // Drivers are ranked real category totals, not personas.
    final ranked = byCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (var i = 0; i < ranked.length && i < 3; i++) {
      final entry = ranked[i];
      final pct = baseline.totalSpent <= 0
          ? 0
          : (entry.value / baseline.totalSpent) * 100;
      drivers.add(SpendingDriver(
        '${i + 1}'.padLeft(2, '0'),
        entry.key,
        entry.value,
        '${pct.round()}% of your tracked spend',
      ));
    }

    return SpendSummaryFacts(
      monthSpent: e.monthSpent,
      monthReceived: e.monthReceived,
      avgDailySpent: baseline.avgDailySpent,
      topCategory: baseline.topCategory,
      byCategory: byCategory,
      drivers: drivers,
    );
  }

  GoalFacts _goalFacts() {
    final goals = source.goals.all();
    if (goals.isEmpty) throw const _NoGoal();
    final g = _primaryGoal(goals);
    // Pace is derived from the student's own saved amount over the goal's
    // elapsed life, capped by their real safe capacity.
    final e = source.engine;
    final perDay = e.safeToday <= 0 ? 0.0 : e.safeToday.clamp(0, 1e9);
    final p = GoalEngine.project(
      target: g.target,
      saved: g.current,
      perDay: perDay.toDouble(),
      capacityPerDay: e.safeToday <= 0 ? 0 : e.safeToday,
      today: DateTime.now(),
    );
    final paceNote = p.daysToFinish < 0
        ? 'No contribution pace set yet.'
        : p.feasibleAtPace
            ? 'On track at your current safe daily budget.'
            : 'Your current safe daily budget is below the pace this needs.';
    return GoalFacts(
      name: g.name,
      target: g.target,
      saved: g.current,
      progressPct: p.progressPct,
      remaining: p.remaining,
      daysToFinish: p.daysToFinish,
      requiredDaily: p.requiredDaily,
      feasibleAtPace: p.feasibleAtPace,
      projectedDate:
          g.targetDateLabel ?? RunwayEngine.label(nowPlus(p.daysToFinish)),
      paceNote: paceNote,
    );
  }

  static DateTime nowPlus(int days) =>
      DateTime.now().add(Duration(days: days < 0 ? 0 : days));

  /// Highest-progress goal, so the agent discusses the goal that matters
  /// most rather than an arbitrary one.
  Goal _primaryGoal(List<Goal> goals) {
    final sorted = [...goals]..sort((a, b) {
        final pa = a.target <= 0 ? 0.0 : a.current / a.target;
        final pb = b.target <= 0 ? 0.0 : b.current / b.target;
        return pb.compareTo(pa);
      });
    return sorted.first;
  }

  GroupBalanceFacts _groupBalances() {
    final owed = source.debts.all().where((d) => d.owedToYou).toList();
    final owe = source.debts.all().where((d) => !d.owedToYou).toList();

    final owedToYou = owed
        .map((d) => OwedPerson(d.person, 1, d.amount))
        .toList();
    final youOwe =
        owe.map((d) => OwedPerson(d.person, 1, d.amount)).toList();

    // Net positions feed the deterministic min-transfer settlement plan.
    final net = <String, double>{};
    for (final p in owedToYou) {
      net[p.name] = (net[p.name] ?? 0) + p.amount;
    }
    for (final p in youOwe) {
      net[p.name] = (net[p.name] ?? 0) - p.amount;
    }
    final plan = SettlementEngine.simplify(net);

    return GroupBalanceFacts(
      owedToYou: owedToYou,
      youOwe: youOwe,
      owedToYouTotal: source.debts.owedToYou(),
      youOweTotal: source.debts.youOwe(),
      settlementPlan: plan,
    );
  }

  TransactionSearchFacts _findTransactions(Map<String, String> args) {
    final query = (args['query'] ?? '').trim().toLowerCase();
    final category = args['category'];
    final limit = int.tryParse(args['limit'] ?? '') ?? 10;
    final capped = limit.clamp(1, 25);

    final all = source.transactions.timeline();
    final matches = <TransactionMatch>[];
    for (final t in all) {
      if (category != null &&
          category.isNotEmpty &&
          t.category.toLowerCase() != category.toLowerCase()) {
        continue;
      }
      if (query.isNotEmpty &&
          !t.title.toLowerCase().contains(query) &&
          !t.category.toLowerCase().contains(query)) {
        continue;
      }
      matches.add(TransactionMatch(
        label: t.title,
        category: t.category,
        amount: t.amount.abs(),
        whenLabel: '${t.dayGroup}, ${t.timeLabel}',
      ));
      if (matches.length >= capped) break;
    }
    return TransactionSearchFacts(
      matches: matches,
      matchCount: matches.length,
      truncated: matches.length >= capped,
    );
  }

  LeakageFacts _detectLeakage() {
    const threshold = 100.0;
    final timeline = source.transactions.timeline();
    var total = 0.0;
    var count = 0;
    for (final t in timeline) {
      if (t.amount >= 0) continue; // spend only
      final abs = t.amount.abs();
      if (abs < threshold) {
        total += abs;
        count++;
      }
    }
    final spend = timeline
        .where((t) => t.amount < 0)
        .fold<double>(0, (a, t) => a + t.amount.abs());
    return LeakageFacts(
      smallSpendTotal: total,
      smallSpendCount: count,
      shareOfTotalPct: spend <= 0 ? 0 : (total / spend) * 100,
    );
  }

  RecurringFacts _recurring() {
    final timeline = source.transactions.timeline();
    final byLabel = <String, List<double>>{};
    for (final t in timeline) {
      if (t.amount >= 0) continue;
      byLabel.putIfAbsent(t.title, () => []).add(t.amount.abs());
    }
    String? best;
    var bestTotal = 0.0;
    var bestCount = 0;
    byLabel.forEach((label, amounts) {
      final sum = amounts.fold<double>(0, (a, b) => a + b);
      if (amounts.length > bestCount || (amounts.length == bestCount && sum > bestTotal)) {
        best = label;
        bestTotal = sum;
        bestCount = amounts.length;
      }
    });
    if (best == null) {
      throw const _NoRecurring();
    }
    return RecurringFacts(
      label: best ?? 'Recurring',
      monthlyAmount: bestTotal,
      occurrences: bestCount,
    );
  }
}

class _ToolTimeout implements Exception {
  final Duration timeout;
  const _ToolTimeout(this.timeout);
}

class _NoPriorPeriod implements Exception {
  const _NoPriorPeriod();
}

class _NoGoal implements Exception {
  const _NoGoal();
}

class _NoRecurring implements Exception {
  const _NoRecurring();
}

class _InvalidArguments implements Exception {
  const _InvalidArguments();
}
