import '../../shared/models.dart';
import 'payment_failure.dart';

/// Deterministic failure scenarios for the simulated gateway.
///
/// No random failures in normal demos — the demo environment picks one
/// explicitly so every failure is reproducible.
enum SimulationMode {
  success,
  insufficientBalance,
  recipientUnavailable,
  recipientNotFound,
  duplicate,
  pending,
  genericFailure,
}

/// Intent to move money. Immutable; retries create a new intent with a
/// fresh idempotency key via [renewForRetry].
class PaymentIntent {
  final String id;
  final String idempotencyKey;
  final double amount;
  final String recipient;
  final String category;
  final String? note;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool cancelled;

  /// Wire source, e.g. `send_money`, `qr`, `add_money`. See [PaymentSource].
  final String source;

  /// INR only in the prototype; other codes fail validation.
  final String currency;

  /// True for top-ups (ledger credit); false for payments (ledger debit).
  final bool isTopUp;

  const PaymentIntent({
    required this.id,
    required this.idempotencyKey,
    required this.amount,
    required this.recipient,
    this.category = 'Sent',
    this.note,
    required this.createdAt,
    required this.expiresAt,
    this.cancelled = false,
    this.source = 'merchant',
    this.currency = 'INR',
    this.isTopUp = false,
  });

  static int _seq = 0;

  /// Fresh intent with a unique id + idempotency key.
  factory PaymentIntent.create({
    required double amount,
    required String recipient,
    String category = 'Sent',
    String? note,
    String? id,
    String? idempotencyKey,
    DateTime? createdAt,
    Duration validFor = const Duration(minutes: 10),
    String source = 'merchant',
    String currency = 'INR',
    bool isTopUp = false,
    bool cancelled = false,
  }) {
    final now = DateTime.now();
    _seq++;
    final stamp = now.millisecondsSinceEpoch;
    return PaymentIntent(
      id: id ?? 'pay_${stamp}_$_seq',
      idempotencyKey:
          idempotencyKey ?? 'pay_${stamp}_${recipient.hashCode}_$_seq',
      amount: amount,
      recipient: recipient,
      category: category,
      note: note,
      createdAt: createdAt ?? now,
      expiresAt: (createdAt ?? now).add(validFor),
      source: source,
      currency: currency,
      isTopUp: isTopUp,
      cancelled: cancelled,
    );
  }

  bool isExpired(DateTime now) => now.isAfter(expiresAt);

  PaymentIntent copyWith({
    double? amount,
    String? recipient,
    String? category,
    String? note,
    bool? cancelled,
    DateTime? expiresAt,
    String? idempotencyKey,
    String? source,
    String? currency,
    bool? isTopUp,
  }) {
    return PaymentIntent(
      id: id,
      idempotencyKey: idempotencyKey ?? this.idempotencyKey,
      amount: amount ?? this.amount,
      recipient: recipient ?? this.recipient,
      category: category ?? this.category,
      note: note ?? this.note,
      createdAt: createdAt,
      expiresAt: expiresAt ?? this.expiresAt,
      cancelled: cancelled ?? this.cancelled,
      source: source ?? this.source,
      currency: currency ?? this.currency,
      isTopUp: isTopUp ?? this.isTopUp,
    );
  }

  /// New attempt for a retryable failure: same payment id, fresh key.
  /// Callers may also adjust amount/recipient (e.g. insufficient funds).
  PaymentIntent renewForRetry({double? amount, String? recipient}) {
    _seq++;
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return copyWith(
      amount: amount,
      recipient: recipient,
      cancelled: false,
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      idempotencyKey:
          'pay_${stamp}_${(recipient ?? this.recipient).hashCode}_retry_$_seq',
    );
  }
}

/// Structured result of one payment execution.
///
/// Success carries the engine-confirmed ledger transaction; failure
/// carries the typed [PaymentFailure] and never a transaction.
class PaymentResult {
  final PaymentIntent intent;
  final bool succeeded;
  final bool isPending;
  final PaymentFailure? failure;
  final ActivityTxn? transaction;
  final String? reference;

  const PaymentResult._({
    required this.intent,
    required this.succeeded,
    this.isPending = false,
    this.failure,
    this.transaction,
    this.reference,
  });

  factory PaymentResult.success({
    required PaymentIntent intent,
    required ActivityTxn transaction,
    String? reference,
  }) {
    return PaymentResult._(
      intent: intent,
      succeeded: true,
      transaction: transaction,
      reference: reference ?? transaction.reference,
    );
  }

  factory PaymentResult.failure({
    required PaymentIntent intent,
    required PaymentFailure failure,
  }) {
    return PaymentResult._(
      intent: intent,
      succeeded: false,
      failure: failure,
    );
  }

  factory PaymentResult.pending({required PaymentIntent intent}) {
    return PaymentResult._(
      intent: intent,
      succeeded: false,
      isPending: true,
    );
  }

  /// Ambiguous outcome: the commit may have happened but confirmation was
  /// lost. Rendered as pending with "could not be confirmed" copy — never
  /// as success, never as a definite failure. Recovery must resolve
  /// status, never blindly retry.
  factory PaymentResult.unconfirmed({
    required PaymentIntent intent,
    String? reference,
  }) {
    return PaymentResult._(
      intent: intent,
      succeeded: false,
      isPending: true,
      failure: PaymentFailureMapper.forCode(
          PaymentFailureCode.unconfirmed),
      reference: reference,
    );
  }

  PaymentFailureCode? get failureCode => failure?.code;

  /// True only for the ambiguity state (a subset of pending).
  bool get isUnconfirmed =>
      failureCode == PaymentFailureCode.unconfirmed;

  /// True only when the ledger was mutated (successful payment).
  bool get balanceAffected => succeeded;

  PaymentStatus get status {
    if (succeeded) return PaymentStatus.success;
    if (isPending) return PaymentStatus.processing;
    return PaymentStatus.failure;
  }
}

/// A recorded payment attempt for Activity history.
///
/// Distinct from [ActivityTxn]: a failed attempt is history, never a
/// successful ledger transaction.
class PaymentAttempt {
  final String paymentId;
  final String idempotencyKey;
  final double amount;
  final String recipient;
  final bool succeeded;
  final bool isPending;
  final PaymentFailureCode? failureCode;
  final DateTime timestamp;
  final String? reference;

  const PaymentAttempt({
    required this.paymentId,
    required this.idempotencyKey,
    required this.amount,
    required this.recipient,
    required this.succeeded,
    this.isPending = false,
    this.failureCode,
    required this.timestamp,
    this.reference,
  });

  factory PaymentAttempt.fromResult(PaymentResult result) {
    return PaymentAttempt(
      paymentId: result.intent.id,
      idempotencyKey: result.intent.idempotencyKey,
      amount: result.intent.amount,
      recipient: result.intent.recipient,
      succeeded: result.succeeded,
      isPending: result.isPending,
      failureCode: result.failureCode,
      timestamp: DateTime.now(),
      reference: result.reference,
    );
  }

  /// Human label for Activity: FAILED vs completed vs PENDING.
  String get statusLabel {
    if (succeeded) return 'COMPLETED';
    if (isPending) return 'PENDING';
    return 'FAILED';
  }
}
