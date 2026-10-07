import 'payment_failure.dart';
import 'payment_models.dart';

/// Canonical payment receipt status. `unconfirmed` is distinct from
/// `failed`: the money may have moved, so the receipt must say so.
enum PaymentReceiptStatus { success, pending, unconfirmed, failed }

/// Canonical receipt rendered on every success/receipt surface.
///
/// Built ONLY from an authoritative [PaymentResult] (gateway-confirmed in
/// demo, RPC-confirmed against the backend) — never from UI state, so a
/// receipt can never be fabricated by a page.
class PaymentRecord {
  final String paymentId;
  final String idempotencyKey;
  final String? transactionRef;
  final double amount;
  final String recipient;
  final String sender;
  final DateTime timestamp;
  final PaymentReceiptStatus status;
  final String category;
  final String source;

  /// Where the money actually moved: simulated ledger vs backend ledger.
  final bool backendConfirmed;

  final PaymentFailureCode? failureCode;
  final String? failureTitle;

  const PaymentRecord({
    required this.paymentId,
    required this.idempotencyKey,
    this.transactionRef,
    required this.amount,
    required this.recipient,
    required this.sender,
    required this.timestamp,
    required this.status,
    required this.category,
    required this.source,
    required this.backendConfirmed,
    this.failureCode,
    this.failureTitle,
  });

  /// Builds the receipt from the authoritative result. Success receipts
  /// require a ledger transaction; anything else records its real status.
  factory PaymentRecord.fromResult(
    PaymentResult result, {
    String sender = 'You',
    bool backendConfirmed = false,
    DateTime? timestamp,
  }) {
    final status = result.succeeded
        ? PaymentReceiptStatus.success
        : result.isUnconfirmed
            ? PaymentReceiptStatus.unconfirmed
            : result.isPending
                ? PaymentReceiptStatus.pending
                : PaymentReceiptStatus.failed;
    return PaymentRecord(
      paymentId: result.intent.id,
      idempotencyKey: result.intent.idempotencyKey,
      transactionRef:
          result.transaction?.reference ?? result.reference,
      amount: result.intent.amount,
      recipient: result.intent.recipient,
      sender: sender,
      timestamp: timestamp ?? DateTime.now(),
      status: status,
      category: result.intent.category,
      source: result.intent.source,
      backendConfirmed: backendConfirmed,
      failureCode: result.failureCode,
      failureTitle: result.failure?.title,
    );
  }

  String get statusLabel => switch (status) {
        PaymentReceiptStatus.success => 'SUCCESS',
        PaymentReceiptStatus.pending => 'PENDING',
        PaymentReceiptStatus.unconfirmed => 'UNCONFIRMED',
        PaymentReceiptStatus.failed => 'FAILED',
      };

  String get environmentLabel =>
      backendConfirmed ? 'BACKEND LEDGER' : 'SIMULATED · DEMO ONLY';

  /// Canonical rows for receipt sheets. Failed receipts carry the typed
  /// reason; no row ever claims money moved unless status is SUCCESS.
  List<(String, String)> rows() {
    final out = <(String, String)>[
      ('From', sender),
      ('To', recipient),
      ('Amount', '₹${amount.toStringAsFixed(0)}'),
      ('Status', statusLabel),
      ('Payment ID', paymentId),
      if (transactionRef != null) ('Transaction ID', transactionRef!),
      if (failureTitle != null) ('Reason', failureTitle!),
    ];
    return out;
  }
}
