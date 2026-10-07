/// Structured payment failure codes, results and recovery metadata.
///
/// Hardening layer over the existing payment architecture. Widgets must
/// never invent failure copy — they render [PaymentFailure] produced here.
///
/// Invariant: every [PaymentFailure] in this file has
/// `balanceAffected == false`. A failure never mutates the ledger; only a
/// successful [PaymentService] execution calls
/// `FinanceEngine.recordPayment`.
enum PaymentFailureCode {
  invalidAmount,
  recipientNotFound,
  recipientUnavailable,
  selfPayment,
  insufficientBalance,
  duplicatePayment,
  paymentExpired,
  paymentCancelled,
  simulationFailed,
  offline,
  unknown,
  /// Transport ambiguity: the backend may have committed, but the
  /// response was lost. Never a success claim, never a blind retry —
  /// resolve status first. Distinct from [unknown] (a definite failure).
  unconfirmed,
}

/// Structured failure result for a failed payment.
///
/// Lives in the payment/domain layer — never constructed inside widgets.
class PaymentFailure {
  final PaymentFailureCode code;
  final String title;
  final String message;
  final String suggestedAction;
  final bool retryable;
  final bool balanceAffected;

  const PaymentFailure({
    required this.code,
    required this.title,
    required this.message,
    required this.suggestedAction,
    required this.retryable,
    required this.balanceAffected,
  });

  /// Machine-readable code name, e.g. `INSUFFICIENT_BALANCE`.
  String get codeName => PaymentFailureMapper.codeName(code);
}

