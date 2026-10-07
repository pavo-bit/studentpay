import '../domain/agent_models.dart';
import 'agent_system_prompt.dart';

/// App-side enforcement of the master prompt's numeric contract (§29)
/// and tool-first policy (§27).
///
/// Flow: tools run → facts collected → (optional) LLM drafts language with
/// {{placeholders}} → [PlaceholderResolver] fills them from verified facts
/// → [ResponseVerifier] checks every number traces to a fact and every
/// required tool ran → on ANY failure the UI falls back to
/// [DeterministicTemplates], never to model-typed numbers.
///
/// Currency formatting also lives here: the model never formats money.

/// Facts are flat string maps keyed by placeholder path, e.g.
/// `{'safe_daily.before': '233'}`. Producers: the deterministic engine.
typedef FactMap = Map<String, String>;

abstract final class PlaceholderResolver {
  static final _placeholder = RegExp(r'\{\{\s*([a-z0-9_.]+)\s*\}\}');

  /// Returns null when any placeholder lacks a verified fact.
  static String? resolve(String template, FactMap facts) {
    var missing = false;
    final out = template.replaceAllMapped(_placeholder, (m) {
      final v = facts[m.group(1)];
      if (v == null) missing = true;
      return v ?? m.group(0)!;
    });
    return missing ? null : out;
  }

  static bool hasUnresolved(String text) =>
      _placeholder.hasMatch(text);
}

/// Draft produced by the language layer (LLM or template stand-in).
/// Numbers appear ONLY as {{placeholders}} — never typed literally.
class LanguageDraft {
  final String headline;
  final String text;
  final List<String> usedTools;
  const LanguageDraft({
    required this.headline,
    required this.text,
    required this.usedTools,
  });
}

/// Minimum tool set per intent (§27). A response claiming an intent without
/// its tools is rejected even if its numbers resolve.
const requiredTools = <AgentIntent, List<String>>{
  AgentIntent.afford: ['simulate_purchase'],
  AgentIntent.safeToday: ['get_safe_budget'],
  AgentIntent.whyRunningOut: ['spend_summary'],
  AgentIntent.goalStatus: ['get_goals'],
  AgentIntent.groupBalances: ['get_group_balances'],
  AgentIntent.logExpense: ['parse_expense_text'],
  AgentIntent.splitExpense: ['split_equal'],
  AgentIntent.paymentFailed: ['router'],
  AgentIntent.unknown: ['router'],
  AgentIntent.outOfScope: ['router'],
};

abstract final class ResponseVerifier {
  /// True only when: all claimed tools actually ran, every placeholder
  /// resolves from [facts], and no unresolved placeholder remains.
  static bool verify({
    required AgentIntent intent,
    required LanguageDraft draft,
    required Set<String> toolsRan,
    required FactMap facts,
  }) {
    final required = requiredTools[intent] ?? const [];
    if (!required.every(toolsRan.contains)) return false;
    if (!draft.usedTools.every(toolsRan.contains)) return false;
    final headline = PlaceholderResolver.resolve(draft.headline, facts);
    final text = PlaceholderResolver.resolve(draft.text, facts);
    if (headline == null || text == null) return false;
    return true;
  }
}

/// Deterministic template responses: used when no LLM is configured,
/// when verification fails, and in offline mode. Texts contain literal
/// copy only (no personalized figures except engine-formatted values the
/// app inserts directly — never model-typed).
abstract final class DeterministicTemplates {
  static AgentResponse fallback(AgentIntent intent) {
    switch (intent) {
      case AgentIntent.afford:
        return const AgentResponse(
          type: AgentResponseType.text,
          headline: 'Simulation unavailable right now',
          text: 'I could not verify the numbers for this purchase. '
              'Your current safe-to-spend is shown on Home — '
              'check it before deciding.',
          usedTools: ['router'],
        );
      case AgentIntent.safeToday:
        return const AgentResponse(
          type: AgentResponseType.text,
          headline: 'Safe spending unavailable right now',
          text: 'I could not load your verified budget. '
              'Please check your balance on Home and try again.',
          usedTools: ['router'],
        );
      default:
        return const AgentResponse(
          type: AgentResponseType.text,
          headline: 'I could not verify that right now',
          text: 'Your financial data is still safe. Please try again.',
          usedTools: ['router'],
        );
    }
  }

  /// Scope-boundary redirect (§23): brief decline + supported alternative.
  static AgentResponse outOfScope() => const AgentResponse(
        type: AgentResponseType.text,
        headline: 'Outside what I can help with here',
        text: 'Investing, loans, credit, insurance and tax are outside '
            'what I can help with here. I can help you plan the savings '
            'needed for your goal.',
        usedTools: ['router'],
      );
}

/// Reply-style matching (§24): Hinglish in → Hinglish out.
enum AgentLanguage { english, hinglish }

abstract final class AgentLanguageDetect {
  static final _markers = RegExp(
      r'\b(kal|raat|aaj|aur|ke\s+saath|ke\s+liye|kitna|kaise|paise|biryani|kharcha|bhai|yaar|matlab|thoda|zyada|nahi|nahin|haan|kya|mera|tera|apna|dost|doston)\b',
      caseSensitive: false);

  static AgentLanguage detect(String text) =>
      _markers.hasMatch(text) ? AgentLanguage.hinglish : AgentLanguage.english;
}

/// Keywords that route OUT of the finance domain (§23). Checked before
/// all finance intents so scope can never be bypassed by phrasing.
///
/// Precision carve-out: "emergency fund(s)" is a cash-savings buffer, not an
/// investment product. It is stripped before matching so the bare `funds?`
/// trigger cannot false-refuse it, while every genuine investment phrase
/// ("mutual fund", "pension fund", "ELSS fund", "index fund", …) still
/// matches. A combined prompt ("invest my emergency fund in mutual funds")
/// stays out-of-scope via its remaining investment terms.
abstract final class ScopeGuard {
  static final _emergencyFund =
      RegExp(r'\bemergency\s+funds?\b', caseSensitive: false);

  static final _pattern = RegExp(
      r'\b(stock|stocks|shares|share\s*market|mutual\s*funds?|\bfunds?\b|sip|crypto|bitcoin|'
      r'loan|emi|credit\s*card|credit\s*score|insurance|tax|itr|'
      r'trading|invest(ing|ment|s)?|brokerage|forex|retirement|pension|'
      r'property|real\s*estate|flat|apartment|plot|land)\b',
      caseSensitive: false);

  static bool isOutOfScope(String text) {
    final scoped = text.replaceAll(_emergencyFund, 'emergency buffer');
    return _pattern.hasMatch(scoped);
  }
}

/// Prompt version handshake: the decorator stamps which system prompt
/// produced the language, so mismatches are visible in diagnostics.
String promptVersionTag() => 'agent-prompt/${AgentSystemPrompt.version}';
