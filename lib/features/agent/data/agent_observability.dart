// Agent observability: safe, non-sensitive trace metadata.
//
// Records WHAT happened, never WHAT the student said or what their balance
// is. Amounts are never logged — only the fact that a figure was present.
// This keeps diagnostics useful for reliability work without becoming a
// second store of financial truth.

import '../tools/agent_tool_result.dart';

/// Outcome of the verification chain for one turn.
enum VerificationOutcome {
  /// Everything checked out; this is what the user saw.
  passed,

  /// Placeholders did not resolve.
  rejectedPlaceholders,

  /// Model typed a figure no tool supports.
  rejectedNumbers,

  /// Schema/parse failure.
  rejectedSchema,

  /// Blocked by safety policy.
  rejectedSafety,

  /// Model unavailable/timeout; deterministic templates used.
  fallbackUnavailable,

  /// Verifier did not run (no model in the path).
  notApplicable,
}

/// Safe per-turn trace. No user text, no amounts, no identifiers.
class AgentTrace {
  final String requestId;
  final String intent;
  final List<String> toolsSelected;
  final List<String> toolsSucceeded;
  final List<String> toolsFailed;
  final int toolRounds;
  final Duration toolLatency;
  final Duration modelLatency;
  final VerificationOutcome verification;
  final String? fallbackReason;
  final String? responseType;
  final bool memoryUsed;
  final bool injectionBlocked;
  final DateTime startedAt;

  const AgentTrace({
    required this.requestId,
    required this.intent,
    required this.toolsSelected,
    required this.toolsSucceeded,
    required this.toolsFailed,
    required this.toolRounds,
    required this.toolLatency,
    required this.modelLatency,
    required this.verification,
    required this.startedAt,
    this.fallbackReason,
    this.responseType,
    this.memoryUsed = false,
    this.injectionBlocked = false,
  });

  Map<String, Object?> toJson() => {
        'requestId': requestId,
        'intent': intent,
        'toolsSelected': toolsSelected,
        'toolsSucceeded': toolsSucceeded,
        'toolsFailed': toolsFailed,
        'toolRounds': toolRounds,
        'toolLatencyMs': toolLatency.inMilliseconds,
        'modelLatencyMs': modelLatency.inMilliseconds,
        'verification': verification.name,
        if (fallbackReason != null) 'fallbackReason': fallbackReason,
        if (responseType != null) 'responseType': responseType,
        'memoryUsed': memoryUsed,
        'injectionBlocked': injectionBlocked,
        'startedAt': startedAt.toIso8601String(),
      };

  /// Compact one-line form for console logs.
  String toLine() => '[agent] req=$requestId intent=$intent '
      'tools=${toolsSelected.join('|')} '
      'rounds=$toolRounds toolMs=${toolLatency.inMilliseconds} '
      'modelMs=${modelLatency.inMilliseconds} '
      'verify=${verification.name}'
      '${fallbackReason != null ? ' reason=$fallbackReason' : ''}';
}

/// Sink for traces. Swap for a real exporter without touching the agent.
abstract class AgentTraceSink {
  const AgentTraceSink();
  void record(AgentTrace trace);
  List<AgentTrace> get traces;
}

/// Default in-memory sink. Bounded so a long session cannot grow without end.
class InMemoryTraceSink extends AgentTraceSink {
  static const int maxTraces = 50;
  final List<AgentTrace> _traces = [];

  @override
  void record(AgentTrace trace) {
    _traces.add(trace);
    if (_traces.length > maxTraces) {
      _traces.removeRange(0, _traces.length - maxTraces);
    }
  }

  @override
  List<AgentTrace> get traces => List.unmodifiable(_traces);

  void clear() => _traces.clear();
}

/// Builds a request id without leaking content.
abstract final class AgentRequestIds {
  static int _seq = 0;

  static String next() {
    _seq++;
    return 'req_${DateTime.now().millisecondsSinceEpoch}_$_seq';
  }
}

/// Converts tool results into the selection/success/failure lists a trace
/// records, without carrying values.
abstract final class TraceProjection {
  static List<String> names(Iterable<ToolResult<Object?>> results) =>
      results.map((r) => r.tool).toList();

  static List<String> succeeded(Iterable<ToolResult<Object?>> results) =>
      results.where((r) => r.ok).map((r) => r.tool).toList();

  static List<String> failed(Iterable<ToolResult<Object?>> results) => results
      .where((r) => !r.ok)
      .map((r) => '${r.tool}:${r.reason?.name ?? r.status.name}')
      .toList();
}