/// Centralized mapper: [PaymentFailureCode] → user-facing explanation.
///
/// No raw exceptions or stack traces ever reach the UI through this path.
abstract final class PaymentFailureMapper {
  static PaymentFailure forCode(PaymentFailureCode code) {
    switch (code) {
      case PaymentFailureCode.invalidAmount:
        return const PaymentFailure(
          code: PaymentFailureCode.invalidAmount,
          title: 'Invalid amount',
          message: 'Enter an amount greater than ₹0.',
          suggestedAction: 'Enter a valid amount.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.recipientNotFound:
        return const PaymentFailure(
          code: PaymentFailureCode.recipientNotFound,
          title: 'Recipient not found',
          message:
              "We couldn't find a Studentpe account for this recipient.",
          suggestedAction: 'Check the recipient details and try again.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.recipientUnavailable:
        return const PaymentFailure(
          code: PaymentFailureCode.recipientUnavailable,
          title: 'Recipient unavailable',
          message: "This recipient can't receive payments right now.",
          suggestedAction: 'Try again later.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.selfPayment:
        return const PaymentFailure(
          code: PaymentFailureCode.selfPayment,
          title: 'Payment not allowed',
          message: "You can't send money to yourself.",
          suggestedAction: 'Choose another recipient.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.insufficientBalance:
        return const PaymentFailure(
          code: PaymentFailureCode.insufficientBalance,
          title: 'Insufficient balance',
          message:
              "Your available balance isn't enough for this payment.",
          suggestedAction:
              'Reduce the payment amount or add simulated funds.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.duplicatePayment:
        return const PaymentFailure(
          code: PaymentFailureCode.duplicatePayment,
          title: 'Payment already processed',
          message: 'This payment has already been submitted.',
          suggestedAction:
              'Check your Activity to view the existing transaction.',
          retryable: false,
          balanceAffected: false,
        );
      case PaymentFailureCode.paymentExpired:
        return const PaymentFailure(
          code: PaymentFailureCode.paymentExpired,
          title: 'Payment expired',
          message: 'This payment request is no longer valid.',
          suggestedAction: 'Start a new payment.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.paymentCancelled:
        return const PaymentFailure(
          code: PaymentFailureCode.paymentCancelled,
          title: 'Payment cancelled',
          message: 'The payment was cancelled before completion.',
          suggestedAction:
              'You can start the payment again whenever you\'re ready.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.simulationFailed:
        return const PaymentFailure(
          code: PaymentFailureCode.simulationFailed,
          title: "Payment couldn't be completed",
          message:
              "The simulated payment service couldn't complete this payment.",
          suggestedAction: 'Try again.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.offline:
        return const PaymentFailure(
          code: PaymentFailureCode.offline,
          title: "You're offline",
          message:
              "This payment can't be completed while the required service is unavailable.",
          suggestedAction: 'Check your connection and try again.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.unknown:
        return const PaymentFailure(
          code: PaymentFailureCode.unknown,
          title: 'Payment failed',
          message: "We couldn't complete this payment.",
          suggestedAction: 'Try again.',
          retryable: true,
          balanceAffected: false,
        );
      case PaymentFailureCode.unconfirmed:
        return const PaymentFailure(
          code: PaymentFailureCode.unconfirmed,
          title: 'Payment status unknown',
          message:
              'Payment status could not be confirmed. Your bank may still have processed it.',
          suggestedAction:
              'Check payment status before trying again — do not send a new payment yet.',
          retryable: false,
          balanceAffected: false,
        );
    }
  }

  static String codeName(PaymentFailureCode code) {
    switch (code) {
      case PaymentFailureCode.invalidAmount:
        return 'INVALID_AMOUNT';
      case PaymentFailureCode.recipientNotFound:
        return 'RECIPIENT_NOT_FOUND';
      case PaymentFailureCode.recipientUnavailable:
        return 'RECIPIENT_UNAVAILABLE';
      case PaymentFailureCode.selfPayment:
        return 'SELF_PAYMENT';
      case PaymentFailureCode.insufficientBalance:
        return 'INSUFFICIENT_BALANCE';
      case PaymentFailureCode.duplicatePayment:
        return 'DUPLICATE_PAYMENT';
      case PaymentFailureCode.paymentExpired:
        return 'PAYMENT_EXPIRED';
      case PaymentFailureCode.paymentCancelled:
        return 'PAYMENT_CANCELLED';
      case PaymentFailureCode.simulationFailed:
        return 'SIMULATION_FAILED';
      case PaymentFailureCode.offline:
        return 'OFFLINE';
      case PaymentFailureCode.unknown:
        return 'UNKNOWN';
      case PaymentFailureCode.unconfirmed:
        return 'UNCONFIRMED';
    }
  }

  static PaymentFailureCode fromName(String name) {
    switch (name) {
      case 'INVALID_AMOUNT':
        return PaymentFailureCode.invalidAmount;
      case 'RECIPIENT_NOT_FOUND':
        return PaymentFailureCode.recipientNotFound;
      case 'RECIPIENT_UNAVAILABLE':
        return PaymentFailureCode.recipientUnavailable;
      case 'SELF_PAYMENT':
        return PaymentFailureCode.selfPayment;
      case 'INSUFFICIENT_BALANCE':
        return PaymentFailureCode.insufficientBalance;
      case 'DUPLICATE_PAYMENT':
        return PaymentFailureCode.duplicatePayment;
      case 'PAYMENT_EXPIRED':
        return PaymentFailureCode.paymentExpired;
      case 'PAYMENT_CANCELLED':
        return PaymentFailureCode.paymentCancelled;
      case 'SIMULATION_FAILED':
        return PaymentFailureCode.simulationFailed;
      case 'OFFLINE':
        return PaymentFailureCode.offline;
      case 'UNKNOWN':
        return PaymentFailureCode.unknown;
      case 'UNCONFIRMED':
        return PaymentFailureCode.unconfirmed;
      default:
        return PaymentFailureCode.unknown;
    }
  }
}

/// Explicit recovery action offered on the failure screen.
///
/// Determined by the failure type — the UI never hard-codes a single
/// "Try Again" button.
class PaymentRecoveryAction {
  final String id;
  final String label;
  final bool isPrimary;

  const PaymentRecoveryAction({
    required this.id,
    required this.label,
    this.isPrimary = false,
  });

  static const String changeAmount = 'change_amount';
  static const String addFunds = 'add_funds';
  static const String checkRecipient = 'check_recipient';
  static const String chooseRecipient = 'choose_recipient';
  static const String tryAgain = 'try_again';
  static const String cancel = 'cancel';
  static const String viewPayment = 'view_payment';
  static const String done = 'done';
  static const String startNew = 'start_new';
  static const String checkStatus = 'check_status';
}

/// Failure-type → differentiated actions (spec §8).
abstract final class PaymentRecoveryActions {
  static List<PaymentRecoveryAction> forCode(PaymentFailureCode code) {
    switch (code) {
      case PaymentFailureCode.invalidAmount:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.changeAmount,
              label: 'Change Amount',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.recipientNotFound:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.checkRecipient,
              label: 'Check Recipient',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.recipientUnavailable:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.tryAgain,
              label: 'Try Again',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.selfPayment:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.chooseRecipient,
              label: 'Choose Recipient',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.insufficientBalance:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.changeAmount,
              label: 'Change Amount',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.addFunds,
              label: 'Add Simulated Funds'),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.duplicatePayment:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.viewPayment,
              label: 'View Payment',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.done, label: 'Done'),
        ];
      case PaymentFailureCode.paymentExpired:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.startNew,
              label: 'Start New Payment',
              isPrimary: true),
        ];
      case PaymentFailureCode.paymentCancelled:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.startNew,
              label: 'Start New Payment',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.done, label: 'Done'),
        ];
      case PaymentFailureCode.simulationFailed:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.tryAgain,
              label: 'Try Again',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.offline:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.tryAgain,
              label: 'Try Again',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.unknown:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.tryAgain,
              label: 'Try Again',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.cancel, label: 'Cancel'),
        ];
      case PaymentFailureCode.unconfirmed:
        return const [
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.checkStatus,
              label: 'Check Status',
              isPrimary: true),
          PaymentRecoveryAction(
              id: PaymentRecoveryAction.done, label: 'Done'),
        ];
    }
  }
}
