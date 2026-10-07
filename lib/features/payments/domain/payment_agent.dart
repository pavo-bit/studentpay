import '../../../core/utils/formatters.dart';
import '../../agent/domain/agent_models.dart';
import 'payment_failure.dart';
import 'payment_models.dart';

/// Grounded payment-failure explanations for the Agent.
///
/// The Agent never determines the reason: every string here comes from the
/// actual [PaymentFailure] / [PaymentResult] produced by [PaymentService].
/// No failure result → no failure explanation.
abstract final class AgentPaymentExplainer {
  /// Explains one structured failure. Amount/recipient are display-only
  /// context; the reason always comes from [failure].
  static AgentResponse explainFailure(
    PaymentFailure failure, {
    double? amount,
    String? recipient,
  }) {
    final amountBit =
        amount != null ? inr(amount) : 'Your payment';
    final toBit = recipient != null && recipient.trim().isNotEmpty
        ? ' to $recipient'
        : '';
    final balanceBit = failure.balanceAffected
        ? 'Your balance was affected.'
        : 'No money was deducted.';
    final text =
        '$amountBit$toBit failed because ${failure.message} $balanceBit ${failure.suggestedAction}';
    final retryable = failure.retryable &&
        failure.code != PaymentFailureCode.duplicatePayment;
    return AgentResponse(
      type: AgentResponseType.text,
      headline: failure.title,
      text: text,
      actions: retryable
          ? const [
              AgentAction('retry_payment', 'Try again'),
              AgentAction('view_activity', 'View activity'),
            ]
          : const [AgentAction('view_activity', 'View activity')],
      usedTools: const ['payment_result'],
      evidence: const ['payment.failure_code', 'payment.balance_affected'],
    );
  }

  /// Explains a full service result. Success and pending have their own
  /// grounded copy; failures delegate to [explainFailure].
  static AgentResponse explainResult(PaymentResult result) {
    if (result.succeeded) {
      return AgentResponse(
        type: AgentResponseType.text,
        headline: 'Payment successful',
        text:
            'Your ${inr(result.intent.amount)} payment to ${result.intent.recipient} completed.',
        actions: const [AgentAction('view_activity', 'View activity')],
        usedTools: const ['payment_result'],
        evidence: const ['payment.status'],
      );
    }
    if (result.isUnconfirmed) {
      return const AgentResponse(
        type: AgentResponseType.text,
        headline: 'Payment status unknown',
        text:
            'Payment status could not be confirmed — your bank may still have processed it. Check Activity before trying again; do not send a new payment yet.',
        actions: [AgentAction('view_activity', 'View activity')],
        usedTools: ['payment_result'],
        evidence: ['payment.status'],
      );
    }
    if (result.isPending) {
      return const AgentResponse(
        type: AgentResponseType.text,
        headline: 'Payment pending',
        text:
            'Your payment is still being confirmed. Check Activity before trying again — no money has been deducted yet.',
        actions: [AgentAction('view_activity', 'View activity')],
        usedTools: ['payment_result'],
        evidence: ['payment.status'],
      );
    }
    final failure = result.failure;
    if (failure == null) {
      return const AgentResponse(
        type: AgentResponseType.text,
        headline: 'Payment status unavailable',
        text:
            'I could not verify the payment result. Check Activity before trying again.',
        actions: [AgentAction('view_activity', 'View activity')],
        usedTools: ['payment_result'],
        evidence: ['payment.status'],
      );
    }
    return explainFailure(
      failure,
      amount: result.intent.amount,
      recipient: result.intent.recipient,
    );
  }

  /// One-line grounded summary, e.g. for logs or quick replies.
  static String summarize(PaymentResult result) {
    if (result.succeeded) {
      return 'Your ${inr(result.intent.amount)} payment to ${result.intent.recipient} completed.';
    }
    if (result.isUnconfirmed) {
      return 'Your ${inr(result.intent.amount)} payment to ${result.intent.recipient} could not be confirmed. Check Activity before trying again.';
    }
    if (result.isPending) {
      return 'Your ${inr(result.intent.amount)} payment to ${result.intent.recipient} is pending confirmation.';
    }
    final f = result.failure;
    if (f == null) return 'Payment status unavailable.';
    return 'Your ${inr(result.intent.amount)} payment to ${result.intent.recipient} failed because ${f.message} No money was deducted.';
  }
}
