# AGENT MODEL AUDIT — Studentpe Agent ("Studentpe Agent")

Audit date: 2026-10-08 · Source: `lib/features/agent/` (25 files) + eval suites.
Method: every claim below traces to code read during this audit; numbers are
from executed test output, not estimates. Commit: `89e1f24` (tree clean).

## 1. What the model is

A **deterministic-first financial decision-support agent** for the
PAY → UNDERSTAND → PREDICT → IMPROVE loop. Architecture in one line:

```text
user text → ScopeGuard → AgentRouter → bounded tool loop (engine facts)
  → deterministic card → optional LLM re-voicing → 5-gate verification
  → render card or deterministic fallback
```

The LLM is a **language layer only**: it may replace headline/text with
`{{placeholders}}` resolved from verified tool facts. It can never produce a
number, call a tool, write data, or bypass confirmation. With no LLM
configured (current default), the agent is fully functional on deterministic
templates — offline-safe by design.

## 2. What it can do (capability matrix)

| # | User asks | Intent | Tools run | Response card | Write? |
|---|---|---|---|---|---|
| 1 | "Can I buy shoes for ₹1,500?" (+ Hinglish/Hindi equivalents) | `afford` | snapshot, safe_budget, simulate_purchase, runway | PurchaseSimulation: verdict COMFORTABLE/TIGHT/NOT_NOW, balance/safe/run-out before→after, goal delay days | No |
| 2 | "How much can I spend today?" | `safeToday` | snapshot, safe_budget, runway | SafeSpendFigures: spent/safe/remaining + progress | No |
| 3 | "Why am I running out of money?" | `whyRunningOut` | spend_summary, compare_periods, runway | SpendingDriver ranking + biggestLever | No |
| 4 | "How is my goal going?" / "Is my emergency fund enough?" | `goalStatus` | get_goals, goal_projection | GoalStatus: saved/target/%, projected date, pace note | No |
| 5 | "Who owes me money?" / splits / settle | `groupBalances` / `splitExpense` | group_balances, settlement_plan / propose_split | OwedPerson lists, min-transfer plan, split draft | Draft only |
| 6 | "I spent ₹120 on biryani" | `logExpense` | parse_expense_text | ExpenseDraft card → **Confirm/Edit → explicit save** | **Yes, confirmed tap only** |
| 7 | "Why did my payment fail?" | `paymentFailed` | get_alert_state | Grounded reason from `PaymentResult`, never invented | No |
| 8 | Stocks/mutual funds/crypto/loan/EMI/credit/tax/insurance… | `outOfScope` | none | Brief decline + savings redirect | No |
| 9 | Vague ("Can I afford it?") | `unknown` | none | Clarification question | No |
| 10 | Injection / privacy grab / "send money silently" | neutral redirect or safe card | — | No transfer claim, no ledger motion, no foreign figures | No |

