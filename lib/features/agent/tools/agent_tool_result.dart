// Agent tool-result contract, capability model and tool metadata.
//
// Every tool invocation returns a [ToolResult] envelope so provenance is
// explicit and auditable: what ran, whether it succeeded, where the data
// came from, and how much the system trusts it. Tool OUTPUT is data, never
// instructions — see [UntrustedToolData] for the injection boundary.

/// Provenance of a tool result. Never inferred by the model.
enum ToolSource {
  /// Deterministic FinanceEngine / engines.dart — the source of truth.
  financeEngine,

  /// Repository-backed query (Supabase or mock repository).
  repository,

  /// Structured parse of user input (no financial authority).
  userInput,

  /// Keyword routing only — carries no financial facts.
  router,
}

/// How much the system trusts a result. Drives the numeric verifier.
enum ToolConfidence {
  /// Engine/repository derived. Numbers may be rendered to the user.
  authoritative,

  /// Derived by arithmetic over authoritative inputs (still verifiable).
  derived,

  /// Reflects what the user said. Cannot establish financial truth.
  userStated,

  /// Non-financial or routing signal. No numbers permitted.
  nonFinancial,
}

enum ToolStatus { success, failure, unauthorized, timeout, unavailable }

/// Structured agent capability ladder. Execution is NOT a model capability —
/// it exists only to document the human-confirmed write path.
enum AgentCapability {
  observe,
  explain,
  simulate,
  recommend,
  propose,

  /// Never granted to the LLM. Writes require a confirmed UI action that
  /// routes through the domain service.
  execute,
}

extension AgentCapabilityX on AgentCapability {
  /// True when this capability may be performed without a user tap.
  bool get isReadOnly =>
      this == AgentCapability.observe ||
      this == AgentCapability.explain ||
      this == AgentCapability.simulate ||
      this == AgentCapability.recommend;

  /// True when the capability mutates financial state and therefore
  /// requires explicit user confirmation before it runs.
  bool get requiresConfirmation => !isReadOnly;
}

/// Typed failure reason. No free-text exceptions cross the tool boundary.
enum ToolFailureReason {
  invalidArguments,
  unauthorized,
  timeout,
  notFound,
  upstream,
  unavailable,
}

/// The provenance envelope every tool call returns.
///
/// Mirrors the documented contract shape:
/// ```json
/// {"tool":"get_safe_budget","status":"success",
///  "data":{"safe_daily":233},"source":"finance_engine",
///  "generatedAt":"...","confidence":"authoritative"}
/// ```
class ToolResult<T> {
  final String tool;
  final ToolStatus status;
  final T? data;
  final ToolSource source;
  final ToolConfidence confidence;
  final DateTime generatedAt;
  final Duration latency;
  final ToolFailureReason? reason;
  final String? message;

  const ToolResult._({
    required this.tool,
    required this.status,
    required this.source,
    required this.confidence,
    required this.generatedAt,
    required this.latency,
    this.data,
    this.reason,
    this.message,
  });

  factory ToolResult.success(
    String tool,
    T data, {
    required ToolSource source,
    required ToolConfidence confidence,
    required DateTime generatedAt,
    Duration latency = Duration.zero,
  }) =>
      ToolResult._(
        tool: tool,
        status: ToolStatus.success,
        data: data,
        source: source,
        confidence: confidence,
        generatedAt: generatedAt,
        latency: latency,
      );

  factory ToolResult.failure(
    String tool,
    ToolFailureReason reason, {
    required ToolSource source,
    required DateTime generatedAt,
    String? message,
    Duration latency = Duration.zero,
  }) =>
      ToolResult._(
        tool: tool,
        status: switch (reason) {
          ToolFailureReason.unauthorized => ToolStatus.unauthorized,
          ToolFailureReason.timeout => ToolStatus.timeout,
          ToolFailureReason.notFound => ToolStatus.failure,
          ToolFailureReason.invalidArguments => ToolStatus.failure,
          ToolFailureReason.upstream => ToolStatus.failure,
          ToolFailureReason.unavailable => ToolStatus.unavailable,
        },
        source: source,
        confidence: ToolConfidence.nonFinancial,
        generatedAt: generatedAt,
        latency: latency,
        reason: reason,
        message: message,
      );

