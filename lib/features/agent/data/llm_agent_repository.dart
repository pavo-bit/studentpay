import '../domain/agent_models.dart';
import '../llm/agent_response_contract.dart';
import '../llm/agent_system_prompt.dart';
import 'agent_repository.dart';

// Legacy language-model seam, retained because existing tests and any
// future caller may still pass an [AgentLanguageModel].
//
// PRODUCTION PATH NOTE: the shipped agent now runs through
// `AgentOrchestrator` (agent_orchestrator.dart), which adds the tool
// registry, bounded loop, structured-output schema, numeric verification and
// safety verification that this decorator never had. This class remains as a
// thin adapter so older integrations keep compiling; new code should use
// [AgentOrchestrator] with an [LlmClient].

/// Legacy contract: draft headline/text with {{placeholders}}.
abstract class AgentLanguageModel {
  const AgentLanguageModel();

  /// Draft headline/text for [intent] given verified [facts].
  /// Must not type literal financial figures — placeholders only.
  Future<LanguageDraft> complete({
    required AgentIntent intent,
    required FactMap facts,
  });
}

/// Deterministic stand-in: fixed copy per intent with placeholders.
/// Proves the contract loop without any network or model.
class TemplateLanguageModel extends AgentLanguageModel {
  const TemplateLanguageModel();

  @override
  Future<LanguageDraft> complete({
    required AgentIntent intent,
    required FactMap facts,
  }) async {
    await Future.delayed(const Duration(milliseconds: 120));
    switch (intent) {
      case AgentIntent.afford:
        return const LanguageDraft(
          headline: 'That purchase would make the month tighter',
          text: 'Your safe daily budget would move from '
              '{{safe_daily.before}} to {{safe_daily.after}}, '
              'and run-out from {{run_out.before}} to {{run_out.after}}.',
          usedTools: ['simulate_purchase', 'get_safe_budget', 'get_runway'],
        );
      case AgentIntent.safeToday:
        return const LanguageDraft(
          headline: 'Your safe spending room today',
          text: 'You can safely spend about {{safe_daily.today}} today '
              '({{spent.today}} spent so far).',
          usedTools: ['get_safe_budget', 'get_today_spend'],
        );
      case AgentIntent.goalStatus:
        return const LanguageDraft(
          headline: 'Your goal is on track',
          text: '{{goal.saved}} saved of {{goal.target}} '
              '({{goal.progress}} complete).',
          usedTools: ['get_goals'],
        );
      default:
        return const LanguageDraft(
          headline: 'Here is what I found',
          text: 'These figures come straight from your verified data.',
          usedTools: ['router'],
        );
    }
  }
}

/// Legacy decorator: engine first, language second, verifier last.
///
/// Kept for compatibility. Unlike the orchestrator, this path validates
/// only placeholders and tool honesty — it does NOT scan for typed numbers —
/// which is why it is no longer the shipped implementation. See
/// `AgentOrchestrator` + `NumericVerifier` for the hardened path.
class LlmAgentRepository extends AgentRepository {
  final AgentRepository inner;
  final AgentLanguageModel lm;
  const LlmAgentRepository({required this.inner, required this.lm});

  @override
  AgentSnapshot snapshot() => inner.snapshot();

  @override
  bool get failNext => inner.failNext;

  @override
  Future<String> saveExpense(ExpenseDraft draft) =>
      inner.saveExpense(draft);

  /// Facts the app vouches for, built ONLY from the engine payload.
  /// Currency formatted here — the model never formats money.
  FactMap factsFor(AgentResponse engine) {
    final facts = <String, String>{
      'prompt.version': AgentSystemPrompt.version,
    };
    final sim = engine.simulation;
    if (sim != null) {
      facts['safe_daily.before'] =
          '₹${sim.safeBefore.toStringAsFixed(0)}';
      facts['safe_daily.after'] =
          '₹${sim.safeAfter.toStringAsFixed(0)}';
      facts['run_out.before'] = sim.runOutBefore;
      facts['run_out.after'] = sim.runOutAfter;
      facts['balance.after'] =
          '₹${sim.balanceAfter.toStringAsFixed(0)}';
    }
    final goal = engine.goal;
    if (goal != null) {
      facts['goal.saved'] = '₹${goal.saved.toStringAsFixed(0)}';
      facts['goal.target'] = '₹${goal.target.toStringAsFixed(0)}';
      facts['goal.progress'] = '${goal.progressPct}%';
    }
    if (engine.type == AgentResponseType.safeSpend) {
      final s = inner.snapshot();
      facts['safe_daily.today'] = '₹${s.safeToday.toStringAsFixed(0)}';
      facts['spent.today'] = '₹${s.spentToday.toStringAsFixed(0)}';
    }
    return facts;
  }

  @override
  Future<AgentResponse> respond(
    AgentIntent intent,
    Map<String, String> args,
  ) async {
    final engine = await inner.respond(intent, args);
    // Deterministic card types are already the final product.
    if (engine.type != AgentResponseType.purchaseSimulation &&
        engine.type != AgentResponseType.safeSpend &&
        engine.type != AgentResponseType.goalProgress) {
      return engine;
    }
    final facts = factsFor(engine);
    late final LanguageDraft draft;
    try {
      draft = await lm.complete(intent: intent, facts: facts);
    } catch (_) {
      return engine; // model failure → engine copy stands
    }
    final ok = ResponseVerifier.verify(
      intent: intent,
      draft: draft,
      toolsRan: engine.usedTools.toSet(),
      facts: facts,
    );
    if (!ok) return engine; // unverifiable → engine copy stands
    final headline =
        PlaceholderResolver.resolve(draft.headline, facts)!;
    final text = PlaceholderResolver.resolve(draft.text, facts)!;
    return engine.copyWith(headline: headline, text: text);
  }
}