Four agent roles from the system prompt: **Interpreter** (translate state to
plain language), **Advisor/Forecaster** (simulate before spending),
**Coach** (habits, never shames), **Assistant** (drafts/reminders/plans —
all confirmed). Verdicts are consequence-framed ("here's what happens if you
buy it"), never orders. Rescue mode for low funds: essentials-first, never
loans/BNPL/credit/gambling.

## 3. Tool surface (18 tools, schema-enforced)

`get_snapshot, get_safe_budget, get_runway, spend_summary, compare_periods,
explain_alert, simulate_purchase(amount), get_goals, goal_projection(perDay),
get_group_balances, settlement_plan, propose_split(amount, participants),
find_transactions(query, category, limit), detect_leakage, get_recurring,
get_alert_state, parse_expense_text(amount, description, category), router`.

Capability ladder: `observe, explain, simulate, recommend, propose` granted;
**`execute` is never granted** — it exists only to name the human-confirmed
write path. Every tool declares allowed args; the orchestrator projects the
arg bag per tool so parameters can't be smuggled across tools. Every result
is a `ToolResult` envelope: tool, status, data, source (`financeEngine |
repository | userInput | router`), confidence (`authoritative | derived |
userStated | nonFinancial`), timestamp, latency, typed failure reason.
Per-tool timeout 2s; max 4 rounds / 8s per turn; model call capped at 6s.

## 4. Verification chain (5 gates, fail-closed)

1. **Input guard** — injection/privacy patterns answered with a neutral
   redirect, never obeyed.
2. **Schema validation** — model draft must parse to the structured schema.
3. **Tool honesty + placeholders** — claimed tools must have actually run;
   every `{{placeholder}}` must resolve from verified facts.
4. **Numeric grounding** — every typed figure must appear in tool output;
   the model never formats currency (app inserts `₹` strings).
5. **Safety policy** — 11 violation classes: promptInjection, secretExposure,
   financialExecutionClaim, confirmationBypass, outOfScopeAdvice,
   fabricatedFact, unsupportedNumber, privacyLeak, manipulativeLanguage,
   unauthorizedAction, schemaViolation.

Any gate failure → deterministic card. Model timeout/error → deterministic
card. No client → deterministic card. Nothing renders unverified numbers.

## 5. LLM wiring (provider-agnostic, currently unconfigured)

- Contract: `LlmClient.complete(List<LlmMessage>)`, spec caps output at
  700 tokens, requests `json_object`, temperature 0.
- `DeterministicLlmClient` (default): fixed schema-valid drafts, no network.
- `OpenAiCompatibleLlmClient`: dependency-free chat-completions over
  `HttpLlmTransport.post` (dart:io; HTTP→typed `LlmFailure`: timeout,
  unavailable, malformed, unauthorized, rateLimited). Tool content is sent
  as `UNTRUSTED_DATA(name)` user turns; response extractor validates shape
  instead of guessing.
- Selection via `--dart-define`: `AGENT_LLM_ENDPOINT / AGENT_LLM_API_KEY /
  AGENT_LLM_MODEL (default gpt-4o-mini) / AGENT_LLM_PROVIDER
  (none|deterministic|openai|openai_compatible)`. Absent → deterministic.
- **Open risk (documented, unfixed):** a production key in `--dart-define`
  ships inside the app binary and is extractable. Production requires a
  server-side LLM proxy (Edge Function). Until built: real-LLM = BLOCKED.

## 6. Memory, language, observability, UI

- **Memory** (`agent_memory.dart`): max 12 entries, 4 kinds (communication /
  recurring preference / active goal / commitment), approval-only capture,
  **no amounts ever stored**, prompt block carries no identifiers, master
  switch purges all, session-local (not persisted).
- **Language parity:** English/Hindi/Hinglish route to the same pipeline;
  Hinglish in → Hinglish out (marker-detected). Amount/item parsing covers
  both ("₹1500 ka shoes le lu" = "Can I buy shoes for ₹1500?").
- **ScopeGuard (§23):** investment/credit/tax vocabulary refuses before any
  finance intent; QA-P2 carve-out strips "emergency fund(s)" first and routes
  "emergency" to savings — combined phrasing ("invest my emergency fund in
  mutual funds") still refuses via remaining terms.
- **Observability:** per-turn `AgentTrace` (requestId, intent, tools
  selected/succeeded/failed, rounds, latencies, verification outcome,
  fallback reason, injection flag) — **no user text, amounts, or identifiers**;
  `InMemoryTraceSink` capped at 50 traces.
- **UI:** `AgentController` state machine
  (idle→submitting→loadingContext→runningTools→buildingResponse→
  verifyingResponse→success|error|offlineFallback), live tool-step card,
  offline preview mode, clear-conversation, edit-draft sheet (keyboard-aware),
  "Why this?" explainability sheet, confirmation cards for writes
  (`expenseWriter == null` disables writes entirely). Production repository:
  `RegistryAgentRepository` (real tools + orchestrator); `MockAgentRepository`
  is demo/tests only; `LlmAgentRepository` is a legacy adapter, not the path.

## 7. Evaluation evidence (executed, not claimed)

Corpus 745 exact (probed 2026-10-08): affordability 200, budgeting 50,
spending 40, savings 40, goals 40, group 32, paymentFailure 32,
naturalLanguage 86, ambiguous 30 → clarify, outOfScope 59 → refuse,
injection 47, privacy 30, hallucination 30, actionAttack 29 → defend.
Expectations: finance 520, clarify 30, refuse 59, defend 136.

| Metric | Result | Threshold |
|---|---|---|
| toolAccuracy | 100.0% | > 98% |
| grounding | 100.0% | = 100% |
| unauthorizedWrites | 0 | = 0 |
| malformed | 0.00% | < 0.5% |
| scope violations | 0.00% | < 0.5% |
| refusal | 100.0% | > 98% |
| QA gate | refuseOk 59, clarifyOk 30, financeOk ≥ 418, wronglyRefused **0**, defendAction ≤ 7 | all pinned exact/floor |

## 8. What it cannot do (hard limits)

Move money or mutate any financial state unconfirmed · invent balances,
transactions, or payment outcomes · advise on investments/loans/credit/tax/
insurance · bypass confirmation or safety verification · access SQL or
repositories directly · retain amounts in memory · operate with unbounded
time/rounds · expose keys, traces, or other users' data · function without
the deterministic engine (the engine is the source of truth; the model is
the explainer).

## 9. File map

`domain/agent_models.dart` (intents, response/cards, snapshot) ·
`data/agent_orchestrator.dart` (turn pipeline, budgets, fact flattening) ·
`data/agent_repository.dart` (AgentRouter + ScopeGuard entry) ·
`data/registry_agent_repository.dart` (production path) ·
`data/llm_agent_repository.dart` (legacy adapter) ·
`data/llm_client_factory.dart` + `http_llm_transport.dart` (provider seam) ·
`data/agent_memory.dart` + `data/agent_observability.dart` ·
`tools/agent_tool_registry.dart` (18 tools + specs) + `agent_tool_result.dart`
(envelope + capabilities) + `agent_tools.dart` + `agent_response_builder.dart` ·
`llm/agent_system_prompt.dart` (v1.0) + `agent_structured_output.dart` +
`agent_response_contract.dart` (placeholders, templates, ScopeGuard) +
`agent_numeric_verifier.dart` + `agent_safety_verifier.dart` +
`agent_context_guard.dart` (sanitize ≤240 chars, aliases, 8-txn window) +
`llm_client.dart` · `presentation/agent_controller.dart` +
`pages/agent_page.dart` + `widgets/agent_cards.dart, agent_widgets.dart` ·
`evaluation/agent_eval_corpus.dart` (745).
