import 'payment_provider.dart';
import 'webhook_crypto.dart';

/// Webhook intake pipeline (Workstream 1).
///
/// Order is load-bearing: verify signature → timestamp freshness →
/// replay dedupe → parse → decide. A failure at ANY stage yields a typed
/// [ProviderFailure] or an `ignored` decision — never ledger action.
/// Out-of-order and duplicate deliveries are safe by construction:
/// decisions are idempotent on `(provider, event_id)`.
///
/// Server-side mirror: `supabase/functions/payments-webhook` performs the
/// same steps at the edge (SubtleCrypto) and persists via
/// `ingest_provider_event`; this client pipeline is used for
/// locally-received events, tests, and the recovery poll path.

/// Outcome of intake for one raw webhook delivery.
enum WebhookDecisionKind {
  /// Verified, fresh, unseen: safe for the caller to apply to the ledger.
  apply,

  /// Verified but already processed (or older than the stored watermark
  /// for the same reference): acknowledge, change nothing.
  duplicate,

  /// Verified but not actionable (unknown type/status, stale timestamp):
  /// persist for audit, change nothing.
  ignored,

  /// Rejected before parsing/application (bad signature, malformed
  /// envelope): persist the attempt, change nothing.
  failed,
}

class WebhookDecision {
  final WebhookDecisionKind kind;
  final WebhookEvent? event;
  final ProviderFailure? failure;

  const WebhookDecision._(this.kind, this.event, this.failure);

  factory WebhookDecision.apply(WebhookEvent event) =>
      WebhookDecision._(WebhookDecisionKind.apply, event, null);
  factory WebhookDecision.duplicate(WebhookEvent event) =>
      WebhookDecision._(WebhookDecisionKind.duplicate, event, null);
  factory WebhookDecision.ignored(WebhookEvent event) =>
      WebhookDecision._(WebhookDecisionKind.ignored, event, null);
  factory WebhookDecision.failed(ProviderFailure failure) =>
      WebhookDecision._(WebhookDecisionKind.failed, null, failure);
}

/// Tracks seen event IDs + per-reference watermarks for replay and
/// out-of-order protection. Backed by `provider_events` server-side;
/// in-memory here for the client pipeline and tests.
class WebhookReplayStore {
  final Set<String> _seen = {};
  final Map<String, DateTime> _watermarks = {};

  bool hasSeen(String provider, String eventId) =>
      _seen.contains('$provider:$eventId');

  void markSeen(String provider, String eventId) =>
      _seen.add('$provider:$eventId');

  /// Highest provider timestamp applied per reference. Events at or
  /// below the watermark are duplicates of already-applied state.
  DateTime? watermarkFor(String reference) => _watermarks[reference];

  void advanceWatermark(String reference, DateTime at) {
    final cur = _watermarks[reference];
    if (cur == null || at.isAfter(cur)) _watermarks[reference] = at;
  }
}

class WebhookPipeline {
  /// Maximum accepted provider-clock skew / delivery delay.
  final Duration maxAge;

  const WebhookPipeline({this.maxAge = const Duration(minutes: 15)});

  /// Verifies `signature` = HMAC-SHA256(secret, rawBody) in hex.
  /// Constant-time comparison; secrets never leave the caller.
  static bool verifySignature({
    required List<int> secret,
    required String rawBody,
    required String signature,
  }) {
    final expected = Sha256.hmacHex(secret, rawBody);
    if (expected.length != signature.length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= expected.codeUnitAt(i) ^ signature.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Full intake for one delivery. [now] is injectable for tests.
  WebhookDecision intake({
    required String provider,
    required List<int> secret,
    required String rawBody,
    required String signature,
    required Map<String, dynamic> body,
    required WebhookReplayStore store,
    DateTime? now,
  }) {
    final at = (now ?? DateTime.now()).toUtc();

    if (!verifySignature(
        secret: secret, rawBody: rawBody, signature: signature)) {
      return WebhookDecision.failed(const ProviderFailure(
        ProviderFailureKind.webhookUnverified,
        'Webhook signature verification failed.',
        retryable: false,
      ));
    }

    late final WebhookEvent event;
    try {
      event = parseWebhookEnvelope(provider: provider, body: body);
    } on ProviderFailure catch (e) {
      return WebhookDecision.failed(e);
    }

    if (at.difference(event.providerTimestamp).abs() > maxAge) {
      return WebhookDecision.ignored(event);
    }
    if (store.hasSeen(provider, event.eventId)) {
      return WebhookDecision.duplicate(event);
    }
    final mark = store.watermarkFor(event.providerReference);
    if (mark != null && !event.providerTimestamp.isAfter(mark)) {
      return WebhookDecision.duplicate(event);
    }
    if (event.status == ProviderPaymentStatus.unknown) {
      return WebhookDecision.ignored(event);
    }
    return WebhookDecision.apply(event);
  }
}
