import 'dart:convert';

/// External payment-provider boundary (Workstream 1).
///
/// The app NEVER talks to a payment provider directly from widgets.
/// Flow: `PaymentService → PaymentProvider → (Edge Function) → provider`.
/// Provider secrets live server-side only; the client holds key IDs and
/// short-lived references. Live provider credentials are NOT available in
/// this checkout, so no named-provider (Razorpay/Cashfree/...) adapter is
/// claimed here — adapters implement this interface against the documented
/// `supabase/functions` contract and are verified with fake transports.
///
/// Failure values are typed so infra problems can never become fake
/// success (see [ProviderFailure]).

/// Provider-side payment lifecycle (subset we act on).
enum ProviderPaymentStatus {
  requiresAction,
  pending,
  succeeded,
  failed,
  cancelled,
  unknown,
}

/// A provider payment object (collect intent / order), provider-agnostic.
class ProviderPayment {
  final String providerReference;
  final ProviderPaymentStatus status;
  final double amount;
  final String currency;
  final String? deepLink;
  final DateTime? expiresAt;
  final Map<String, String> metadata;

  const ProviderPayment({
    required this.providerReference,
    required this.status,
    required this.amount,
    required this.currency,
    this.deepLink,
    this.expiresAt,
    this.metadata = const {},
  });
}

/// Typed provider/infra failures. Mapping rule: anything here must surface
/// to the user as pending/unknown/retryable — never as success.
enum ProviderFailureKind {
  serviceUnavailable,
  unauthorized,
  invalidRequest,
  providerDeclined,
  webhookUnverified,
  replayDetected,
  timedOut,
  unknown,
}

class ProviderFailure implements Exception {
  final ProviderFailureKind kind;
  final String message;
  final bool retryable;

  const ProviderFailure(
    this.kind,
    this.message, {
    this.retryable = true,
  });

  @override
  String toString() => 'ProviderFailure($kind): $message';
}

/// Minimal HTTP surface the adapter needs. Implemented with a fake in
/// tests; production uses the Edge-Function client (same shape).
abstract class ProviderTransport {
  Future<Map<String, dynamic>> post(
    Uri url,
    Map<String, String> headers,
    Map<String, dynamic> body,
  );
  Future<Map<String, dynamic>> get(Uri url, Map<String, String> headers);
}

/// Provider adapter contract. Implementations (UPI-collect, orders, …)
/// keep ALL provider specifics; Studentpe core stays provider-agnostic.
abstract class PaymentProvider {
  /// Provider key ID (e.g. `rzp_test_…`). The SECRET never leaves the server.
  String get keyId;

  /// Creates a collect intent server-side; returns provider reference +
  /// action payload (deep link / QR string) for the client to complete.
  Future<ProviderPayment> createCollectIntent({
    required double amount,
    required String currency,
    required String idempotencyKey,
    required Map<String, String> metadata,
  });

  /// Server-authoritative status poll (used on recovery/unknown outcomes).
  Future<ProviderPayment> fetchStatus(String providerReference);
}

/// Canonical webhook event after signature verification.
class WebhookEvent {
  final String provider;
  final String eventId;
  final String eventType;
  final String providerReference;
  final ProviderPaymentStatus status;
  final double? amount;
  final String? currency;
  final DateTime providerTimestamp;
  final Map<String, dynamic> raw;

  const WebhookEvent({
    required this.provider,
    required this.eventId,
    required this.eventType,
    required this.providerReference,
    required this.status,
    this.amount,
    this.currency,
    required this.providerTimestamp,
    this.raw = const {},
  });
}

/// Parses a raw provider webhook body into [WebhookEvent].
/// Providers differ in envelope shape; this handles the canonical
/// `{event_id, type, resource:{reference,status,amount,currency,at}}`
/// contract documented in `supabase/functions/payments-webhook/README.md`.
/// Unknown/foreign envelopes throw [ProviderFailure] — never guessed.
WebhookEvent parseWebhookEnvelope({
  required String provider,
  required Map<String, dynamic> body,
}) {
  String str(String key) {
    final v = body[key];
    if (v is String && v.isNotEmpty) return v;
    throw ProviderFailure(
      ProviderFailureKind.invalidRequest,
      'Webhook missing field: $key',
      retryable: false,
    );
  }

  final resource = body['resource'];
  if (resource is! Map<String, dynamic>) {
    throw const ProviderFailure(
      ProviderFailureKind.invalidRequest,
      'Webhook missing object: resource',
      retryable: false,
    );
  }

  String rstr(String key) {
    final v = resource[key];
    if (v is String && v.isNotEmpty) return v;
    throw ProviderFailure(
      ProviderFailureKind.invalidRequest,
      'Webhook resource missing field: $key',
      retryable: false,
    );
  }

  final status = switch (rstr('status').toLowerCase()) {
    'succeeded' || 'captured' || 'paid' || 'approved' =>
      ProviderPaymentStatus.succeeded,
    'failed' || 'declined' || 'rejected' => ProviderPaymentStatus.failed,
    'cancelled' || 'cancelled_by_user' => ProviderPaymentStatus.cancelled,
    'pending' || 'created' || 'attempted' => ProviderPaymentStatus.pending,
    _ => ProviderPaymentStatus.unknown,
  };

  num? numOf(String key) {
    final v = resource[key];
    return v is num ? v : null;
  }

  DateTime at() {
    final v = resource['at'];
    if (v is String) {
      final parsed = DateTime.tryParse(v);
      if (parsed != null) return parsed;
    }
    if (v is num) {
      return DateTime.fromMillisecondsSinceEpoch(
        (v * 1000).round(),
        isUtc: true,
      );
    }
    throw const ProviderFailure(
      ProviderFailureKind.invalidRequest,
      'Webhook resource missing field: at',
      retryable: false,
    );
  }

  return WebhookEvent(
    provider: provider,
    eventId: str('event_id'),
    eventType: str('type'),
    providerReference: rstr('reference'),
    status: status,
    amount: numOf('amount')?.toDouble(),
    currency: resource['currency'] is String
        ? resource['currency'] as String
        : null,
    providerTimestamp: at(),
    raw: Map<String, dynamic>.unmodifiable(body),
  );
}

/// JSON helper for tests/diagnostics (no secrets in output).
String webhookEventDebug(WebhookEvent e) => jsonEncode({
      'provider': e.provider,
      'event_id': e.eventId,
      'type': e.eventType,
      'reference': e.providerReference,
      'status': e.status.name,
    });
