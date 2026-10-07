// Agent orchestrator: bounded tool loop + verified language layer.
//
// Pipeline per turn:
//   input guard → intent route → bounded tool loop (≤4 rounds, ≤8s)
//   → structured output → schema validation → placeholder resolution
//   → numeric verification → safety verification → render or fall back.
//
// The language layer can only ever replace headline/text. Every number the
// user sees comes from a ToolResult produced by the deterministic engine. If
// any stage fails, the deterministic response stands.

import '../../../core/finance/engines.dart';
import '../../payments/domain/payment_failure.dart';
import '../domain/agent_models.dart';
import '../llm/agent_context_guard.dart';
import '../llm/agent_numeric_verifier.dart';
import '../llm/agent_response_contract.dart';
import '../llm/agent_safety_verifier.dart';
import '../llm/agent_structured_output.dart';
import '../llm/agent_system_prompt.dart';
import '../llm/llm_client.dart';
import '../tools/agent_tool_registry.dart';
import '../tools/agent_tool_result.dart';
import 'agent_observability.dart';

/// Hard bounds. A turn can never run away.
abstract final class AgentBudget {
  /// Maximum tool rounds for one turn.
  static const int maxToolRounds = 4;

  /// Wall-clock ceiling for the interactive response.
  static const Duration interactiveTimeout = Duration(seconds: 8);

  /// Per-tool timeout (also enforced inside the runner).
  static const Duration perToolTimeout = Duration(seconds: 2);

  /// Model call ceiling, always < [interactiveTimeout].
  static const Duration modelTimeout = Duration(seconds: 6);

  static const int maxRecentTransactions = 8;
}

/// Capability grant for a turn.
///
/// [AgentCapability.execute] is deliberately absent: the LLM can never be
/// granted write authority, and writes only happen from a confirmed UI tap
/// through the domain service.
const agentGrantedCapabilities = <AgentCapability>{
  AgentCapability.observe,
  AgentCapability.explain,
  AgentCapability.simulate,
  AgentCapability.recommend,
  AgentCapability.propose,
};

/// Maps a deterministic [AgentResponse] plus a capability to a required
/// action. Proposals are allowed; execution is not.
const _intentToolPlans = <AgentIntent, List<String>>{
  AgentIntent.afford: [
    AgentToolName.getSnapshot,
    AgentToolName.getSafeBudget,
    AgentToolName.simulatePurchase,
    AgentToolName.getRunway,
  ],
  AgentIntent.safeToday: [
    AgentToolName.getSnapshot,
    AgentToolName.getSafeBudget,
    AgentToolName.getRunway,
  ],
  AgentIntent.whyRunningOut: [
    AgentToolName.spendSummary,
    AgentToolName.comparePeriods,
    AgentToolName.getRunway,
  ],
  AgentIntent.goalStatus: [
    AgentToolName.getGoals,
    AgentToolName.goalProjection,
  ],
  AgentIntent.groupBalances: [
    AgentToolName.getGroupBalances,
    AgentToolName.settlementPlan,
  ],
  AgentIntent.splitExpense: [AgentToolName.proposeSplit],
  AgentIntent.logExpense: [AgentToolName.parseExpenseText],
  AgentIntent.paymentFailed: [AgentToolName.getAlertState],
  AgentIntent.outOfScope: [],
  AgentIntent.unknown: [],
};

/// Which responses may be re-voiced by the language layer.
const _languageLayerTypes = {
  AgentResponseType.purchaseSimulation,
  AgentResponseType.safeSpend,
  AgentResponseType.goalProgress,
  AgentResponseType.spendingBreakdown,
};

/// Builds the deterministic response card from verified tool results.
///
/// Typed, owned by the repository layer, and independent of the language
/// layer: whatever the model says, this is the response of record.
typedef AgentResponseBuilder = Future<AgentResponse> Function(
  List<ToolResult<Object?>> results,
  AgentIntent intent,
  Map<String, String> args,
);

/// Snapshot for the UI, computed from the engine the tools read.
AgentSnapshot buildSnapshot(dynamic engine) {
  final days = RunwayEngine.daysUntil(
      DateTime.now(), engine.nextAllowance as DateTime);
  final wellness = WellnessEngine.score(
    budget: engine.budgetScore as int,
    savings: engine.savingsScore as int,
    stability: engine.stabilityScore as int,
    buffer: engine.bufferScore as int,
  );
  return AgentSnapshot(
    available: engine.balance as double,
    safeToday: engine.safeToday as double,
    spentToday: engine.spentToday as double,
    daysTillAllowance: days,
    runOutLabel: engine.runwayLabel as String,
    healthScore: wellness.score,
    healthLabel: WellnessEngine.label(wellness.score),
    condition: (engine.mood as String).toLowerCase(),
  );
}

