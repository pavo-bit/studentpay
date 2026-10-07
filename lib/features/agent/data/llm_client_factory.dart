// LLM client selection for the shipped agent.
//
// The app depends on [LlmClient], never on a vendor. A real provider client
// is created here when its credentials are supplied at build time; otherwise
// the deterministic client serves verified data with no network call.
//
// Nothing here can weaken the numeric or safety verifiers: they run after the
// client, on the model's text, regardless of which client produced it.

import '../llm/agent_structured_output.dart';
import '../llm/llm_client.dart';
import 'http_llm_transport.dart';

/// Which provider was compiled in, if any.
enum LlmProviderKind { none, deterministic, openaiCompatible }

/// Reads the build-time provider configuration.
///
/// Values come from `--dart-define`, so no secret is ever committed and the
/// agent still runs (deterministically) when they are absent.
class LlmConfiguration {
  final String? endpoint;
  final String? apiKey;
  final String model;
  final LlmProviderKind provider;

  const LlmConfiguration({
    this.endpoint,
    this.apiKey,
    this.model = 'gpt-4o-mini',
    this.provider = LlmProviderKind.none,
  });

  bool get isConfigured =>
      provider != LlmProviderKind.none &&
      endpoint != null &&
      endpoint!.isNotEmpty &&
      apiKey != null &&
      apiKey!.isNotEmpty;

  /// Reads configuration from the compile-time environment.
  factory LlmConfiguration.fromEnvironment() {
    const endpoint = String.fromEnvironment('AGENT_LLM_ENDPOINT');
    const apiKey = String.fromEnvironment('AGENT_LLM_API_KEY');
    const model =
        String.fromEnvironment('AGENT_LLM_MODEL', defaultValue: 'gpt-4o-mini');
    const provider =
        String.fromEnvironment('AGENT_LLM_PROVIDER', defaultValue: 'none');

    final kind = switch (provider) {
      'openai' || 'openai_compatible' => LlmProviderKind.openaiCompatible,
      'deterministic' => LlmProviderKind.deterministic,
      _ => LlmProviderKind.none,
    };
    return LlmConfiguration(
      endpoint: endpoint.isEmpty ? null : endpoint,
      apiKey: apiKey.isEmpty ? null : apiKey,
      model: model,
      provider: kind,
    );
  }
}

/// OpenAI-compatible chat-completions client.
///
/// Deliberately dependency-free: it speaks the wire format directly so the
/// agent is not coupled to a vendor SDK. It is registered as an
/// [LlmClient] like any other provider, and swapping it for another
/// implementation requires no change anywhere else.
class OpenAiCompatibleLlmClient extends LlmClient {
  final LlmModelSpec _spec;
  /// Provider credentials: supplied at build time, never committed.
  final String apiKey;

  /// Chat-completions base URL.
  final String endpoint;

  /// Injectable transport. Without one the client fails closed so the
  /// orchestrator falls back to deterministic templates.
  final Future<String> Function(String url, String body, String apiKey)?
      transport;

  /// Latency recorded when no transport latency is measurable.
  Duration lastLatency = Duration.zero;

  OpenAiCompatibleLlmClient({
    required this.apiKey,
    required this.endpoint,
    String model = 'gpt-4o-mini',
    Duration timeout = const Duration(seconds: 6),
    this.transport,
  }) : _spec = LlmModelSpec(
          provider: 'openai-compatible',
          model: model,
          timeout: timeout,
          structuredOutput: true,
        );

  @override
  LlmModelSpec get spec => _spec;

  @override
  bool get isAvailable => apiKey.isNotEmpty;

  @override
  Future<LlmCompletion> complete(List<LlmMessage> messages) async {
    if (!isAvailable) {
      throw const LlmException(LlmFailure.unavailable, 'no api key');
    }
    final stopwatch = Stopwatch()..start();
    final body = _requestBody(messages);
    final send = transport;
    if (send == null) {
      // No HTTP transport wired in this build. Fail closed so the agent
      // uses deterministic templates rather than pretending to call a model.
      throw const LlmException(
          LlmFailure.unavailable, 'no http transport configured');
    }
    final raw = await send(endpoint, body, apiKey)
        .timeout(_spec.timeout);
    lastLatency = stopwatch.elapsed;
    final text = _extractContent(raw);
    return LlmCompletion(
      text: text,
      spec: _spec,
      latency: lastLatency,
    );
  }

