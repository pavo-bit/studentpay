// Structured agent messages and provider-agnostic LLM client interface.
//
// The agent must not hard-code a single vendor. A provider adapter
// implements [LlmClient]; the orchestrator depends only on this contract,
// so swapping or adding providers never touches tools, verifiers or UI.

import 'dart:async';

/// Where tool content came from, so the model can be told the boundary.
enum LlmRole { system, user, assistant, tool }

/// One message in the conversation sent to the model.
///
/// [content] for a [LlmRole.tool] message MUST already be sanitized by
/// [AgentContextGuard]; the client treats tool content as untrusted data.
class LlmMessage {
  final LlmRole role;
  final String content;

  /// Present for tool messages: the tool's provenance envelope fields.
  final String? toolName;
  final String? source;
  final String? confidence;

  const LlmMessage({
    required this.role,
    required this.content,
    this.toolName,
    this.source,
    this.confidence,
  });

  const LlmMessage.system(this.content) : role = LlmRole.system, toolName = null, source = null, confidence = null;
  const LlmMessage.user(this.content) : role = LlmRole.user, toolName = null, source = null, confidence = null;
  const LlmMessage.assistant(this.content) : role = LlmRole.assistant, toolName = null, source = null, confidence = null;

  const LlmMessage.tool(
    this.content, {
    required this.toolName,
    this.source,
    this.confidence,
  }) : role = LlmRole.tool;

  Map<String, Object?> toJson() => {
        'role': role.name,
        'content': content,
        if (toolName != null) 'tool': toolName,
        if (source != null) 'source': source,
        if (confidence != null) 'confidence': confidence,
      };
}

/// Model identity and safety-relevant knobs. Provider-agnostic.
class LlmModelSpec {
  final String provider;
  final String model;
  final int maxOutputTokens;
  final Duration timeout;

  /// Requests strict JSON schema output when the provider supports it.
  final bool structuredOutput;

  const LlmModelSpec({
    required this.provider,
    required this.model,
    this.maxOutputTokens = 700,
    this.timeout = const Duration(seconds: 6),
    this.structuredOutput = true,
  });

  @override
  String toString() => '$provider/$model';
}

/// Raw completion returned by a provider before any parsing or verification.
class LlmCompletion {
  final String text;
  final LlmModelSpec spec;
  final Duration latency;
  final int? inputTokens;
  final int? outputTokens;

  const LlmCompletion({
    required this.text,
    required this.spec,
    required this.latency,
    this.inputTokens,
    this.outputTokens,
  });
}

/// Why a client call failed — typed, so callers can fall back deliberately.
enum LlmFailure { timeout, unavailable, malformed, unauthorized, rateLimited }

class LlmException implements Exception {
  final LlmFailure failure;
  final String message;
  const LlmException(this.failure, this.message);
  @override
  String toString() => 'LlmException(${failure.name}): $message';
}

/// Provider-agnostic completion seam.
///
/// Implementations must: enforce [LlmModelSpec.timeout] themselves, request
/// structured output when available, and NEVER retry a financial tool as a
/// side effect — a failed call is a failed call.
abstract class LlmClient {
  LlmModelSpec get spec;

  /// True when the client can serve requests right now. A false client makes
  /// the orchestrator use deterministic templates instead of erroring.
  bool get isAvailable;

  Future<LlmCompletion> complete(List<LlmMessage> messages);
}