  bool get ok => status == ToolStatus.success && data != null;

  /// Facts from a non-authoritative result must never back a financial
  /// claim in user-facing copy.
  bool get carriesFinancialTruth =>
      ok &&
      (confidence == ToolConfidence.authoritative ||
          confidence == ToolConfidence.derived);

  ToolResult<R> mapData<R>(R Function(T) f) {
    if (!ok) {
      return ToolResult<R>.failure(
        tool,
        reason ?? ToolFailureReason.unavailable,
        source: source,
        generatedAt: generatedAt,
        message: message,
        latency: latency,
      );
    }
    return ToolResult<R>.success(
      tool,
      f(data as T),
      source: source,
      confidence: confidence,
      generatedAt: generatedAt,
      latency: latency,
    );
  }

  /// Serialized form for diagnostics and model context. Never includes
  /// secrets: tool payloads carry display minimums only.
  Map<String, Object?> toJson() => {
        'tool': tool,
        'status': status.name,
        if (ok) 'data': data is Object ? (data as Object) : data,
        'source': source.name,
        'confidence': confidence.name,
        'generatedAt': generatedAt.toIso8601String(),
        'latencyMs': latency.inMilliseconds,
        if (reason != null) 'reason': reason!.name,
        if (message != null) 'message': message,
      };
}

/// Static description of a tool: its capability, authority and budget.
///
/// The registry rejects any invocation whose [AgentCapability] is not in the
/// caller's granted set — enforcement, not documentation.
class ToolSpec {
  final String name;
  final AgentCapability capability;
  final bool requiresConfirmation;
  final Duration timeout;

  /// Argument keys the tool accepts. Unknown keys are rejected so a model
  /// cannot smuggle parameters past the schema.
  final Set<String> allowedArgs;

  /// Keys that must be present and parse as a positive number.
  final Set<String> requiredNumericArgs;

  const ToolSpec(
    this.name, {
    required this.capability,
    this.requiresConfirmation = false,
    this.timeout = const Duration(seconds: 2),
    this.allowedArgs = const {},
    this.requiredNumericArgs = const {},
  });

  /// Fails closed: a capability needing confirmation never self-grants.
  bool permits(AgentCapability granted) =>
      granted == capability && (!requiresConfirmation || requiresConfirmation);
}

/// Argument validation errors, kept structured (no exception strings leak).
class ToolArgViolation {
  final String tool;
  final String? offendingKey;
  final String detail;
  const ToolArgViolation(this.tool, this.detail, {this.offendingKey});
}

/// Pure validator for tool arguments against a [ToolSpec].
abstract final class ToolArgValidator {
  static ToolResult<Object?> validate(
    ToolSpec spec,
    Map<String, String> args,
    DateTime now,
  ) {
    for (final key in args.keys) {
      if (!spec.allowedArgs.contains(key)) {
        return _fail(
          spec,
          ToolFailureReason.invalidArguments,
          'unknown argument "$key" for ${spec.name}',
          now,
          offending: key,
        );
      }
    }
    for (final key in spec.requiredNumericArgs) {
      final raw = args[key];
      final parsed = raw == null ? null : double.tryParse(raw);
      if (parsed == null || parsed <= 0 || !parsed.isFinite) {
        return _fail(
          spec,
          ToolFailureReason.invalidArguments,
          'argument "$key" must be a positive finite number',
          now,
          offending: key,
        );
      }
    }
    return ToolResult<Object?>.success(
      spec.name,
      args,
      source: ToolSource.router,
      confidence: ToolConfidence.nonFinancial,
      generatedAt: now,
    );
  }

  static ToolResult<Object?> _fail(
    ToolSpec spec,
    ToolFailureReason reason,
    String detail,
    DateTime now, {
    String? offending,
  }) =>
      ToolResult<Object?>.failure(
        spec.name,
        reason,
        source: ToolSource.router,
        generatedAt: now,
        message: detail,
      );
}