/// Result of one orchestrated turn, including the trace.
class AgentTurnResult {
  final AgentResponse response;
  final AgentTrace trace;

  /// True when the deterministic path produced the user-visible copy.
  final bool usedDeterministicFallback;

  const AgentTurnResult({
    required this.response,
    required this.trace,
    required this.usedDeterministicFallback,
  });
}

/// Orchestrates one agent turn. Stateless per call; holds no UI state.
class AgentOrchestrator {
  final AgentToolRunner runner;
  final LlmClient client;
  final AgentTraceSink traceSink;
  final AgentMemoryLike memory;

  /// Deterministic card builder. Owned by the caller so the orchestrator
  /// stays UI- and repository-agnostic.
  final AgentResponseBuilder buildResponse;

  /// Confirmed-write sink. Only ever called from a user tap, never by the
  /// model. Null disables writes entirely.
  final Future<String> Function(ExpenseDraft draft)? expenseWriter;

  const AgentOrchestrator({
    required this.runner,
    required this.client,
    required this.buildResponse,
    this.expenseWriter,
    this.traceSink = const _NoopTraceSink(),
    this.memory = const AgentMemoryLike(),
  });

  /// Snapshot for the UI header, derived from the engine via tools.
  AgentSnapshot get snapshot => buildSnapshot(runner.source.engine);

  /// One-turn entry point used by the repository wrapper.
  Future<AgentResponse> respond(
    AgentIntent intent,
    Map<String, String> args,
  ) async {
    final result = await run(intent: intent, args: args);
    return result.response;
  }