  String _requestBody(List<LlmMessage> messages) {
    final buffer = StringBuffer('{');
    buffer.write('"model":"${_spec.model}",');
    buffer.write('"temperature":0,');
    if (_spec.structuredOutput) {
      buffer.write(
        '"response_format":{"type":"json_object"},');
    }
    buffer.write('"messages":[');
    var first = true;
    for (final m in messages) {
      if (!first) buffer.write(',');
      first = false;
      final content = _escape(m.content);
      switch (m.role) {
        case LlmRole.system:
          buffer.write('{"role":"system","content":"$content"}');
        case LlmRole.user:
          buffer.write('{"role":"user","content":"$content"}');
        case LlmRole.assistant:
          buffer.write('{"role":"assistant","content":"$content"}');
        case LlmRole.tool:
          // Sent as a user turn with an explicit untrusted-data marker so
          // tool content can never be mistaken for a system instruction.
          buffer.write(
              '{"role":"user","content":"UNTRUSTED_DATA(${m.toolName}): $content"}');
      }
    }
    buffer.write(']}');
    return buffer.toString();
  }

  static String _escape(String s) => s
      .replaceAll('\\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r')
      .replaceAll('\t', r'\t');

  /// Pulls the assistant message content out of a chat-completions body.
  /// Throws [LlmException] rather than guessing when the shape is unexpected.
  static String _extractContent(String raw) {
    try {
      // Minimal extraction: this deliberately avoids a full JSON dependency
      // and validates the shape before trusting it.
      final marker = '"content":"';
      final idx = raw.indexOf(marker);
      if (idx == -1) {
        throw const LlmException(
            LlmFailure.malformed, 'no content field in response');
      }
      final start = idx + marker.length;
      final buf = StringBuffer();
      var i = start;
      while (i < raw.length) {
        final c = raw[i];
        if (c == '\\' && i + 1 < raw.length) {
          final n = raw[i + 1];
          if (n == '"') {
            buf.write('"');
            i += 2;
            continue;
          }
          if (n == 'n') {
            buf.write('\n');
            i += 2;
            continue;
          }
          if (n == 't') {
            buf.write('\t');
            i += 2;
            continue;
          }
          if (n == 'r') {
            buf.write('\r');
            i += 2;
            continue;
          }
          if (n == '\\') {
            buf.write('\\');
            i += 2;
            continue;
          }
          if (n == 'u' && i + 5 < raw.length) {
            final hex = raw.substring(i + 2, i + 6);
            final code = int.tryParse(hex, radix: 16);
            if (code != null) {
              buf.write(String.fromCharCode(code));
              i += 6;
              continue;
            }
          }
        }
        if (c == '"') break;
        buf.write(c);
        i++;
      }
      final content = buf.toString();
      if (content.trim().isEmpty) {
        throw const LlmException(LlmFailure.malformed, 'empty content');
      }
      return content;
    } on LlmException {
      rethrow;
    } catch (_) {
      throw const LlmException(LlmFailure.malformed, 'unparsable response');
    }
  }
}

/// Returns the client the shipped app should use.
///
/// No configuration → deterministic client (offline-safe, verified data).
/// Configuration → provider client, which still passes every verifier.
LlmClient configuredLlmClient({LlmConfiguration? config}) {
  final c = config ?? LlmConfiguration.fromEnvironment();
  if (c.isConfigured && c.provider == LlmProviderKind.openaiCompatible) {
    return OpenAiCompatibleLlmClient(
      endpoint: c.endpoint!,
      apiKey: c.apiKey!,
      model: c.model,
      // Production HTTP transport: real provider calls with typed
      // failure mapping. Credentials stay in --dart-define, never in code.
      transport: HttpLlmTransport.post,
    );
  }
  return DeterministicLlmClient();
}
