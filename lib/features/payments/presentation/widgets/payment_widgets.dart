import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/finance/engines.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../../domain/payment_failure.dart';
import '../../domain/payment_kinds.dart';
import '../../domain/payment_receipt.dart';

/// Smart payment check — impact preview driven by [FinanceEngine].
/// Never forces the decision; the user stays in control.
class SmartPreviewCard extends StatelessWidget {
  final double amount;
  final String merchant;
  final String category;
  const SmartPreviewCard({
    super.key,
    required this.amount,
    required this.merchant,
    this.category = 'Food',
  });

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final snap =
        engine?.snapshot ?? const MockFinancialRepository().snapshot();
    final pv = engine?.preview(amount);
    final afterBalance = pv?.afterBalance ?? (snap.availableBalance - amount);
    final afterSafe =
        pv?.afterSafe ?? (snap.safeToSpendToday - amount).clamp(0, 1e12);
    final tight = afterSafe <= 0;
    final runOutAfter = pv == null
        ? null
        : '${pv.afterRunway.day} ${RunwayEngine.monthAbbr(pv.afterRunway.month)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: CircleAvatar(
            radius: 30,
            backgroundColor: AppColors.primarySoft,
            child: Text(merchant.isNotEmpty ? merchant[0] : '?',
                style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary)),
          ),
        ),
        const SizedBox(height: 12),
        Text(merchant,
            textAlign: TextAlign.center,
            style: AppTextStyles.sectionTitle()),
        Text(category,
            textAlign: TextAlign.center, style: AppTextStyles.secondary()),
        const SizedBox(height: 8),
        Text(inr(amount),
            textAlign: TextAlign.center, style: AppTextStyles.moneyLarge()),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tight ? AppColors.warningBg : AppColors.successBg,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                  tight
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_rounded,
                  color: tight ? AppColors.warning : AppColors.success),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tight
                      ? 'Tight — this uses your full safe room for today'
                      : 'Within your safe spending range',
                  style: AppTextStyles.body()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AppCard(
          color: AppColors.background,
          child: Column(
            children: [
              _kv('Current balance', inr(snap.availableBalance)),
              _kv('After payment', inr(afterBalance)),
              _kv('Safe-to-spend',
                  '${inr(snap.safeToSpendToday)} → ${inr(afterSafe)}'),
              _kv('Projected run-out',
                  runOutAfter == null
                      ? snap.projectedRunOutLabel
                      : '${snap.projectedRunOutLabel} → $runOutAfter'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: AppTextStyles.secondary()),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
      );
}

/// Demo-only banner so simulated money is never mistaken for real money.
class SimulatedBanner extends StatelessWidget {
  const SimulatedBanner({super.key});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.divider),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.science_outlined,
              size: 16, color: AppColors.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              PaymentEnvironment.demo.simulatedLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-page payment result: success or structured failure.
///
/// Success shows engine-confirmed impact. Failure renders the typed
/// [PaymentFailure] — what happened, why, whether money moved, and what
/// to do next — never a bare "Payment Failed". When [failure] is null the
/// legacy generic copy is used so older callers keep working.
class PaymentResultPage extends StatelessWidget {
  final bool success;
  final double amount;
  final String merchant;
  final String? error;
  final double? balanceAfter;
  final double? safeAfter;
  final VoidCallback? onDone;

  /// Structured failure from [PaymentService]; drives title, explanation,
  /// balance note and differentiated actions.
  final PaymentFailure? failure;

  /// Handles recovery-action taps (try again, change amount, ...).
  /// When null, primary actions pop and destructive ones pop as well.
  final void Function(PaymentRecoveryAction action)? onAction;

  /// Traceability: shown on success + receipt. Never fabricated — the
  /// caller passes gateway/engine references through.
  final String? paymentId;
  final String? reference;

  /// Pending outcome: no ledger event exists yet.
  final bool isPending;

  /// Ambiguous outcome: the commit may have happened but confirmation
  /// was lost. Renders "could not be confirmed" copy plus a status
  /// check — never success, never a blind retry.
  final bool isUnconfirmed;

  /// Resolves an unconfirmed payment without creating a new one.
  final VoidCallback? onCheckStatus;

  /// Canonical receipt built from the authoritative result. When
  /// provided, the receipt sheet renders it instead of loose fields.
  final PaymentRecord? record;

  /// Jumps to Activity (transaction detail lives there). Receives the
  /// result page's own context — never a disposed page's context.
  final void Function(BuildContext context)? onViewActivity;

  const PaymentResultPage({
    super.key,
    required this.success,
    required this.amount,
    required this.merchant,
    this.error,
    this.balanceAfter,
    this.safeAfter,
    this.onDone,
    this.failure,
    this.onAction,
    this.paymentId,
    this.reference,
    this.isPending = false,
    this.isUnconfirmed = false,
    this.onCheckStatus,
    this.record,
    this.onViewActivity,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (success) ...[
                const SimulatedBanner(),
                const SizedBox(height: 12),
                SuccessState(
                  title: 'Payment successful ✓',
                  message:
                      '${inr(amount)} · $merchant\nToday · ${FinanceEngine.nowLabel()}',
                ),
                const SizedBox(height: 16),
                if (balanceAfter != null)
                  AppCard(
                    color: AppColors.background,
                    child: Column(
                      children: [
                        _kv('Balance after', inr(balanceAfter!)),
                        if (safeAfter != null)
                          _kv('Safe-to-spend', inr(safeAfter!)),
                        if (paymentId != null)
                          _kv('Payment ID', paymentId!),
                        if (reference != null)
                          _kv('Transaction ID', reference!),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                PrimaryButton(
                    label: 'Done', onPressed: onDone ?? () => Navigator.of(context).pop()),
                const SizedBox(height: 10),
                SecondaryButton(
                  label: 'View receipt',
                  onPressed: () => showAppSheet(
                    context,
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SheetHandle(),
                        const SizedBox(height: 12),
                        Text('Receipt',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.sectionTitle()),
                        const SizedBox(height: 2),
                        Text(
                            record?.environmentLabel ??
                                '${AppBrand.name} · ${AppBrand.simulatedLabel}',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.caption()),
                        const SizedBox(height: 8),
                        if (record != null)
                          ...record!
                              .rows()
                              .map((r) => _kv(r.$1, r.$2))
                        else ...[
                          _kv('From', 'You'),
                          _kv('To', merchant),
                          _kv('Merchant', merchant),
                          _kv('Amount', inr(amount)),
                          _kv('Date',
                              'Today · ${FinanceEngine.nowLabel()}'),
                          _kv('Status', 'SUCCESS'),
                          if (paymentId != null)
                            _kv('Payment ID', paymentId!),
                          if (reference != null)
                            _kv('Transaction ID', reference!),
                          if (balanceAfter != null)
                            _kv('Balance after', inr(balanceAfter!)),
                        ],
                      ],
                    ),
                  ),
                ),
                if (onViewActivity != null) ...[
                  const SizedBox(height: 10),
                  SecondaryButton(
                      label: 'View Activity',
                      onPressed: () => onViewActivity!(context)),
                ],
              ] else if (isPending) ...[
                const SimulatedBanner(),
                const SizedBox(height: 12),
                if (isUnconfirmed) ...[
                  const LoadingState(
                    message: 'Payment status unknown',
                    subMessage:
                        'Payment status could not be confirmed — your bank may still have processed it. No new payment will be created until this is resolved.',
                  ),
                ] else ...[
                  const LoadingState(
                    message: 'Payment pending',
                    subMessage:
                        'Your payment is being confirmed. No transaction exists yet — check Activity before trying again.',
                  ),
                ],
                const SizedBox(height: 8),
                if (paymentId != null)
                  AppCard(
                    color: AppColors.background,
                    child: _kv('Payment ID', paymentId!),
                  ),
                const SizedBox(height: 16),
                if (isUnconfirmed && onCheckStatus != null) ...[
                  PrimaryButton(
                      label: 'Check Status',
                      onPressed: onCheckStatus),
                  const SizedBox(height: 10),
                ],
                PrimaryButton(
                    label: 'Done', onPressed: onDone ?? () => Navigator.of(context).pop()),
                if (onViewActivity != null) ...[
                  const SizedBox(height: 10),
                  SecondaryButton(
                      label: 'View Activity',
                      onPressed: () => onViewActivity!(context)),
                ],
              ] else if (failure != null) ...[
                _StructuredFailureView(
                  amount: amount,
                  merchant: merchant,
                  failure: failure!,
                  onAction: onAction,
                  onDone: onDone,
                ),
              ] else ...[
                const ErrorStateView(
                    message:
                        'Payment couldn\'t be completed. Your money has not been deducted.'),
                const SizedBox(height: 8),
                Text(error ?? 'Please try again.',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.secondary()),
                const SizedBox(height: 16),
                PrimaryButton(
                    label: 'Try again',
                    onPressed: () => Navigator.of(context).pop()),
                const SizedBox(height: 10),
                SecondaryButton(
                    label: 'Back to Pay',
                    onPressed: onDone ?? () => Navigator.of(context).pop()),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: AppTextStyles.secondary()),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
      );
}

/// Structured failure body: what → why → money → recovery → decision.
///
/// Rendered only from a domain [PaymentFailure]. The "No money was
/// deducted" line appears solely when the service confirms
/// `balanceAffected == false` — it is never blindly shown.
class _StructuredFailureView extends StatelessWidget {
  final double amount;
  final String merchant;
  final PaymentFailure failure;
  final void Function(PaymentRecoveryAction action)? onAction;
  final VoidCallback? onDone;

  const _StructuredFailureView({
    required this.amount,
    required this.merchant,
    required this.failure,
    this.onAction,
    this.onDone,
  });

  IconData _iconFor(PaymentFailureCode code) {
    switch (code) {
      case PaymentFailureCode.offline:
        return Icons.wifi_off_rounded;
      case PaymentFailureCode.insufficientBalance:
        return Icons.account_balance_wallet_rounded;
      case PaymentFailureCode.recipientNotFound:
        return Icons.person_search_rounded;
      case PaymentFailureCode.recipientUnavailable:
        return Icons.pause_circle_outline_rounded;
      case PaymentFailureCode.selfPayment:
        return Icons.block_rounded;
      case PaymentFailureCode.duplicatePayment:
        return Icons.library_add_check_rounded;
      case PaymentFailureCode.paymentExpired:
        return Icons.timer_off_rounded;
      case PaymentFailureCode.paymentCancelled:
        return Icons.cancel_outlined;
      case PaymentFailureCode.invalidAmount:
        return Icons.edit_rounded;
      case PaymentFailureCode.simulationFailed:
      case PaymentFailureCode.unknown:
        return Icons.error_outline_rounded;
      case PaymentFailureCode.unconfirmed:
        return Icons.help_outline_rounded;
    }
  }

  void _tap(BuildContext context, PaymentRecoveryAction a) {
    if (onAction != null) {
      onAction!(a);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final actions = PaymentRecoveryActions.forCode(failure.code);
    final recipientBit =
        merchant.trim().isEmpty ? 'the recipient' : merchant;
    return SingleChildScrollView(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          Text('Payment Failed',
              textAlign: TextAlign.center,
              style: AppTextStyles.pageTitle()),
          const SizedBox(height: 6),
          Text("${inr(amount)} wasn't sent to $recipientBit.",
              textAlign: TextAlign.center,
              style: AppTextStyles.secondary()),
          const SizedBox(height: 16),
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: AppColors.criticalBg,
                shape: BoxShape.circle,
              ),
              child: Icon(_iconFor(failure.code),
                  color: AppColors.critical, size: 36),
            ),
          ),
          const SizedBox(height: 12),
          Text(failure.title,
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 6),
          Text(failure.message,
              textAlign: TextAlign.center,
              style: AppTextStyles.secondary()),
          if (!failure.balanceAffected) ...[
            const SizedBox(height: 10),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.successBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.lock_rounded,
                      color: AppColors.success, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No money was deducted from your balance.',
                      style: AppTextStyles.body(
                          color: AppColors.success),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Text(failure.suggestedAction,
              textAlign: TextAlign.center,
              style: AppTextStyles.body()),
          const SizedBox(height: 16),
          for (var i = 0; i < actions.length; i++) ...[
            if (actions[i].isPrimary)
              PrimaryButton(
                label: actions[i].label,
                onPressed: () => _tap(context, actions[i]),
              )
            else
              SecondaryButton(
                label: actions[i].label,
                onPressed: () => _tap(context, actions[i]),
              ),
            if (i < actions.length - 1) const SizedBox(height: 10),
          ],
          const SizedBox(height: 10),
          // Always allow an explicit dismiss for single-action flows.
          if (actions.length == 1)
            SecondaryButton(
              label: 'Done',
              onPressed: onDone ?? () => Navigator.of(context).pop(),
            ),
        ],
      ),
    );
  }
}