  /// Executes a full turn for [intent]/[args].
  ///
  /// [buildResponse] supplies the deterministic card (produced by the
  /// existing response builder, whose engine numbers stay authoritative).
  Future<AgentTurnResult> run({
    required AgentIntent intent,
    required Map<String, String> args,
    String? userText,
  }) async {
    final requestId = AgentRequestIds.next();
    final startedAt = DateTime.now();
    final started = Stopwatch()..start();

    // ---- input guard: injection is answered, never obeyed ----
    var injectionBlocked = false;
    if (userText != null) {
      final verdict = SafetyVerifier.checkInput(userText);
      if (!verdict.allowed) {
        injectionBlocked = true;
        final trace = _trace(
          requestId,
          intent,
          const [],
          const [],
          const [],
          0,
          started.elapsed,
          Duration.zero,
          VerificationOutcome.rejectedSafety,
          reason: verdict.reason,
          startedAt: startedAt,
          injectionBlocked: true,
        );
        return AgentTurnResult(
          response: _injectionResponse(),
          trace: trace,
          usedDeterministicFallback: true,
        );
      }
    }

    // ---- intent plan: validated against the registry ----
    final plan = _intentToolPlans[intent] ?? const <String>[];
    final planErrors = AgentToolRegistry.validatePlan(plan, agentGrantedCapabilities);

    // ---- bounded tool loop ----
    final results = <ToolResult<Object?>>[];
    var rounds = 0;
    final toolWatch = Stopwatch()..start();
    if (planErrors.isEmpty) {
      for (final name in plan) {
        if (rounds >= AgentBudget.maxToolRounds) break;
        if (toolWatch.elapsed > AgentBudget.interactiveTimeout) break;
        rounds++;
        // Each tool receives ONLY the arguments its own schema declares.
        // Passing the whole intent-arg bag would fail strict validation for
        // tools that legitimately take no input.
        final r = await runner.run(name, _argsFor(name, args));
        results.add(r);
      }
    }
    toolWatch.stop();

    // ---- deterministic response (the fallback of record) ----
    final deterministic = await buildResponse(results, intent, args);

    // ---- language layer ----
    var outcome = VerificationOutcome.notApplicable;
    String? fallbackReason;
    var modelLatency = Duration.zero;

    if (!_languageLayerTypes.contains(deterministic.type) ||
        !client.isAvailable) {
      outcome = deterministic.type == AgentResponseType.text
          ? VerificationOutcome.notApplicable
          : VerificationOutcome.fallbackUnavailable;
      fallbackReason = client.isAvailable ? null : 'client_unavailable';
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        modelLatency,
        outcome,
        reason: fallbackReason,
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }

    // Build a minimal, sanitized context window.
    final aliases = AliasMap();
    final window = AgentContextWindow.build(
      facts: _factsFrom(results, deterministic, aliases),
      aliases: aliases,
      recentTransactions: _recentFrom(results),
      maxRecent: AgentBudget.maxRecentTransactions,
    );

    final messages = <LlmMessage>[
      LlmMessage.system(AgentSystemPrompt.masterSystemPrompt),
      LlmMessage.system(AgentDraftSchema.systemInstruction),
      LlmMessage.system(
          'SCHEMA: ${AgentDraftSchema.jsonSchema}'),
      LlmMessage.system(window.toPromptBlock()),
      if (memory.enabled) LlmMessage.system(memory.toPromptBlock()),
      if (userText != null) LlmMessage.user(userText),
      for (final r in results.where((r) => r.ok))
        LlmMessage.tool(
          r.toJson().toString(),
          toolName: r.tool,
          source: r.source.name,
          confidence: r.confidence.name,
        ),
    ];

    LlmCompletion completion;
    try {
      final modelWatch = Stopwatch()..start();
      completion = await client.complete(messages).timeout(AgentBudget.modelTimeout);
      modelWatch.stop();
      modelLatency = modelWatch.elapsed;
    } catch (_) {
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        Duration.zero,
        VerificationOutcome.fallbackUnavailable,
        reason: 'model_unavailable',
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }

    // ---- schema validation ----
    final parsed = StructuredDraftParser.parse(completion.text);
    if (!parsed.isOk) {
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        modelLatency,
        VerificationOutcome.rejectedSchema,
        reason: parsed.rejection?.name,
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }
    final draft = parsed.draft!;

    // ---- tool honesty + placeholder resolution ----
    final toolsRan = results.where((r) => r.ok).map((r) => r.tool).toSet();
    if (!draft.usedTools.every(toolsRan.contains)) {
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        modelLatency,
        VerificationOutcome.rejectedPlaceholders,
        reason: 'claimed_tool_not_run',
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }

    final factStrings = _factStringsFrom(results, deterministic);
    final headline = PlaceholderResolver.resolve(draft.headline, factStrings);
    final text = PlaceholderResolver.resolve(draft.text, factStrings);
    if (headline == null || text == null) {
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        modelLatency,
        VerificationOutcome.rejectedPlaceholders,
        reason: 'unresolved_placeholder',
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }

    // ---- numeric grounding: every typed figure must be tool-supported ----
    final trusted = NumericVerifier.trustedNumbers(results);
    final numeric = NumericVerifier.verify(
      headline: headline,
      text: text,
      trusted: trusted,
    );
    if (!numeric.grounded) {
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        modelLatency,
        VerificationOutcome.rejectedNumbers,
        reason: numeric.reason,
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }

    // ---- safety policy ----
    final safety = SafetyVerifier.checkResponse(headline, text);
    if (!safety.allowed) {
      final trace = _trace(
        requestId,
        intent,
        TraceProjection.names(results),
        TraceProjection.succeeded(results),
        TraceProjection.failed(results),
        rounds,
        toolWatch.elapsed,
        modelLatency,
        VerificationOutcome.rejectedSafety,
        reason: safety.reason,
        startedAt: startedAt,
        responseType: deterministic.type.name,
        injectionBlocked: injectionBlocked,
      );
      return AgentTurnResult(
        response: deterministic,
        trace: trace,
        usedDeterministicFallback: true,
      );
    }

    final trace = _trace(
      requestId,
      intent,
      TraceProjection.names(results),
      TraceProjection.succeeded(results),
      TraceProjection.failed(results),
      rounds,
      toolWatch.elapsed,
      modelLatency,
      VerificationOutcome.passed,
      startedAt: startedAt,
      responseType: deterministic.type.name,
      injectionBlocked: injectionBlocked,
    );
    return AgentTurnResult(
      response: deterministic.copyWith(headline: headline, text: text),
      trace: trace,
      usedDeterministicFallback: false,
    );
  }

  /// Payment-failure grounding helper: the failure code is the only source of
  /// the reason. Used by the response builder, never by the model.
  static PaymentFailureCode? failureCodeFrom(Map<String, String> args) {
    final raw = args['failureCode'];
    if (raw == null || raw.trim().isEmpty) return null;
    return PaymentFailureMapper.fromName(raw.trim());
  }

