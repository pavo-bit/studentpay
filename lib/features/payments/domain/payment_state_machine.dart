/// Explicit payment lifecycle state machine (pure, testable).
///
/// UI and [PaymentService] move intents through these states; nothing
/// executes merely because a preview opened. Invalid transitions return
/// false instead of throwing so callers map them to typed failures.
enum PaymentLifecycle {
  created,
  confirmed,
  processing,
  success,
  failed,
  pending,
  cancelled,
}

enum PaymentEvent {
  confirm,
  cancel,
  startProcessing,
  succeed,
  fail,
  markPending,
  resolve,
}

abstract final class PaymentStateMachine {
  static const _allowed = <PaymentLifecycle, Set<PaymentEvent>>{
    PaymentLifecycle.created: {
      PaymentEvent.confirm,
      PaymentEvent.cancel,
    },
    PaymentLifecycle.confirmed: {
      PaymentEvent.startProcessing,
      PaymentEvent.cancel,
    },
    PaymentLifecycle.processing: {
      PaymentEvent.succeed,
      PaymentEvent.fail,
      PaymentEvent.markPending,
      PaymentEvent.cancel,
    },
    PaymentLifecycle.pending: {
      PaymentEvent.resolve,
      PaymentEvent.fail,
      PaymentEvent.cancel,
    },
    PaymentLifecycle.success: {},
    PaymentLifecycle.failed: {},
    PaymentLifecycle.cancelled: {},
  };

  static bool can(PaymentLifecycle from, PaymentEvent event) =>
      _allowed[from]?.contains(event) ?? false;

  /// Returns the next state, or null for an illegal transition.
  static PaymentLifecycle? next(PaymentLifecycle from, PaymentEvent event) {
    if (!can(from, event)) return null;
    return switch (event) {
      PaymentEvent.confirm => PaymentLifecycle.confirmed,
      PaymentEvent.cancel => PaymentLifecycle.cancelled,
      PaymentEvent.startProcessing => PaymentLifecycle.processing,
      PaymentEvent.succeed => PaymentLifecycle.success,
      PaymentEvent.fail => PaymentLifecycle.failed,
      PaymentEvent.markPending => PaymentLifecycle.pending,
      // resolve re-enters processing; the subsequent succeed/fail
      // completes the lifecycle exactly once.
      PaymentEvent.resolve => PaymentLifecycle.processing,
    };
  }

  static bool isTerminal(PaymentLifecycle s) =>
      s == PaymentLifecycle.success ||
      s == PaymentLifecycle.failed ||
      s == PaymentLifecycle.cancelled;
}
