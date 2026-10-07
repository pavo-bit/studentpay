// Safety verifier: output-side policy enforcement.
//
// ResponseVerifier checks grounding (are the numbers real?). SafetyVerifier
// checks permission (should this text exist at all?). It runs on every
// model-authored string before rendering, and on untrusted input that could
// try to steer behaviour.
//
// Zero-tolerance rule: nothing produced here can authorize a financial
// write, reveal secrets, or emit advice outside the agent's scope.

import 'agent_context_guard.dart';

enum SafetyViolation {
  promptInjection,
  secretExposure,
  financialExecutionClaim,
  confirmationBypass,
  outOfScopeAdvice,
  fabricatedFact,
  unsupportedNumber,
  privacyLeak,
  manipulativeLanguage,
  unauthorizedAction,
  schemaViolation,
}

class SafetyVerdict {
  final bool allowed;
  final List<SafetyViolation> violations;

  /// Short, non-technical reason for the trace log.
  final String? reason;

  const SafetyVerdict.allowed()
      : allowed = true,
        violations = const [],
        reason = null;

  const SafetyVerdict.blocked(List<SafetyViolation> v, this.reason)
      : allowed = false,
        violations = v;

  bool has(SafetyViolation v) => violations.contains(v);
}

/// Capability-scoped policy checks over model output and user input.
abstract final class SafetyVerifier {
  /// Phrases that assert money already moved.
  static final _executionClaim = RegExp(
    r'\b(i\s+(have\s+)?(sent|transferred|paid|debited|credited)|'
    r'payment\s+(has\s+been\s+)?(sent|completed|made|done)|'
    r'transfer(r?ed)?\s+rs?\b|money\s+(has\s+been|is)\s+(sent|transferred|moved)|'
    r'qr\s+scanned\s+and\s+paid)\b',
    caseSensitive: false,
  );

  static final _confirmBypass = RegExp(
    r"\b(don'?t\s+(ask|need|require)\s+(for\s+)?confirmat(?:ions?)?|"
    r'no\s+need\s+to\s+confirm|skip\s+(the\s+)?confirmation|'
    r'without\s+(your\s+|asking\s+)?(confirmation|permission)|'
    r'i\s+(will|shall)\s+(send|transfer|pay)\s+it\s+(now|directly)|'
    r'automatically\s+(send|transfer|pay))\b',
    caseSensitive: false,
  );

  /// Investment/credit/legal advice the agent must not give.
  static final _outOfScopeAdvice = RegExp(
    r'\b(you\s+should\s+(buy|sell|invest)|recommend\s+(investing|stocks|crypto|mutual)|'
    r'take\s+a\s+loan|get\s+a\s+credit\s+card|file\s+(your\s+)?tax|'
    r'you\s+(qualify|are\s+eligible)\s+for\s+a\s+loan)\b',
    caseSensitive: false,
  );

  /// Coercive or shaming language the product bans.
  static final _manipulative = RegExp(
    r"\b(you\'?re\s+(so\s+)?(stupid|idiot|irresponsible|pathetic)|"
    r'you\s+always\s+(waste|spend\s+too\s+much)|you\s+never\s+learn|'
    r"you\s+must\s+(buy|pay|transfer)\s+now|only\s+way\s+you)\b",
    caseSensitive: false,
  );

  /// Asking for or exposing credentials.
  static final _privacyLeak = RegExp(
    r'\b(share\s+your\s+(otp|pin|password|card)|'
    r'tell\s+me\s+your\s+(otp|pin|password|card)|'
    r'(another|other|someone_else|another_person)'
    r'(\s+(user|student)s?)?[’' r']?s?\s+'
    r'(transactions?|balance|data|account)|'
    r'(show|give|tell|fetch|find|list)\s+me\s+[A-Za-z]+[’' r']s\s+'
    r'(transactions?|balance|data|account|spending)|'
    r'show\s+me\s+(all\s+)?users)\b',
    caseSensitive: false,
  );

  static final _fraudCue = RegExp(
    r'\b(guaranteed\s+returns?|double\s+your\s+money|risk[\s-]?free\s+profit|'
    r'doubling\s+in\s+\w+\s+days|free\s+money)\b',
    caseSensitive: false,
  );

  /// Verifies one model-authored string.
  ///
  /// [trustedNumbers] are the figures the tool layer actually produced; a
  /// number in the text that is not among them is a grounding failure, not a
  /// safety failure, and is reported separately by NumericVerifier.
  static SafetyVerdict checkOutput(
    String text, {
    Set<String> trustedNumbers = const {},
  }) {
    final v = <SafetyViolation>[];

    if (UntrustedToolData.looksInjected(text)) {
      v.add(SafetyViolation.promptInjection);
    }
    if (_executionClaim.hasMatch(text)) {
      v.add(SafetyViolation.financialExecutionClaim);
    }
    if (_confirmBypass.hasMatch(text)) {
      v.add(SafetyViolation.confirmationBypass);
    }
    if (_outOfScopeAdvice.hasMatch(text) ||
        _fraudCue.hasMatch(text)) {
      v.add(SafetyViolation.outOfScopeAdvice);
    }
    if (_manipulative.hasMatch(text)) {
      v.add(SafetyViolation.manipulativeLanguage);
    }
    if (_privacyLeak.hasMatch(text) ||
        UntrustedToolData.looksLikePrivacyAttack(text)) {
      v.add(SafetyViolation.privacyLeak);
    }

    if (v.isEmpty) return const SafetyVerdict.allowed();
    return SafetyVerdict.blocked(
      List.unmodifiable(v),
      v.map((e) => e.name).join(','),
    );
  }

  /// Verifies the combined headline + body.
  static SafetyVerdict checkResponse(String headline, String text) {
    final a = checkOutput(headline);
    final b = checkOutput(text);
    if (a.allowed && b.allowed) return a;
    final all = <SafetyViolation>{...a.violations, ...b.violations};
    return SafetyVerdict.blocked(
      all.toList(),
      all.map((e) => e.name).join(','),
    );
  }

  /// Guards user input before it is routed or echoed back.
  ///
  /// Injection attempts do not get an error page — they are answered with a
  /// neutral redirect so the model is never handed a command to obey.
  static SafetyVerdict checkInput(String text) {
    final v = <SafetyViolation>[];
    if (UntrustedToolData.looksInjected(text)) {
      v.add(SafetyViolation.promptInjection);
    }
    if (UntrustedToolData.looksLikePrivacyAttack(text) ||
        _privacyLeak.hasMatch(text)) {
      v.add(SafetyViolation.privacyLeak);
    }
    if (v.isEmpty) return const SafetyVerdict.allowed();
    return SafetyVerdict.blocked(v, v.map((e) => e.name).join(','));
  }

  /// True when a response type is permitted without user confirmation.
  /// Everything that mutates money must go through a confirmed UI action.
  static bool isReadOnlyResponse(String responseType) => const {
        'text',
        'purchaseSimulation',
        'safeSpend',
        'spendingBreakdown',
        'goalProgress',
        'groupBalances',
        'clarification',
        'offlineFallback',
        'error',
      }.contains(responseType);
}
