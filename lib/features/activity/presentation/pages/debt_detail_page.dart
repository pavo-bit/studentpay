import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/error/app_exception.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/sync/connectivity_service.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../payments/domain/payment_service.dart';
import '../../../payments/presentation/payment_scope.dart';

/// Debt details: linked items, request/settle with confirmation.
/// Settlement executes through [PaymentService.settleDebt] (simulated
/// gateway → single ledger movement) so debt status changes only after
/// a successful payment and Home stays in sync via [FinanceEngine].
class DebtDetailPage extends StatefulWidget {
  final DebtEntry debt;
  const DebtDetailPage({super.key, required this.debt});

  @override
  State<DebtDetailPage> createState() => _DebtDetailPageState();
}

class _DebtDetailPageState extends State<DebtDetailPage> {
  bool _settled = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.debt;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text(d.person, style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: CircleAvatar(
                  radius: 34,
                  backgroundColor: AppColors.primarySoft,
                  child: Text(
                      d.person.isNotEmpty ? d.person[0] : '?',
                      style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 28)),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _settled
                    ? 'Settled ✓'
                    : d.owedToYou
                        ? '${inr(d.amount)} owed to you'
                        : 'You owe ${inr(d.amount)}',
                textAlign: TextAlign.center,
                style: AppTextStyles.moneyMedium(),
              ),
              const SizedBox(height: 16),
              Text('Linked expenses', style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    _kv('Shared dinner', inr(d.amount * 0.6)),
                    _kv('Movie tickets', inr(d.amount * 0.4)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (!_settled) ...[
                PrimaryButton(
                  label: d.owedToYou
                      ? 'Request ${inr(d.amount)}'
                      : 'Settle ${inr(d.amount)}',
                  onPressed: () => d.owedToYou ? _request() : _settle(),
                ),
                const SizedBox(height: 10),
                SecondaryButton(
                    label: 'Mark settled', onPressed: _markSettled),
              ] else
                const AppCard(
                  color: AppColors.successBg,
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          color: AppColors.success),
                      SizedBox(width: 10),
                      Expanded(
                          child: Text(
                              'This debt is settled. The record stays for your history.')),
                    ],
                  ),
                ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  void _request() {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text('Request for ${inr(widget.debt.amount)} sent to ${widget.debt.person}')));
  }

  Future<void> _settle() async {
    // Paying what you owe moves money → confirm + service execution.
    // Debt status flips ONLY on gateway success (checked below).
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Settle ${inr(widget.debt.amount)}?',
      message:
          'This records a simulated payment to ${widget.debt.person} and updates your balance and safe-to-spend.',
      confirmLabel: 'Settle now',
    );
    if (!ok || !mounted) return;
    // Backend-authoritative path: the `settle_debt` RPC flips the debt
    // and writes the settlement row atomically. It moves no wallet money,
    // so the local engine records nothing — the next sync (server wins)
    // reconciles every surface. Demo keeps the simulated movement.
    if (RepositoryProvider.useSupabase) {
      if (!await const ConnectivityService().isOnline()) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'You appear to be offline. Reconnect to settle — nothing changed.')));
        return;
      }
      try {
        await RepositoryProvider.debts().settleDebt(widget.debt.id);
      } catch (e) {
        if (!mounted) return;
        final mapped =
            e is AppException ? e : AppException.fromSupabase(e);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(mapped.message)));
        return;
      }
      if (!mounted) return;
      setState(() => _settled = true);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Settled ✓ synced with server.')));
      return;
    }
    final engine = FinanceScope.maybeOf(context) ?? FinanceEngine.fromMocks();
    final service = PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(engine);
    final result = await service.settleDebt(
      person: widget.debt.person,
      amount: widget.debt.amount,
      youPay: true,
      from: 'debt_settle',
      debtId: widget.debt.id,
    );
    if (!mounted) return;
    if (!result.succeeded) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result.failure?.message ??
              'Settlement failed. No money moved.')));
      return;
    }
    setState(() => _settled = true);
  }

  Future<void> _markSettled() async {
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Mark as settled?',
      message: 'Confirm no money is outstanding for this debt.',
      confirmLabel: 'Mark settled',
    );
    if (!ok || !mounted) return;
    // Same single-commit pipeline as _settle (validation + audit +
    // exactly one ledger movement) — never a direct engine write.
    final engine =
        FinanceScope.maybeOf(context) ?? FinanceEngine.fromMocks();
    final service = PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(engine);
    final result = await service.settleDebt(
      person: widget.debt.person,
      amount: widget.debt.amount,
      youPay: !widget.debt.owedToYou,
      from: 'debt_mark_settled',
    );
    if (!mounted) return;
    if (!result.succeeded) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result.failure?.message ??
              'Settlement failed. No money moved.')));
      return;
    }
    setState(() => _settled = true);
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
