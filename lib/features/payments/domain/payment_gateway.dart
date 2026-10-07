import 'payment_failure.dart';
import 'payment_models.dart';

/// Outcome of one gateway charge. No ledger side effects here — the
/// service decides whether to mutate [FinanceEngine].
class PaymentGatewayOutcome {
  final bool succeeded;
  final bool isPending;
  final PaymentFailureCode? failureCode;
  final String? reference;

  const PaymentGatewayOutcome._({
    required this.succeeded,
    this.isPending = false,
    this.failureCode,
    this.reference,
  });

  factory PaymentGatewayOutcome.success({String? reference}) {
    return PaymentGatewayOutcome._(succeeded: true, reference: reference);
  }

  factory PaymentGatewayOutcome.failed(PaymentFailureCode code) {
    return PaymentGatewayOutcome._(succeeded: false, failureCode: code);
  }

  factory PaymentGatewayOutcome.pending() {
    return const PaymentGatewayOutcome._(succeeded: false, isPending: true);
  }
}

/// Payment gateway abstraction. The simulated implementation below is the
/// only one in the prototype; production would back this with the
/// `create_payment` RPC without changing [PaymentService].
abstract class PaymentGateway {
  Future<PaymentGatewayOutcome> charge(PaymentIntent intent);
}

/// Deterministic simulated gateway for testing/demo.
///
/// No randomness: [mode] selects the exact scenario. `success` still runs
/// real recipient/offline/duplicate checks; the other modes force their
/// failure regardless of input.
class SimulatedPaymentGateway implements PaymentGateway {
  SimulationMode mode;
  bool offline;
  final Set<String> knownRecipients;
  final Set<String> unavailableRecipients;
  final Set<String> _processedKeys = {};
  final Duration latency;

  SimulatedPaymentGateway({
    this.mode = SimulationMode.success,
    this.offline = false,
    Set<String>? knownRecipients,
    Set<String>? unavailableRecipients,
    this.latency = const Duration(milliseconds: 400),
  })  : knownRecipients = knownRecipients ??
            {
              'Rahul',
              'Aman',
              'Priya',
              'Canteen',
              'Mess',
              'Hostel',
            },
        unavailableRecipients =
            unavailableRecipients ?? const {'BlockedUser'};

  bool get isOffline => offline;

  bool isProcessed(String idempotencyKey) =>
      _processedKeys.contains(idempotencyKey);

  void markProcessed(String idempotencyKey) =>
      _processedKeys.add(idempotencyKey);

  void reset() => _processedKeys.clear();

  bool knowsRecipient(String name) {
    final needle = name.trim().toLowerCase();
    // Same rule as PaymentService._knows: exact match, or the query
    // names a known merchant inline ("Campus Canteen" → "Canteen").
    // One-directional so short queries never match everything.
    return knownRecipients.any((k) {
      final known = k.toLowerCase();
      return known == needle ||
          (known.length >= 3 && needle.contains(known));
    });
  }

  bool isRecipientUnavailable(String name) {
    if (mode == SimulationMode.recipientUnavailable) return true;
    final needle = name.trim().toLowerCase();
    return unavailableRecipients.any((k) => k.toLowerCase() == needle);
  }

  @override
  Future<PaymentGatewayOutcome> charge(PaymentIntent intent) async {
    if (latency != Duration.zero) {
      await Future.delayed(latency);
    }
    // Offline short-circuits everything.
    if (offline) {
      return PaymentGatewayOutcome.failed(PaymentFailureCode.offline);
    }
    // Idempotency: same key twice never charges twice.
    if (_processedKeys.contains(intent.idempotencyKey)) {
      return PaymentGatewayOutcome.failed(
          PaymentFailureCode.duplicatePayment);
    }
    switch (mode) {
      case SimulationMode.success:
        break; // fall through to real checks below
      case SimulationMode.insufficientBalance:
        return PaymentGatewayOutcome.failed(
            PaymentFailureCode.insufficientBalance);
      case SimulationMode.recipientUnavailable:
        return PaymentGatewayOutcome.failed(
            PaymentFailureCode.recipientUnavailable);
      case SimulationMode.recipientNotFound:
        return PaymentGatewayOutcome.failed(
            PaymentFailureCode.recipientNotFound);
      case SimulationMode.duplicate:
        return PaymentGatewayOutcome.failed(
            PaymentFailureCode.duplicatePayment);
      case SimulationMode.pending:
        return PaymentGatewayOutcome.pending();
      case SimulationMode.genericFailure:
        return PaymentGatewayOutcome.failed(
            PaymentFailureCode.simulationFailed);
    }
    // Real checks in success mode.
    if (!knowsRecipient(intent.recipient)) {
      return PaymentGatewayOutcome.failed(
          PaymentFailureCode.recipientNotFound);
    }
    if (isRecipientUnavailable(intent.recipient)) {
      return PaymentGatewayOutcome.failed(
          PaymentFailureCode.recipientUnavailable);
    }
    _processedKeys.add(intent.idempotencyKey);
    return PaymentGatewayOutcome.success(
      reference:
          'SIM-${DateTime.now().millisecondsSinceEpoch % 100000000}',
    );
  }
}
