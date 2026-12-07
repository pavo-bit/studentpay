import 'dart:async' show unawaited;

import '../../shared/models.dart';
import '../../../core/data/repository_provider.dart';
import '../../../core/error/app_exception.dart';
import '../../../core/finance/finance_engine.dart';
import '../../../core/payment/payment_environment.dart';
import '../../shared/repositories.dart';
import 'payment_failure.dart';
import 'payment_gateway.dart';
import 'payment_intent_store.dart';
import 'payment_kinds.dart';
import 'payment_models.dart';
import 'payment_state_machine.dart';

/// Structured observability event for a failed payment.
///
/// Only non-sensitive fields are recorded: no OTP, passwords, tokens or
/// unnecessary personal financial information.
class PaymentFailureEvent {
  final String type;
  final String paymentId;
  final String failureCode;
  final String source;
  final DateTime timestamp;
  final bool retryable;

  const PaymentFailureEvent({
    this.type = 'payment_failed',
    required this.paymentId,
    required this.failureCode,
    required this.source,
    required this.timestamp,
    required this.retryable,
  });
}

/// In-memory structured log for `payment_failed` events plus the general
/// audit trail. Tests and diagnostics read [events]/[audit]; production
/// can forward them.
class PaymentLogger {
  final List<PaymentFailureEvent> _events = [];
  final List<PaymentAuditEvent> _audit = [];

  List<PaymentFailureEvent> get events => List.unmodifiable(_events);

  List<PaymentAuditEvent> get audit => List.unmodifiable(_audit);

  void logFailed({
    required String paymentId,
    required PaymentFailureCode failureCode,
    required String source,
    required bool retryable,
    DateTime? timestamp,
  }) {
    _events.add(PaymentFailureEvent(
      paymentId: paymentId,
      failureCode: PaymentFailureMapper.codeName(failureCode),
      source: source,
      timestamp: timestamp ?? DateTime.now(),
      retryable: retryable,
    ));
  }

  void log({
    required String type,
    required String paymentId,
    required String source,
    String? detail,
    DateTime? timestamp,
  }) {
    _audit.add(PaymentAuditEvent(
      type: type,
      paymentId: paymentId,
      source: source,
      detail: detail,
      timestamp: timestamp ?? DateTime.now(),
    ));
  }

  void clear() {
    _events.clear();
    _audit.clear();
  }
}

/// Structured audit event for the payment lifecycle (created, confirmed,
/// processing, success, failed, cancelled, pending, resolved, retry,
/// duplicate, auth failure). Only ids, codes and sources — never amounts
/// beyond the event's own, secrets, OTPs or personal data.
class PaymentAuditEvent {
  final String type;
  final String paymentId;
  final String source;
  final String? detail;
  final DateTime timestamp;
  const PaymentAuditEvent({
    required this.type,
    required this.paymentId,
    required this.source,
    this.detail,
    required this.timestamp,
  });
}
/// In-memory history of payment attempts (success + failure + pending).
///
/// Failed attempts are history only — they are never ledger transactions.
/// Successful payments additionally produce an [ActivityTxn] in
/// [FinanceEngine.freshTxns].
class PaymentAttemptLog {
  final List<PaymentAttempt> _attempts = [];

  List<PaymentAttempt> get all => List.unmodifiable(_attempts);

  List<PaymentAttempt> get failed =>
      _attempts.where((a) => !a.succeeded && !a.isPending).toList();

  List<PaymentAttempt> get succeeded =>
      _attempts.where((a) => a.succeeded).toList();

  void record(PaymentAttempt attempt) => _attempts.add(attempt);

  void clear() => _attempts.clear();

  bool hasProcessedKey(String key) =>
      _attempts.any((a) => a.idempotencyKey == key && a.succeeded);
}

/// Structured lifecycle event (created/confirmed/processing/success…).
/// No amounts beyond the event's own, no secrets, no personal data.
class PaymentLifecycleEvent {
  final String type;
  final String paymentId;
  final String source;
  final DateTime timestamp;
  const PaymentLifecycleEvent({
    required this.type,
    required this.paymentId,
    required this.source,
    required this.timestamp,
  });
}

/// Orchestrates validation → gateway → authoritative ledger mutation.
///
/// Rules:
/// - Validation failures return a typed [PaymentFailure] with no ledger,
///   balance, safe-to-spend or runway change.
/// - Only a gateway success calls `FinanceEngine.recordPayment`.
/// - `FAILED` / `CANCELLED` never trigger financial recalculation.
/// - `PENDING` is never treated as a completed transaction.
/// - Duplicate idempotency keys never create a second payment.
class PaymentService {
  final FinanceEngine engine;
  final PaymentGateway gateway;
  final String currentUser;
  final Set<String> knownRecipients;
  final PaymentLogger logger;
  final PaymentAttemptLog attempts;

  /// Optional server persistence (Supabase `create_payment` RPC via
  /// [PaymentRepository]). Null in demo: the local engine ledger is the
  /// truth. When provided, use [executeAuthoritative]: the backend RPC is
  /// the ledger of record and the local engine only mirrors confirmed
  /// rows. Backend errors never rewrite the local result into success.
  final PaymentRepository? backend;

  /// Durable in-flight journal for crash recovery. Null = recovery
  /// disabled (pure unit use). Attached by the session owner with the
  /// signed-in uid; entries are namespaced per uid.
  PaymentIntentJournal? _journal;
  String? _journalUid;

  /// Attaches crash-recovery journaling. Call [recoverUnresolved] after
  /// boot to resolve anything left mid-flight by a previous process.
  void attachJournal(PaymentIntentJournal journal, String uid) {
    _journal = journal;
    _journalUid = uid;
  }

  /// Lifecycle trace: payment_created/confirmed/processing/success/… .
  final List<PaymentLifecycleEvent> lifecycle = [];