/// Activity tile for a failed payment attempt.
///
/// Visually distinct from a successful ledger transaction: FAILED badge,
/// never a balance-after figure.
class FailedPaymentAttemptTile extends StatelessWidget {
  final double amount;
  final String recipient;
  final String failureTitle;
  final VoidCallback? onTap;
  const FailedPaymentAttemptTile({
    super.key,
    required this.amount,
    required this.recipient,
    required this.failureTitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            const CircleAvatar(
              radius: 21,
              backgroundColor: AppColors.criticalBg,
              child: Icon(Icons.error_outline_rounded,
                  color: AppColors.critical, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(recipient,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 14)),
                  Text('$failureTitle · FAILED',
                      style: AppTextStyles.caption()),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('− ${inr(amount)}',
                    style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: AppColors.secondaryText)),
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.criticalBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text('FAILED',
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: AppColors.critical)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Processing state with real pipeline stages (not fake success).
class PaymentProcessingView extends StatelessWidget {
  final double amount;
  final String merchant;
  const PaymentProcessingView(
      {super.key, required this.amount, required this.merchant});
  @override
  Widget build(BuildContext context) {
    return Center(
      child: LoadingState(
        message: 'Processing payment...',
        subMessage: 'Confirming ${inr(amount)} to $merchant',
      ),
    );
  }
}