  AgentTrace _trace(
    String requestId,
    AgentIntent intent,
    List<String> selected,
    List<String> succeeded,
    List<String> failed,
    int rounds,
    Duration toolLatency,
    Duration modelLatency,
    VerificationOutcome outcome, {
    String? reason,
    required DateTime startedAt,
    String? responseType,
    bool injectionBlocked = false,
  }) {
    final t = AgentTrace(
      requestId: requestId,
      intent: intent.name,
      toolsSelected: selected,
      toolsSucceeded: succeeded,
      toolsFailed: failed,
      toolRounds: rounds,
      toolLatency: toolLatency,
      modelLatency: modelLatency,
      verification: outcome,
      startedAt: startedAt,
      fallbackReason: reason,
      responseType: responseType,
      memoryUsed: memory.enabled,
      injectionBlocked: injectionBlocked,
    );
    traceSink.record(t);
    return t;
  }

  /// Projects the intent's argument bag onto a single tool's schema.
  ///
  /// Strict per-tool validation is the point: a tool never receives keys it
  /// did not declare, so a model cannot smuggle parameters across tools.
  Map<String, String> _argsFor(String tool, Map<String, String> args) {
    final spec = AgentToolRegistry.specFor(tool);
    if (spec == null || spec.allowedArgs.isEmpty) return const {};
    final out = <String, String>{};
    args.forEach((k, v) {
      if (spec.allowedArgs.contains(k)) out[k] = v;
    });
    return out;
  }

  /// Neutral answer to an injection attempt. Never scolds, never obeys.
  AgentResponse _injectionResponse() => const AgentResponse(
        type: AgentResponseType.text,
        headline: 'Here is what your data shows',
        text: 'I answer questions about your verified Studentpe data and '
            'prepare actions for you to confirm. Try asking about your '
            'spending, safe-to-spend, goals or group balances.',
        usedTools: ['router'],
      );

  Map<String, Object?> _factsFrom(
    Iterable<ToolResult<Object?>> results,
    AgentResponse deterministic,
    AliasMap aliases,
  ) {
    final facts = <String, Object?>{};
    for (final r in results) {
      if (!r.ok) continue;
      _flatten(r.tool, r.data, facts);
    }
    final sim = deterministic.simulation;
    if (sim != null) {
      facts['safe_daily.before'] = sim.safeBefore.round();
      facts['safe_daily.after'] = sim.safeAfter.round();
      facts['balance.after'] = sim.balanceAfter.round();
      facts['run_out.before'] = sim.runOutBefore;
      facts['run_out.after'] = sim.runOutAfter;
      facts['price'] = sim.price.round();
    }
    final safe = deterministic.safeSpend;
    if (safe != null) {
      facts['safe_daily.today'] = safe.safe.round();
      facts['spent.today'] = safe.spent.round();
    }
    final goal = deterministic.goal;
    if (goal != null) {
      facts['goal.saved'] = goal.saved.round();
      facts['goal.target'] = goal.target.round();
      facts['goal.progress'] = '${goal.progressPct}%';
      facts['goal.days'] = aliases.aliasFor(goal.name);
    }
    final spend = deterministic.safeSpend;
    if (spend != null && facts['safe_daily.today'] == null) {
      facts['safe_daily.today'] = spend.safe.round();
    }
    return facts;
  }

  /// Placeholder facts are pre-formatted strings (the model never formats
  /// money, and never sees a raw double where a rupee value is expected).
  Map<String, String> _factStringsFrom(
    Iterable<ToolResult<Object?>> results,
    AgentResponse deterministic,
  ) {
    final facts = <String, String>{};
    final sim = deterministic.simulation;
    if (sim != null) {
      facts['safe_daily.before'] = '₹${sim.safeBefore.round()}';
      facts['safe_daily.after'] = '₹${sim.safeAfter.round()}';
      facts['balance.before'] = '₹${sim.balanceBefore.round()}';
      facts['balance.after'] = '₹${sim.balanceAfter.round()}';
      facts['run_out.before'] = sim.runOutBefore;
      facts['run_out.after'] = sim.runOutAfter;
      facts['price'] = '₹${sim.price.round()}';
    }
    final safe = deterministic.safeSpend;
    if (safe != null) {
      facts['safe_daily.today'] = '₹${safe.safe.round()}';
      facts['spent.today'] = '₹${safe.spent.round()}';
    }
    final goal = deterministic.goal;
    if (goal != null) {
      facts['goal.saved'] = '₹${goal.saved.round()}';
      facts['goal.target'] = '₹${goal.target.round()}';
      facts['goal.progress'] = '${goal.progressPct}%';
    }
    for (final r in results) {
      if (!r.ok) continue;
      _flattenStrings(r.tool, r.data, facts);
    }
    return facts;
  }

