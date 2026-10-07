import 'payment_provider.dart';

/// Flutter-side adapter for the Studentpe provider edge functions.
///
/// The app never holds provider secrets: this adapter calls OUR
/// `payments-create-intent` / `payments-status` Edge Functions (which hold
/// the provider keys server-side) through an injected [ProviderTransport].
/// In tests the transport is fake; in the app it wraps
/// `SupabaseClient.functions.invoke`. No live provider credentials exist
/// in this checkout, so sandbox/production execution is blocked until
/// keys are provisioned — the adapter itself is complete and tested.
class EdgeProviderAdapter implements PaymentProvider {
  final ProviderTransport transport;
  final Uri intentsUrl;
  final Uri statusUrl;

  @override
  final String keyId;

  const EdgeProviderAdapter({
    required this.transport,
    required this.intentsUrl,
    required this.statusUrl,
    required this.keyId,
  });

  Map<String, String> get _headers => const {
        'Content-Type': 'application/json',
      };

  @override
  Future<ProviderPayment> createCollectIntent({
    required double amount,
    required String currency,
    required String idempotencyKey,
    required Map<String, String> metadata,
  }) async {
    late final Map<String, dynamic> res;
    try {
      res = await transport.post(intentsUrl, _headers, {
        'amount': amount,
        'currency': currency,
        'idempotency_key': idempotencyKey,
        'metadata': metadata,
      });
    } catch (e) {
      throw ProviderFailure(
        ProviderFailureKind.serviceUnavailable,
        'Provider edge unreachable: $e',
      );
    }
    return _parse(res, idempotencyKey);
  }

  @override
  Future<ProviderPayment> fetchStatus(String providerReference) async {
    late final Map<String, dynamic> res;
    try {
      res = await transport.get(
        statusUrl.replace(
          queryParameters: {'reference': providerReference},
        ),
        _headers,
      );
    } catch (e) {
      throw ProviderFailure(
        ProviderFailureKind.serviceUnavailable,
        'Provider status unreachable: $e',
      );
    }
    return _parse(res, providerReference);
  }

  ProviderPayment _parse(Map<String, dynamic> res, String fallbackRef) {
    if (res['error'] is String) {
      final code = res['code'];
      throw ProviderFailure(
        code == 'declined'
            ? ProviderFailureKind.providerDeclined
            : ProviderFailureKind.unknown,
        res['error'] as String,
        retryable: code != 'declined',
      );
    }
    final ref = res['provider_reference'];
    if (ref is! String || ref.isEmpty) {
      throw const ProviderFailure(
        ProviderFailureKind.unknown,
        'Edge returned no provider reference.',
        retryable: false,
      );
    }
    final status = switch ((res['status'] as String? ?? '').toLowerCase()) {
      'succeeded' => ProviderPaymentStatus.succeeded,
      'failed' || 'declined' => ProviderPaymentStatus.failed,
      'cancelled' => ProviderPaymentStatus.cancelled,
      'pending' || 'requires_action' => ProviderPaymentStatus.pending,
      _ => ProviderPaymentStatus.unknown,
    };
    final amount = res['amount'];
    return ProviderPayment(
      providerReference: ref,
      status: status,
      amount: amount is num ? amount.toDouble() : 0,
      currency: res['currency'] is String
          ? res['currency'] as String
          : 'INR',
      deepLink: res['deep_link'] is String
          ? res['deep_link'] as String
          : null,
      metadata: const {},
    );
  }
}
