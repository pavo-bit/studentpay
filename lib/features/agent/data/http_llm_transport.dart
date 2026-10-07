import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../llm/llm_client.dart';

/// Production HTTP transport for [OpenAiCompatibleLlmClient].
///
/// Dependency-free (dart:io only): POSTs the chat-completions body and
/// maps transport outcomes to [LlmFailure] so the orchestrator can fall
/// back deliberately instead of guessing:
/// - socket/DNS errors → [LlmFailure.unavailable]
/// - 401/403 → [LlmFailure.unauthorized] (bad or revoked key)
/// - 429 → [LlmFailure.rateLimited]
/// - 5xx → [LlmFailure.unavailable] (provider outage, retryable later)
/// - 4xx/other + empty/unparsable body → [LlmFailure.malformed]
/// - caller-side timeout → [LlmFailure.timeout]
///
/// Timeouts are enforced by the caller ([LlmClient.complete] applies the
/// spec timeout); a [TimeoutException] escaping here is normalized to
/// [LlmFailure.timeout] so no raw exception ever reaches the agent.
abstract final class HttpLlmTransport {
  static Future<String> post(
    String url,
    String body,
    String apiKey, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.set(
          HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set(
          HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      request.write(body);
      final response =
          await request.close().timeout(timeout);
      final text = await response.transform(utf8.decoder).join();
      switch (response.statusCode) {
        case 200:
          return text;
        case 401:
        case 403:
          throw const LlmException(
              LlmFailure.unauthorized, 'provider rejected credentials');
        case 429:
          throw const LlmException(
              LlmFailure.rateLimited, 'provider rate limit');
        default:
          if (response.statusCode >= 500) {
            throw LlmException(LlmFailure.unavailable,
                'provider status ${response.statusCode}');
          }
          throw LlmException(LlmFailure.malformed,
              'provider status ${response.statusCode}');
      }
    } on LlmException {
      rethrow;
    } on TimeoutException {
      throw const LlmException(
          LlmFailure.timeout, 'provider timed out');
    } on SocketException catch (e) {
      throw LlmException(
          LlmFailure.unavailable, 'network unreachable: ${e.message}');
    } catch (e) {
      throw LlmException(
          LlmFailure.malformed, 'transport error: $e');
    } finally {
      client.close(force: true);
    }
  }
}
