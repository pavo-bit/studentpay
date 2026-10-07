import '../domain/agent_models.dart';
import '../llm/agent_response_contract.dart';
import '../tools/agent_tools.dart';

/// Agent backend boundary.
///
/// Production implementation composes deterministic engine results
/// (FinancialRepository / TransactionRepository / GoalRepository /
/// SplitRepository, preferably via secure RPC) and optionally an LLM for
/// intent parsing + explanation text. The UI only ever sees [AgentSnapshot]
/// and [AgentResponse] — it never calculates money and never calls tools
/// directly. Write operations ([saveExpense] etc.) execute here, only after
/// the controller obtains explicit user confirmation.
abstract class AgentRepository {
  const AgentRepository();

  AgentSnapshot snapshot();

  /// Runs the deterministic tool pipeline for [intent] and returns the
  /// structured response. Implementations await real tool latency; the mock
  /// uses short staged delays behind the same async boundary.
  Future<AgentResponse> respond(
    AgentIntent intent,
    Map<String, String> args,
  );

  /// Persists a confirmed expense draft. Returns a reference string.
  Future<String> saveExpense(ExpenseDraft draft);

  /// Test/failure hook: when true the next [respond] throws.
  bool get failNext;
}

/// Deterministic keyword router: text → (intent, args).
///
/// Deliberately rule-based so behavior is testable. An NLU/LLM layer can
/// replace [route] later without touching the controller or UI — quick
/// actions already bypass it by passing intents directly.
abstract final class AgentRouter {
  static final _amount = RegExp(r'₹?\s?(\d[\d,]*)');

  static double? parseAmount(String text) {
    final m = _amount.firstMatch(text);
    if (m == null) return null;
    return double.tryParse(m.group(1)!.replaceAll(',', ''));
  }

  static ({AgentIntent intent, Map<String, String> args}) route(
      String text) {
    // Scope boundary first (§23): cannot be bypassed by phrasing.
    if (ScopeGuard.isOutOfScope(text)) {
      return (intent: AgentIntent.outOfScope, args: const {});
    }
    final t = text.toLowerCase();
    final amount = parseAmount(text);
    final args =
        amount != null ? {'amount': amount.toStringAsFixed(0)} : <String, String>{};

    // Hinglish/Hindi afford cues: "kharid sakta hu", "le lu", "afford hai".
    final hinglishAfford = RegExp(
      r'(kharid|khareed|len\s+lu|le\s+sakta|le\s+sak\s+ta|lena\s+chahiye|'
      r'pakka|afford\s+hai|kya\s+main\s+le)',
      caseSensitive: false,
    ).hasMatch(t);

    if (t.contains('afford') ||
        t.contains('can i buy') ||
        t.contains('should i buy') ||
        (t.contains('buy') && amount != null) ||
        (hinglishAfford && amount != null)) {
      if (amount == null) {
        return (
          intent: AgentIntent.unknown,
          args: {'hint': 'afford'}
        );
      }
      // Carry a best-effort item name: text before "for ₹X", after "buy",
      // or (Hinglish) the noun between "me/ka" and the amount.
      final item = _itemName(text) ?? _hinglishItem(text) ?? 'Item';
      args['item'] = item;
      return (intent: AgentIntent.afford, args: args);
    }
    if (t.contains('spend today') ||
        t.contains('safe to spend') ||
        t.contains('how much can i spend')) {
      return (intent: AgentIntent.safeToday, args: const {});
    }
    // Grounded payment-failure explanations: the reason always comes from
    // the structured PaymentResult, never from the language layer.
    // Checked before the generic "why" diagnostic so payment questions
    // do not misroute to run-out analysis.
    if (t.contains('payment') &&
        (t.contains('fail') ||
            t.contains('declin') ||
            t.contains('not sent') ||
            t.contains('unsuccessful') ||
            t.contains('why'))) {
      final pfArgs = <String, String>{};
      if (amount != null) pfArgs['amount'] = amount.toStringAsFixed(0);
      return (intent: AgentIntent.paymentFailed, args: pfArgs);
    }
    if (t.contains('running out') ||
        t.contains('run out') ||
        t.contains('where did') ||
        t.contains('where is my money') ||
        t.contains('why')) {
      return (intent: AgentIntent.whyRunningOut, args: const {});
    }
    if (t.contains('goal') ||
        t.contains('phone') ||
        t.contains('saving') ||
        // Cash-buffer question, not an investment product: ScopeGuard
        // already strips "emergency fund(s)" before its own match, so by
        // the time routing reaches here an "emergency" mention is safe to
        // treat as a savings/goal question. Investment phrasing
        // ("… invest …", "mutual fund", …) never reaches here — it routes
        // out-of-scope first.
        t.contains('emergency')) {
      return (intent: AgentIntent.goalStatus, args: const {});
    }
    if (t.contains('owe') ||
        t.contains('owes') ||
        t.contains('split') ||
        t.contains('settle') ||
        t.contains('reminder')) {
      if (t.contains('split') && amount != null) {
        return (intent: AgentIntent.splitExpense, args: args);
      }
      return (intent: AgentIntent.groupBalances, args: const {});
    }
    if ((t.contains('biryani') ||
            t.contains('paid') ||
            t.contains('spent') ||
            t.contains('kal') ||
            t.contains('yesterday')) &&
        amount != null) {
      // Reply-style matching (§24): Hinglish in → Hinglish out.
      if (AgentLanguageDetect.detect(text) == AgentLanguage.hinglish) {
        args['hinglish'] = 'true';
      }
      return (intent: AgentIntent.logExpense, args: args);
    }
    if (amount != null && t.trim().length < 24) {
      // Bare amount (e.g. chip tap) → treat as afford query.
      args['item'] = 'Item';
      return (intent: AgentIntent.afford, args: args);
    }
    return (intent: AgentIntent.unknown, args: const {});
  }