  /// Outstanding money requests (obligation records, never transactions).
  final Map<String, PaymentRequest> _requests = {};

  int _requestSeq = 0;

  PaymentService({
    required this.engine,
    required this.gateway,
    this.currentUser = 'You',
    Set<String>? knownRecipients,
    PaymentLogger? logger,
    PaymentAttemptLog? attempts,
    this.backend,
  })  : knownRecipients = knownRecipients ??
            const {'Rahul', 'Aman', 'Priya', 'Canteen', 'Mess', 'Hostel'},
        logger = logger ?? PaymentLogger(),
        attempts = attempts ?? PaymentAttemptLog() {
    // Fail closed: production builds can never bind a simulated gateway.
    // Tests and dev lanes run as non-production (APP_ENV unset), so this
    // never fires outside a real production compile.
    AppEnvironment.requireRealProviders(
      usingSimulation: gateway is SimulatedPaymentGateway,
      what: 'payment gateway',
    );
  }

  /// Demo-mode factory: simulated gateway, local engine truth.
  factory PaymentService.demo(
    FinanceEngine engine, {
    SimulationMode mode = SimulationMode.success,
    String currentUser = 'You',
  }) =>
      PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(mode: mode),
        currentUser: currentUser,
      );

  /// UI entry point: local engine truth + simulated gateway, with the
  /// Supabase backend attached exactly when [RepositoryProvider] resolves
  /// one (configured + signed in). Pages must build services through this
  /// (or inject one for tests) instead of hand-rolling the constructor,
  /// so the backend path cannot be silently dropped.
  factory PaymentService.forEngine(
    FinanceEngine engine, {
    String currentUser = 'You',
  }) =>
      PaymentService(
        engine: engine,
        gateway: SimulatedPaymentGateway(),
        currentUser: currentUser,
        backend: RepositoryProvider.useSupabase
            ? RepositoryProvider.payments()
            : null,
      );

  /// True when the ledger of record is the authoritative backend
  /// (Supabase RPC), not the local engine projection. Mock backends
  /// never qualify — demo truth stays local.
  bool get isAuthoritativeBackend =>
      backend != null && backend!.isAuthoritative;

  /// Unified entry point: authoritative backend when bound, otherwise the
  /// local simulated pipeline. UI calls this — never [execute] vs
  /// [executeAuthoritative] conditionals in pages.
  Future<PaymentResult> run(
    PaymentIntent intent, {
    String source = 'ui',
    DateTime? now,
    ActivityTxn Function()? commit,
  }) {
    if (isAuthoritativeBackend) {
      assert(commit == null,
          'Authoritative settlement routes through settleDebt, not run()');
      return executeAuthoritative(intent, source: source, now: now);
    }
    return execute(intent, source: source, now: now, commit: commit);
  }

  /// Unified top-up entry point, same routing rule as [run].
  Future<PaymentResult> runTopUp({
    required double amount,
    String source = 'add_money',
    String? idempotencyKey,
    String from = 'ui',
  }) =>
      topUp(
          amount: amount,
          source: source,
          idempotencyKey: idempotencyKey,
          from: from);

  /// Journals an intent that reached PROCESSING. Best-effort and
  /// fire-and-forget: journal failures never fail the payment itself,
  /// and sync failure paths ([_fail], [cancel]) stay synchronous.
  void _journalIntent(PaymentIntent intent) {
    final j = _journal;
    final uid = _journalUid;
    if (j == null || uid == null) return;
    unawaited(j.record(uid, {
      'id': intent.id,
      'idempotencyKey': intent.idempotencyKey,
      'amount': intent.amount,
      'recipient': intent.recipient,
      'category': intent.category,
      'note': intent.note,
      'source': intent.source,
      'currency': intent.currency,
      'isTopUp': intent.isTopUp,
      'createdAt': intent.createdAt.toIso8601String(),
      'expiresAt': intent.expiresAt.toIso8601String(),
    }).catchError((_) {}));
  }

  void _unjournalIntent(PaymentIntent intent) {
    final j = _journal;
    final uid = _journalUid;
    if (j == null || uid == null) return;
    unawaited(j.remove(uid, intent.idempotencyKey).catchError((_) {}));
  }

  /// Recovers intents left mid-flight by a crashed process (or a previous
  /// session): each is resolved via [resolveUnknown] — status lookup with
  /// the SAME idempotency key, never a fresh payment. Resolved successes
  /// leave the journal; still-unknown intents stay journaled for later.
  /// Returns one result per journaled intent.
  Future<List<PaymentResult>> recoverUnresolved({
    String source = 'boot_recovery',
  }) async {
    final j = _journal;
    final uid = _journalUid;
    if (j == null || uid == null) return const [];
    final out = <PaymentResult>[];
    late final List<Map<String, dynamic>> rows;
    try {
      rows = await j.loadAll(uid);
    } catch (_) {
      return const [];
    }
    for (final m in rows) {
      try {
        final intent = PaymentIntent(
          id: (m['id'] as String?) ?? '',
          idempotencyKey: (m['idempotencyKey'] as String?) ?? '',
          amount: ((m['amount'] as num?) ?? 0).toDouble(),
          recipient: (m['recipient'] as String?) ?? '',
          category: (m['category'] as String?) ?? 'Sent',
          note: m['note'] as String?,
          createdAt: DateTime.tryParse(m['createdAt'] as String? ?? '') ??
              DateTime.now(),
          expiresAt: DateTime.tryParse(m['expiresAt'] as String? ?? '') ??
              DateTime.now().add(const Duration(minutes: 10)),
          source: (m['source'] as String?) ?? 'merchant',
          currency: (m['currency'] as String?) ?? 'INR',
          isTopUp: (m['isTopUp'] as bool?) ?? false,
        );
        if (intent.id.isEmpty ||
            intent.idempotencyKey.isEmpty) {
          await j.remove(uid, intent.idempotencyKey);
          continue;
        }
        final r =
            await resolveUnknown(intent, source: source);
        out.add(r);
        if (r.succeeded) {
          await j.remove(uid, intent.idempotencyKey);
        }
      } catch (_) {
        // One bad row never blocks the rest.
      }
    }
    return out;
  }

  void _lifecycle(String type, String paymentId, String source,
      {String? detail}) {
    lifecycle.add(PaymentLifecycleEvent(
      type: type,
      paymentId: paymentId,
      source: source,
      timestamp: DateTime.now(),
    ));
    logger.log(
        type: type, paymentId: paymentId, source: source, detail: detail);
  }

  bool _knows(String name) {
    final needle = name.trim().toLowerCase();
    return knownRecipients.any((k) {
      final known = k.toLowerCase();
      // Exact match, or the query names a known merchant/person inline
      // ("Campus Canteen" → "Canteen"). One-directional on purpose:
      // short queries must not match everything.
      return known == needle ||
          (known.length >= 3 && needle.contains(known));
    });
  }

  bool _isSelf(String name) {
    final needle = name.trim().toLowerCase();
    if (needle == 'you') return true;
    return needle == currentUser.trim().toLowerCase();
  }

  PaymentResult _fail(
    PaymentIntent intent,
    PaymentFailureCode code,
    String source,
  ) {
    // Terminal outcome: the journal entry (if any) is stale.
    _unjournalIntent(intent);
    final failure = PaymentFailureMapper.forCode(code);
    logger.logFailed(
      paymentId: intent.id,
      failureCode: code,
      source: source,
      retryable: failure.retryable,
    );
    _lifecycle('payment_failed', intent.id, source);
    final result =
        PaymentResult.failure(intent: intent, failure: failure);
    attempts.record(PaymentAttempt.fromResult(result));
    return result;
  }

  /// Creates a validated intent (CREATED) without moving money.
  /// The UI calls this when the preview opens, [confirm] on explicit
  /// confirmation, and [execute] after that — nothing executes merely
  /// because a preview was shown. Returns the failure code instead of an
  /// intent when validation fails (no ledger touched either way).
  ({PaymentIntent? intent, PaymentFailureCode? code}) createIntent({
    required double amount,
    required String recipient,
    String category = 'Sent',
    String? note,
    String source = 'merchant',
    String currency = 'INR',
    bool isTopUp = false,
    String from = 'ui',
  }) {
    final code = _validate(
      amount: amount,
      recipient: recipient,
      currency: currency,
      category: category,
      isTopUp: isTopUp,
    );
    if (code != null) return (intent: null, code: code);
    final intent = PaymentIntent.create(
      amount: _round2(amount),
      recipient: recipient.trim(),
      category: category,
      note: note,
      source: source,
      currency: currency,
      isTopUp: isTopUp,
    );
    _states[intent.id] = PaymentLifecycle.created;
    _lifecycle('payment_created', intent.id, from);
    return (intent: intent, code: null);
  }

  /// Explicit user confirmation: CREATED → CONFIRMED. Idempotent once
  /// confirmed; false when the intent is already terminal.
  bool confirm(PaymentIntent intent, {String from = 'ui'}) {
    final state = _states[intent.id] ?? PaymentLifecycle.created;
    if (state == PaymentLifecycle.confirmed) return true;
    if (PaymentStateMachine.next(state, PaymentEvent.confirm) == null) {
      return false;
    }
    _states[intent.id] = PaymentLifecycle.confirmed;
    _confirmedKeys.add(intent.id);
    _lifecycle('payment_confirmed', intent.id, from);
    return true;
  }

  final Set<String> _confirmedKeys = {};
  final Map<String, PaymentLifecycle> _states = {};
  final Set<String> _inFlight = {};

  /// Authoritative outcomes by idempotency key. Successes land here
  /// exactly once (at ledger commit); [resolveUnknown] reads them so a
  /// status check can confirm without re-executing.
  final Map<String, PaymentResult> _completedByKey = {};

  PaymentLifecycle lifecycleOf(PaymentIntent intent) =>
      _states[intent.id] ?? PaymentLifecycle.created;

  /// Amount/currency/category rules shared by every entry point.
  /// Null = valid; otherwise the failure code (no ledger touched).
  PaymentFailureCode? _validate({
    required double amount,
    required String recipient,
    required String currency,
    required String category,
    required bool isTopUp,
  }) {
    if (amount.isNaN ||
        !amount.isFinite ||
        amount <= 0 ||
        ((_round2(amount) - amount).abs() > 1e-9)) {
      return PaymentFailureCode.invalidAmount;
    }
    if (currency != 'INR') return PaymentFailureCode.invalidAmount;
    if (!isTopUp && !PaymentCategories.isKnown(category)) {
      return PaymentFailureCode.invalidAmount;
    }
    if (!isTopUp && _isSelf(recipient)) {
      return PaymentFailureCode.selfPayment;
    }
    if (!isTopUp &&
        (recipient.trim().isEmpty || !_knows(recipient))) {
      // Empty search text and unknown names share the same recovery:
      // check the recipient details.
      return PaymentFailureCode.recipientNotFound;
    }
    return null;
  }

  static double _round2(double v) =>
      (v * 100).roundToDouble() / 100;

  /// Executes one payment intent end-to-end.
  ///
  /// [commit] overrides the ledger write (settlements commit through
  /// `recordSettlement` instead of `recordPayment`). Exactly one commit
  /// runs per successful execution — never both.
  Future<PaymentResult> execute(
    PaymentIntent intent, {
    String source = 'ui',
    DateTime? now,
    ActivityTxn Function()? commit,
  }) async {
    final at = now ?? DateTime.now();

    // 0. State machine first: terminal success never re-executes;
    // concurrent in-flight duplicates are rejected safely.
    final tracked = _states[intent.id];
    if (tracked == PaymentLifecycle.success ||
        tracked == PaymentLifecycle.cancelled) {
      return _fail(
          intent,
          tracked == PaymentLifecycle.success
              ? PaymentFailureCode.duplicatePayment
              : PaymentFailureCode.paymentCancelled,
          source);
    }
    if (_inFlight.contains(intent.idempotencyKey)) {
      return _fail(
          intent, PaymentFailureCode.duplicatePayment, source);
    }
    // Programmatic callers confirm by calling: auto-confirm intents that
    // never went through confirm() (UI calls confirm() explicitly).
    if (tracked == null || tracked == PaymentLifecycle.created) {
      _states[intent.id] = PaymentLifecycle.confirmed;
      _confirmedKeys.add(intent.id);
      _lifecycle('payment_confirmed', intent.id, source);
    } else if (tracked == PaymentLifecycle.failed ||
        tracked == PaymentLifecycle.pending) {
      // Re-attempt of a non-terminal intent: resolve back to processing
      // shape via confirmed (no prior ledger mutation exists).
      _states[intent.id] = PaymentLifecycle.confirmed;
      _lifecycle('payment_confirmed', intent.id, source);
    }

    // 1. Lifecycle first: cancelled / expired never touch money.
    if (intent.cancelled) {
      _states[intent.id] = PaymentLifecycle.cancelled;
      return _fail(intent, PaymentFailureCode.paymentCancelled, source);
    }
    if (intent.isExpired(at)) {
      _states[intent.id] = PaymentLifecycle.failed;
      return _fail(intent, PaymentFailureCode.paymentExpired, source);
    }

    // 2. Local validation (deterministic, no ledger side effects).
    final invalid = _validate(
      amount: intent.amount,
      recipient: intent.recipient,
      currency: intent.currency,
      category: intent.category,
      isTopUp: intent.isTopUp,
    );
    if (invalid != null) {
      _states[intent.id] = PaymentLifecycle.failed;
      return _fail(intent, invalid, source);
    }
    // 3. Idempotency before any external call.
    if (attempts.hasProcessedKey(intent.idempotencyKey)) {
      return _fail(
          intent, PaymentFailureCode.duplicatePayment, source);
    }
    if (gateway is SimulatedPaymentGateway &&
        (gateway as SimulatedPaymentGateway)
            .isProcessed(intent.idempotencyKey)) {
      return _fail(
          intent, PaymentFailureCode.duplicatePayment, source);
    }

    // 4. Deterministic balance gate via the authoritative engine.
    // Never allow an overdraft the engine does not support.
    if (!intent.isTopUp && engine.balance < intent.amount) {
      _states[intent.id] = PaymentLifecycle.failed;
      return _fail(
          intent, PaymentFailureCode.insufficientBalance, source);
    }

    // 5. Gateway charge.
    _states[intent.id] = PaymentLifecycle.processing;
    _lifecycle('payment_processing', intent.id, source);
    _inFlight.add(intent.idempotencyKey);
    _journalIntent(intent);
    late final PaymentGatewayOutcome outcome;
    try {
      outcome = await gateway.charge(intent);
    } catch (_) {
      // Transport blew up mid-charge: the backend may have committed.
      // Never claim failure OR success — park as unconfirmed for resolve.
      _states[intent.id] = PaymentLifecycle.pending;
      _lifecycle('payment_unconfirmed', intent.id, source,
          detail: 'gateway transport threw');
      final ambiguous = PaymentResult.unconfirmed(intent: intent);
      attempts.record(PaymentAttempt.fromResult(ambiguous));
      return ambiguous;
    } finally {
      _inFlight.remove(intent.idempotencyKey);
    }

    if (outcome.isPending) {
      _states[intent.id] = PaymentLifecycle.pending;
      _lifecycle('payment_pending', intent.id, source);
      final pending = PaymentResult.pending(intent: intent);
      attempts.record(PaymentAttempt.fromResult(pending));
      return pending;
    }
    if (!outcome.succeeded) {
      final code = outcome.failureCode ?? PaymentFailureCode.unknown;
      _states[intent.id] = PaymentLifecycle.failed;
      // Re-check balance for gateway-reported insufficiency so a stale
      // gateway can never force an overdraft through the ledger.
      if (code == PaymentFailureCode.insufficientBalance) {
        return _fail(
            intent, PaymentFailureCode.insufficientBalance, source);
      }
      return _fail(intent, code, source);
    }

    // 6. Authoritative ledger mutation — the ONLY success path.
    // Exactly one commit: settlement overrides the default debit write.
    final txn = commit != null
        ? commit()
        : engine.recordPayment(
            merchant: intent.recipient,
            amount: intent.amount,
            category: intent.category,
          );
    if (gateway is SimulatedPaymentGateway) {
      (gateway as SimulatedPaymentGateway)
          .markProcessed(intent.idempotencyKey);
    }
    _states[intent.id] = PaymentLifecycle.success;
    _lifecycle('payment_success', intent.id, source);
    _lifecycle('ledger_recorded', intent.id, source);
    _lifecycle('finance_recalculated', intent.id, source);
    var ok = PaymentResult.success(
      intent: intent,
      transaction: txn,
      reference: outcome.reference ?? txn.reference,
    );
    ok = await _persistBackend(ok, source);
    attempts.record(PaymentAttempt.fromResult(ok));
    _completedByKey[intent.idempotencyKey] = ok;
    _unjournalIntent(intent);
    return ok;
  }

  ActivityTxn _recordTopUp(PaymentIntent intent) {
    engine.recordTopUp(amount: intent.amount, source: 'Simulated');
    final now = DateTime.now();
    return ActivityTxn(
      id: 'topup_${now.millisecondsSinceEpoch}',
      title: 'Simulated Top-up',
      category: 'TopUp',
      dayGroup: 'Today',
      timeLabel: FinanceEngine.nowLabel(),
      amount: intent.amount,
      isCredit: true,
      reference: 'SIM-TOPUP-${now.millisecondsSinceEpoch % 100000000}',
      balanceAfter: engine.balance,
      safeAfter: engine.safeToday,
    );
  }

  /// Optional server persistence for Supabase environments. Called AFTER
  /// local success for record-keeping; backend errors are logged and
  /// never rewrite the local result (demo truth stays local).
  Future<PaymentResult> _persistBackend(
      PaymentResult ok, String source) async {
    final b = backend;
    if (b == null) return ok;
    try {
      final receipt = await b.payAuthoritative(
        amount: ok.intent.amount,
        merchant: ok.intent.recipient,
        idempotencyKey: ok.intent.idempotencyKey,
      );
      _lifecycle('backend_synced', ok.intent.id, source);
      return PaymentResult.success(
        intent: ok.intent,
        transaction: ok.transaction!,
        reference: receipt.reference,
      );
    } catch (_) {
      _lifecycle('backend_sync_failed', ok.intent.id, source);
      return ok;
    }
  }

  /// Backend-authoritative execution: simulated gateway stays as the
  /// deterministic success/failure oracle, but the ledger mutation is the
  /// Supabase `create_payment` RPC (atomic, idempotent, RLS-enforced) and
  /// the local [FinanceEngine] only mirrors the confirmed backend row.
  ///
  /// - Gateway failure/pending → same typed failure/pending, no backend
  ///   call, no ledger change (failed payments never produce successful
  ///   financial transactions).
  /// - Backend failure after gateway success → transactionFailed result,
  ///   [AppException.unconfirmedPayment] semantics: no local success is
  ///   fabricated, caller must check activity before retrying. Ambiguous
  ///   commits park as UNCONFIRMED ([PaymentResult.unconfirmed]); recovery
  ///   resolves status via [resolveUnknown] with the SAME idempotency key —
  ///   never a blind fresh-key retry (see [retry]).
  /// - Duplicate idempotency key → duplicatePayment failure, one ledger
  ///   event only (enforced by the gateway dedupe + DB unique constraint,
  ///   not just UI).
  ///
  /// Requires [backend] (Supabase [PaymentRepository]); falls back to
  /// [execute] in demo mode.
  Future<PaymentResult> executeAuthoritative(
    PaymentIntent intent, {
    String source = 'ui',
    DateTime? now,
  }) async {
    if (backend == null) return execute(intent, source: source, now: now);
    final at = now ?? DateTime.now();

    if (intent.cancelled) {
      return _fail(intent, PaymentFailureCode.paymentCancelled, source);
    }
    if (intent.isExpired(at)) {
      return _fail(intent, PaymentFailureCode.paymentExpired, source);
    }
    if (intent.amount <= 0) {
      return _fail(intent, PaymentFailureCode.invalidAmount, source);
    }
    if (intent.recipient.trim().isEmpty || !_knows(intent.recipient)) {
      return _fail(
          intent, PaymentFailureCode.recipientNotFound, source);
    }
    if (_isSelf(intent.recipient)) {
      return _fail(intent, PaymentFailureCode.selfPayment, source);
    }
    if (attempts.hasProcessedKey(intent.idempotencyKey)) {
      return _fail(
          intent, PaymentFailureCode.duplicatePayment, source);
    }
    if (gateway is SimulatedPaymentGateway &&
        (gateway as SimulatedPaymentGateway)
            .isProcessed(intent.idempotencyKey)) {
      return _fail(
          intent, PaymentFailureCode.duplicatePayment, source);
    }
    if (engine.balance < intent.amount) {
      return _fail(
          intent, PaymentFailureCode.insufficientBalance, source);
    }
    // Concurrent same-key executions are rejected safely: without this,
    // two in-flight charges could both persist before either records.
    if (_inFlight.contains(intent.idempotencyKey)) {
      return _fail(
          intent, PaymentFailureCode.duplicatePayment, source);
    }

    _states[intent.id] = PaymentLifecycle.processing;
    _lifecycle('payment_processing', intent.id, source);
    _inFlight.add(intent.idempotencyKey);
    _journalIntent(intent);
    late final PaymentGatewayOutcome outcome;
    try {
      outcome = await gateway.charge(intent);
    } catch (_) {
      // Transport blew up mid-charge: the backend may have committed.
      // Never claim failure OR success — park as unconfirmed for resolve.
      _states[intent.id] = PaymentLifecycle.pending;
      _lifecycle('payment_unconfirmed', intent.id, source,
          detail: 'gateway transport threw');
      final ambiguous = PaymentResult.unconfirmed(intent: intent);
      attempts.record(PaymentAttempt.fromResult(ambiguous));
      return ambiguous;
    } finally {
      _inFlight.remove(intent.idempotencyKey);
    }
    if (outcome.isPending) {
      _states[intent.id] = PaymentLifecycle.pending;
      _lifecycle('payment_pending', intent.id, source);
      final pending = PaymentResult.pending(intent: intent);
      attempts.record(PaymentAttempt.fromResult(pending));
      return pending;
    }
    if (!outcome.succeeded) {
      final code = outcome.failureCode ?? PaymentFailureCode.unknown;
      _states[intent.id] = PaymentLifecycle.failed;
      return _fail(intent, code, source);
    }

    // Gateway succeeded: persist authoritatively BEFORE touching local state.
    try {
      final receipt = await backend!.payAuthoritative(
        amount: intent.amount,
        merchant: intent.recipient,
        idempotencyKey: intent.idempotencyKey,
      );
      if (receipt.status != 'completed') {
        _states[intent.id] = PaymentLifecycle.failed;
        return _fail(intent, PaymentFailureCode.unknown, source);
      }
      final txn = engine.recordPayment(
        merchant: intent.recipient,
        amount: intent.amount,
        category: intent.category,
      );
      if (gateway is SimulatedPaymentGateway) {
        (gateway as SimulatedPaymentGateway)
            .markProcessed(intent.idempotencyKey);
      }
      // Same structured trail as the demo path so observability is
      // uniform; `payment_persisted` marks the backend-confirmed write.
      _states[intent.id] = PaymentLifecycle.success;
      _lifecycle('payment_success', intent.id, source);
      _lifecycle('ledger_recorded', intent.id, source);
      _lifecycle('finance_recalculated', intent.id, source);
      final ok = PaymentResult.success(
        intent: intent,
        transaction: txn,
        reference: receipt.reference,
      );
      attempts.record(PaymentAttempt.fromResult(ok));
      _completedByKey[intent.idempotencyKey] = ok;
      _unjournalIntent(intent);
      _lifecycle('payment_persisted', intent.id, source);
      return ok;
    } catch (e) {
      // The backend layer already separates "definitely failed" (mapped
      // [AppException]) from "commit state unknown" ([AppException]
      // with [AppErrorKind.transactionFailed], i.e. the backend's own
      // unconfirmed-payment signal). Only the latter parks as unconfirmed;
      // everything else is a definite failure with zero ledger mutation.
      final unconfirmed = e is AppException &&
          e.kind == AppErrorKind.transactionFailed;
      if (unconfirmed) {
        _states[intent.id] = PaymentLifecycle.pending;
        _lifecycle('payment_unconfirmed', intent.id, source,
            detail: 'backend did not confirm commit');
        final ambiguous = PaymentResult.unconfirmed(intent: intent);
        attempts.record(PaymentAttempt.fromResult(ambiguous));
        return ambiguous;
      }
      if (e is AppException && e.kind == AppErrorKind.insufficientFunds) {
        _states[intent.id] = PaymentLifecycle.failed;
        return _fail(intent, PaymentFailureCode.insufficientBalance, source);
      }
      _states[intent.id] = PaymentLifecycle.failed;
      return _fail(intent, PaymentFailureCode.unknown, source);
    }
  }

  /// Resolves an ambiguous payment WITHOUT creating a new one.
  ///
  /// Safe for every state, including app restart and network restoration:
  /// - already-confirmed (same session) → returns the stored success and
  ///   emits `status_resolved`; no ledger event, no gateway call;
  /// - authoritative backend bound → replays the SAME idempotency key
  ///   against the backend (the DB unique constraint is the final dedupe
  ///   authority: an existing row returns the original receipt, a missing
  ///   row creates exactly one). A completed receipt is mirrored to the
  ///   engine once; anything else stays unconfirmed;
  /// - demo mode with no other signal → stays unconfirmed with guidance.
  ///
  /// Never mints a fresh key, never re-charges the gateway, never
  /// fabricates success.
  Future<PaymentResult> resolveUnknown(
    PaymentIntent intent, {
    String source = 'status_check',
  }) async {
    final known = _completedByKey[intent.idempotencyKey];
    if (known != null) {
      _states[intent.id] = PaymentLifecycle.success;
      _lifecycle('status_resolved', intent.id, source,
          detail: 'confirmed from session record');
      return known;
    }
    if (backend != null) {
      try {
        final receipt = await backend!.payAuthoritative(
          amount: intent.amount,
          merchant: intent.recipient,
          idempotencyKey: intent.idempotencyKey,
        );
        if (receipt.status != 'completed') {
          return _stillUnknown(intent, source);
        }
        if (attempts.hasProcessedKey(intent.idempotencyKey)) {
          // Mirrored already (e.g. resolved twice): return the record.
          final again = _completedByKey[intent.idempotencyKey];
          if (again != null) return again;
        }
        final txn = engine.recordPayment(
          merchant: intent.recipient,
          amount: intent.amount,
          category: intent.category,
        );
        _states[intent.id] = PaymentLifecycle.success;
        final ok = PaymentResult.success(
          intent: intent,
          transaction: txn,
          reference: receipt.reference,
        );
        attempts.record(PaymentAttempt.fromResult(ok));
        _completedByKey[intent.idempotencyKey] = ok;
        _lifecycle('status_resolved', intent.id, source,
            detail: 'backend confirmed exactly one ledger event');
        _lifecycle('payment_success', intent.id, source);
        _lifecycle('ledger_recorded', intent.id, source);
        _lifecycle('finance_recalculated', intent.id, source);
        return ok;
      } catch (_) {
        return _stillUnknown(intent, source);
      }
    }
    return _stillUnknown(intent, source);
  }

  PaymentResult _stillUnknown(PaymentIntent intent, String source) {
    _states[intent.id] = PaymentLifecycle.pending;
    _lifecycle('status_unconfirmed', intent.id, source,
        detail: 'no authoritative confirmation available');
    final ambiguous = PaymentResult.unconfirmed(intent: intent);
    attempts.record(PaymentAttempt.fromResult(ambiguous));
    return ambiguous;
  }

  /// Retries a failed payment. Only `retryable == true` failures proceed;
  /// `DUPLICATE_PAYMENT` never creates another payment.
  ///
  /// Unsafe states never retry: [PaymentFailureCode.unknown] and
  /// [PaymentFailureCode.unconfirmed] mean the original may already have
  /// committed, so a fresh key could double-charge. Callers must
  /// [resolveUnknown] first; the original result is returned untouched.
  ///
  /// Returns the original [failed] result untouched when retry is unsafe.
  Future<PaymentResult> retry(
    PaymentResult failed, {
    double? newAmount,
    String? newRecipient,
    String source = 'retry',
  }) async {
    final failure = failed.failure;
    if (failed.succeeded || failed.isPending) return failed;
    if (failure == null) return failed;
    if (!failure.retryable) return failed;
    if (failure.code == PaymentFailureCode.duplicatePayment) {
      return failed;
    }
    if (failure.code == PaymentFailureCode.unknown ||
        failure.code == PaymentFailureCode.unconfirmed) {
      logger.log(
        type: 'retry_blocked_unsafe',
        paymentId: failed.intent.id,
        source: source,
        detail: PaymentFailureMapper.codeName(failure.code),
      );
      return failed;
    }
    final next = failed.intent
        .renewForRetry(amount: newAmount, recipient: newRecipient);
    // Fresh attempt of the same payment: reset lifecycle explicitly.
    _states[next.id] = PaymentLifecycle.confirmed;
    _confirmedKeys.add(next.id);
    _lifecycle('payment_confirmed', next.id, source);
    logger.log(
      type: 'retry_attempt',
      paymentId: failed.intent.id,
      source: source,
      detail: 'fresh key ${next.idempotencyKey}',
    );
    return execute(next, source: source);
  }

  /// Builds an offline failure result without touching the gateway or
  /// the ledger. Pages call this when the connectivity gate reports
  /// offline so the typed offline screen renders — never success.
  PaymentResult offlineFailure(PaymentIntent intent,
      {String source = 'ui'}) {
    _states[intent.id] = PaymentLifecycle.failed;
    return _fail(intent, PaymentFailureCode.offline, source);
  }

  /// Builds a cancelled result for an intent (no ledger mutation).
  PaymentResult cancel(PaymentIntent intent, {String source = 'ui'}) {
    _states[intent.id] = PaymentLifecycle.cancelled;
    _lifecycle('payment_cancelled', intent.id, source);
    return _fail(intent, PaymentFailureCode.paymentCancelled, source);
  }

  /// Simulated top-up (ledger credit). No counterparty, no gateway
  /// recipient check — but the same validation, idempotency and
  /// confirmation rules apply. The UI labels this simulated.
  ///
  /// With an authoritative backend bound, the backend `add_funds` call is
  /// the ledger of record: the local engine mirrors only a confirmed
  /// receipt, and a backend failure credits nothing.
  Future<PaymentResult> topUp({
    required double amount,
    String source = 'add_money',
    String? idempotencyKey,
    String from = 'ui',
  }) async {
    final code = _validate(
      amount: amount,
      recipient: 'Self',
      currency: 'INR',
      category: 'TopUp',
      isTopUp: true,
    );
    final now = DateTime.now();
    final key = idempotencyKey ??
        'topup_${now.millisecondsSinceEpoch}';
    final probe = PaymentIntent.create(
      amount: amount,
      recipient: 'Self',
      category: 'TopUp',
      source: source,
      isTopUp: true,
      idempotencyKey: key,
    );
    if (code != null) {
      _states[probe.id] = PaymentLifecycle.failed;
      return _fail(probe, code, from);
    }
    if (attempts.hasProcessedKey(key)) {
      return _fail(probe, PaymentFailureCode.duplicatePayment, from);
    }
    if (_inFlight.contains(key)) {
      return _fail(probe, PaymentFailureCode.duplicatePayment, from);
    }
    _states[probe.id] = PaymentLifecycle.processing;
    _lifecycle('payment_processing', probe.id, from);
    _inFlight.add(key);
    _journalIntent(probe);
    try {
      if (backend != null) {
        final receipt = await backend!.topUpAuthoritative(
          amount: _round2(amount),
          idempotencyKey: key,
        );
        if (receipt.status != 'completed') {
          _states[probe.id] = PaymentLifecycle.failed;
          return _fail(probe, PaymentFailureCode.unknown, from);
        }
      } else {
        await Future.delayed(const Duration(milliseconds: 300));
      }
    } catch (e) {
      _inFlight.remove(key);
      final unconfirmed = e is AppException &&
          e.kind == AppErrorKind.transactionFailed;
      if (unconfirmed) {
        _states[probe.id] = PaymentLifecycle.pending;
        _lifecycle('payment_unconfirmed', probe.id, from,
            detail: 'top-up backend did not confirm');
        final ambiguous = PaymentResult.unconfirmed(intent: probe);
        attempts.record(PaymentAttempt.fromResult(ambiguous));
        return ambiguous;
      }
      _states[probe.id] = PaymentLifecycle.failed;
      return _fail(probe, PaymentFailureCode.unknown, from);
    }
    _inFlight.remove(key);
    final txn = _recordTopUp(probe.copyWith(amount: _round2(amount)));
    _states[probe.id] = PaymentLifecycle.success;
    _lifecycle('payment_success', probe.id, from);
    _lifecycle('ledger_recorded', probe.id, from);
    _lifecycle('finance_recalculated', probe.id, from);
    final ok = PaymentResult.success(
        intent: probe, transaction: txn, reference: txn.reference);
    attempts.record(PaymentAttempt.fromResult(ok));
    _completedByKey[key] = ok;
    _unjournalIntent(probe);
    return ok;
  }

  /// Creates a money request (obligation record — never a transaction).
  /// Returns the record, or the failure code when invalid.
  ({PaymentRequest? request, PaymentFailureCode? code}) createRequest({
    required String recipient,
    required double amount,
    String reason = '',
    String from = 'ui',
  }) {
    final code = _validate(
      amount: amount,
      recipient: recipient,
      currency: 'INR',
      category: 'Transfer',
      isTopUp: false,
    );
    if (code != null) return (request: null, code: code);
    final now = DateTime.now();
    _requestSeq++;
    final req = PaymentRequest(
      id: 'req_${now.millisecondsSinceEpoch}_$_requestSeq',
      recipient: recipient.trim(),
      amount: _round2(amount),
      reason: reason.trim(),
      createdAt: now,
    );
    _requests[req.id] = req;
    _lifecycle('request_created', req.id, from);
    return (request: req, code: null);
  }

  /// Accepts a pending request: acceptance IS the confirmation, and the
  /// resulting debit flows through the same [execute] pipeline.
  /// A failed execution reverts the request to pending so it can be
  /// accepted again; only success consumes it. Double-accept while the
  /// first attempt is in flight (or after success) is rejected without
  /// a second payment.
  Future<PaymentResult> acceptRequest(String requestId,
      {String from = 'ui'}) async {
    final req = _requests[requestId];
    final probe = PaymentIntent.create(
      amount: req?.amount ?? 0,
      recipient: req?.recipient ?? '',
      category: 'Transfer',
      note: req?.reason,
      source: PaymentSource.requestMoney.value,
    );
    if (req == null ||
        req.status != PaymentRequestStatus.pending) {
      return _fail(probe, PaymentFailureCode.paymentExpired, from);
    }
    _requests[requestId] =
        req.copyWith(status: PaymentRequestStatus.accepted);
    _lifecycle('request_accepted', requestId, from);
    final result = await execute(probe, source: from);
    if (!result.succeeded && !result.isPending) {
      // Definite failure: the obligation is still open.
      _requests[requestId] =
          req.copyWith(status: PaymentRequestStatus.pending);
      _lifecycle('request_reopened', requestId, from);
    }
    return result;
  }

  void declineRequest(String requestId, {String from = 'ui'}) {
    final req = _requests[requestId];
    if (req == null) return;
    _requests[requestId] =
        req.copyWith(status: PaymentRequestStatus.declined);
    _lifecycle('request_declined', requestId, from);
  }

  /// Settles a debt through the simulated gateway. Debt status must only
  /// change after success — callers check [PaymentResult.succeeded first.
  /// [debtId] is the server record id when one exists; it is traced in
  /// audit events so demo and backend settlements reconcile to one plan.
  Future<PaymentResult> settleDebt({
    required String person,
    required double amount,
    bool youPay = true,
    String from = 'ui',
    String? debtId,
  }) async {
    final created = createIntent(
      amount: amount,
      recipient: person,
      category: 'Settlement',
      source: PaymentSource.settlement.value,
      from: from,
    );
    if (created.intent == null) {
      final probe = PaymentIntent.create(
          amount: amount, recipient: person, category: 'Settlement');
      final failed = _fail(probe, created.code!, from);
      if (debtId != null) {
        logger.log(
          type: 'settlement_rejected',
          paymentId: probe.id,
          source: from,
          detail: 'debt $debtId',
        );
      }
      return failed;
    }
    confirm(created.intent!, from: from);
    // Single ledger movement: the settlement IS the transfer — the
    // default debit write is replaced, never duplicated.
    final result = await execute(
      created.intent!,
      source: from,
      commit: () => engine.recordSettlement(
          amount: amount, youPay: youPay, person: person),
    );
    if (!result.succeeded) return result;
    _lifecycle('debt_settled', result.intent.id, from,
        detail:
            debtId == null ? null : 'debt $debtId');
    return result;
  }

  /// Resolves a free-text identifier to a known student (name/handle/ID
  /// substring, case-insensitive). Self and unknown identifiers fail
  /// with typed codes; QR payloads resolve via [QrPayload] first.
  ({String? recipient, PaymentFailureCode? code}) resolveRecipient(
      String query) {
    final q = query.trim();
    if (q.isEmpty) {
      return (recipient: null, code: PaymentFailureCode.recipientNotFound);
    }
    final asQr = QrPayload.tryParse(q);
    final selfNeedle = (asQr?.displayName ?? q).toLowerCase();
    if (_isSelf(selfNeedle) ||
        _isSelf(q.split('@').first.trim())) {
      return (recipient: null, code: PaymentFailureCode.selfPayment);
    }
    final handleLocal = asQr?.handle.split('@').first.trim().toLowerCase();
    final candidates = {
      (asQr?.displayName ?? q).toLowerCase(),
      if (handleLocal != null && handleLocal.isNotEmpty) handleLocal,
      q.split('@').first.trim().toLowerCase(),
    };
    final hit = knownRecipients.firstWhere(
      (k) {
        final known = k.toLowerCase();
        return candidates.any((c) =>
            c.isNotEmpty &&
            (known == c ||
                (known.length >= 3 && c.contains(known)) ||
                (c.length >= 3 && known.contains(c))));
      },
      orElse: () => '',
    );
    if (hit.isEmpty) {
      return (recipient: null, code: PaymentFailureCode.recipientNotFound);
    }
    if (_isSelf(hit)) {
      return (recipient: null, code: PaymentFailureCode.selfPayment);
    }
    return (recipient: hit, code: null);
  }

  /// Resolves a QR payload or identifier authoritatively when a backend is
  /// bound (never trusting the display name inside an untrusted QR), falling
  /// back to [resolveRecipient] in local/demo mode.
  Future<({String? recipient, PaymentFailureCode? code})>
      resolveRecipientAuthoritative(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      return (recipient: null, code: PaymentFailureCode.recipientNotFound);
    }
    final asQr = QrPayload.tryParse(q);
    if (asQr != null && isAuthoritativeBackend) {
      final serverName = await backend!.resolveRecipientName(asQr.userId);
      if (serverName == null || serverName.trim().isEmpty) {
        return (recipient: null, code: PaymentFailureCode.recipientNotFound);
      }
      if (_isSelf(serverName)) {
        return (recipient: null, code: PaymentFailureCode.selfPayment);
      }
      return (recipient: serverName, code: null);
    }
    return resolveRecipient(q);
  }
}