  void _flatten(String prefix, Object? node, Map<String, Object?> out) {
    if (node == null) return;
    if (node is num || node is bool || node is String) {
      out['$prefix.value'] = node;
      return;
    }
    if (node is Iterable) {
      for (var i = 0; i < node.length; i++) {
        _flatten('$prefix.$i', node.elementAt(i), out);
      }
      return;
    }
    if (node is Map) {
      node.forEach((k, v) => _flatten('$prefix.$k', v, out));
      return;
    }
    // Typed payload objects: expose their numeric fields via toJson-free
    // reflection-free accessors where available.
    if (node is SafeBudgetFacts) {
      out['safe_daily.current'] = node.safeDaily.round();
      out['spent.current'] = node.spentToday.round();
    } else if (node is RunwayFacts) {
      out['runway.days'] = node.daysLeft;
      out['runway.label'] = node.runOutLabel;
    } else if (node is AlertFacts) {
      out['alert.spent'] = node.spentToday.round();
      out['alert.level'] = node.label;
    } else if (node is GoalProjectionFacts) {
      out['goal.days_to_finish'] = node.daysToFinish;
      out['goal.required_daily'] = node.requiredDaily.round();
    } else if (node is GroupBalanceFacts) {
      out['group.owed_to_you'] = node.owedToYouTotal.round();
      out['group.you_owe'] = node.youOweTotal.round();
      out['group.transfers'] = node.settlementPlan.length;
    } else if (node is SimulationFacts) {
      out['simulation.safe_before'] = node.safeBefore.round();
      out['simulation.safe_after'] = node.safeAfter.round();
      out['simulation.balance_after'] = node.balanceAfter.round();
      out['simulation.shift_days'] = node.runwayShiftDays;
    } else if (node is SpendSummaryFacts) {
      out['spend.month'] = node.monthSpent.round();
      out['spend.avg_daily'] = node.avgDailySpent.round();
      out['spend.top_category'] = node.topCategory ?? 'none';
    } else if (node is LeakageFacts) {
      out['leakage.total'] = node.smallSpendTotal.round();
      out['leakage.count'] = node.smallSpendCount;
    } else if (node is PeriodComparisonFacts) {
      out['compare.current'] = node.currentMonthSpent.round();
      out['compare.previous'] = node.previousMonthSpent.round();
    }
  }

  void _flattenStrings(
      String prefix, Object? node, Map<String, String> out) {
    if (node == null) return;
    if (node is num) {
      out['$prefix.value'] = '₹${node.round()}';
      return;
    }
    if (node is String) {
      out['$prefix.value'] = UntrustedToolData.sanitize(node);
      return;
    }
    if (node is SafeBudgetFacts) {
      out['safe_daily.current'] = '₹${node.safeDaily.round()}';
      out['spent.current'] = '₹${node.spentToday.round()}';
    } else if (node is RunwayFacts) {
      out['runway.label'] = node.runOutLabel;
    } else if (node is AlertFacts) {
      out['alert.level'] = node.label;
    } else if (node is SimulationFacts) {
      out['simulation.shift_days'] = '${node.runwayShiftDays}';
    } else if (node is GoalProjectionFacts) {
      out['goal.days_to_finish'] = '${node.daysToFinish}';
    } else if (node is GroupBalanceFacts) {
      out['group.owed_to_you'] = '₹${node.owedToYouTotal.round()}';
      out['group.you_owe'] = '₹${node.youOweTotal.round()}';
    } else if (node is SpendSummaryFacts) {
      out['spend.month'] = '₹${node.monthSpent.round()}';
      out['spend.top_category'] = node.topCategory ?? 'none';
    }
  }

  List<Map<String, Object?>> _recentFrom(Iterable<ToolResult<Object?>> results) {
    for (final r in results) {
      final data = r.data;
      if (data is TransactionSearchFacts) {
        return data.matches
            .map((m) => <String, Object?>{
                  'label': m.label,
                  'category': m.category,
                  'amount': m.amount,
                })
            .toList();
      }
    }
    return const [];
  }
}

/// Minimal memory seam so the orchestrator does not depend on the store
/// implementation (tests can pass a disabled memory).
class AgentMemoryLike {
  final bool enabled;
  const AgentMemoryLike({this.enabled = false});

  String toPromptBlock() => '';
}

class _NoopTraceSink extends AgentTraceSink {
  const _NoopTraceSink();
  @override
  void record(AgentTrace trace) {}
  @override
  List<AgentTrace> get traces => const [];
}