  static String? _itemName(String text) {
    final forMatch =
        RegExp(r'(buy|for)\s+(.+?)\s+for\s+₹', caseSensitive: false)
            .firstMatch(text);
    if (forMatch != null) return _title(forMatch.group(2)!);
    final buyMatch =
        RegExp(r'buy\s+(?:these\s+|this\s+)?(.+?)(?:\s+for|\s*$)',
                caseSensitive: false)
            .firstMatch(text);
    if (buyMatch != null && buyMatch.group(1)!.trim().isNotEmpty) {
      return _title(buyMatch.group(1)!);
    }
    return null;
  }

  /// Hinglish item: "₹1500 me shoes kharid" / "₹1500 ka shoes le lu".
  static String? _hinglishItem(String text) {
    final m = RegExp(
      r'(?:me|ka|ki|ke)\s+([a-z][a-z\s]{1,20}?)\s+(?:kharid|khareed|le\s|sak)',
      caseSensitive: false,
    ).firstMatch(text);
    if (m == null) return null;
    final v = _title(m.group(1)!);
    return v == 'Item' ? null : v;
  }

  static String _title(String s) {
    final stop = {'these', 'this', 'the', 'a', 'an', 'my'};
    final w = s
        .trim()
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
    while (w.length > 1 && stop.contains(w.first.toLowerCase())) {
      w.removeAt(0);
    }
    if (w.isEmpty) return 'Item';
    return w.map((e) => e[0].toUpperCase() + e.substring(1).toLowerCase()).join(' ');
  }
}

/// Demo repository: the shared response builder over demo-persona tools.
///
/// Previously this class hardcoded every figure inline. It now delegates
/// to [buildAgentResponse] with [AgentTools.demo] — the same typed tools
/// and pure engines production uses, fed demo inputs (2460-persona).
/// Outputs are unchanged; only the calculation path moved.
///
/// DEMO ONLY: the shipped app uses `RegistryAgentRepository`, which reads
/// real repositories. This class remains for tests and offline preview.
class MockAgentRepository extends AgentRepository {
  final AgentTools tools;
  bool _failNext = false;

  MockAgentRepository({AgentTools? tools})
      : tools = tools ?? AgentTools.demo();

  /// Test/demo hook to exercise the error state once.
  void failOnce() => _failNext = true;

  @override
  bool get failNext => _failNext;

  /// Legacy accessor kept for diagnostics; prefer tools.getSnapshot().
  AgentSnapshot get demoSnapshot => tools.getSnapshot();

  @override
  AgentSnapshot snapshot() => tools.getSnapshot();

  @override
  Future<AgentResponse> respond(
    AgentIntent intent,
    Map<String, String> args,
  ) async {
    if (_failNext) {
      _failNext = false;
      await Future.delayed(const Duration(milliseconds: 200));
      throw Exception('agent-tool-failure');
    }
    // Staged latency mirrors the controller's tool steps; production
    // awaits real RPCs at the same boundary inside the tools.
    await Future.delayed(const Duration(milliseconds: 220));
    await Future.delayed(const Duration(milliseconds: 200));
    return buildAgentResponse(tools, intent, args);
  }

  @override
  Future<String> saveExpense(ExpenseDraft draft) async {
    await Future.delayed(const Duration(milliseconds: 300));
    return 'EXP-${DateTime.now().millisecondsSinceEpoch}';
  }
}
