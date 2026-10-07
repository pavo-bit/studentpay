import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../domain/payment_failure.dart';
import '../../domain/payment_kinds.dart';
import '../../domain/payment_models.dart';
import '../../domain/payment_receipt.dart';
import '../../domain/payment_service.dart';
import '../../../activity/presentation/pages/activity_page.dart';
import '../payment_scope.dart';
import '../widgets/payment_widgets.dart';
import 'add_money_page.dart';

/// Generic payment details: recipient → amount/category/note → smart
/// preview → confirmation → processing → success/failure. All money
/// movement flows through [PaymentService]; the page owns only UI state.
class PaymentDetailPage extends StatefulWidget {
  final String merchant;
  final double suggestedAmount;
  final String category;
  final String source;
  final PaymentService? service;
  const PaymentDetailPage({
    super.key,
    required this.merchant,
    this.suggestedAmount = 120,
    this.category = 'Food',
    this.source = 'merchant',
    this.service,
  });

  @override
  State<PaymentDetailPage> createState() => _PaymentDetailPageState();
}

class _PaymentDetailPageState extends State<PaymentDetailPage> {
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late String _category;
  String? _error;
  PaymentStatus _status = PaymentStatus.idle;
  static const _cats = PaymentCategories.spending;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(
        text: widget.suggestedAmount.toStringAsFixed(0));
    _note = TextEditingController();
    _category = widget.category;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  double get _amt => parseAmount(_amount.text);

  @override
  Widget build(BuildContext context) {
    if (_status == PaymentStatus.processing) {
      return Scaffold(
        appBar: AppBar(leading: const BackButton(color: AppColors.ink)),
        body: SafeArea(
          child: PaymentProcessingView(
              amount: _amt, merchant: widget.merchant),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Pay', style: AppTextStyles.sectionTitle()),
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
                  radius: 32,
                  backgroundColor: AppColors.primarySoft,
                  child: Text(
                      widget.merchant.isNotEmpty
                          ? widget.merchant[0]
                          : '?',
                      style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 28)),
                ),
              ),
              const SizedBox(height: 10),
              Text(widget.merchant,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 18),
              AmountInput(
                controller: _amount,
                label: 'Amount',
                errorText: _error,
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 12),
              Text('Category', style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: _cats
                    .map((c) => ChoiceChip(
                          label: Text(c),
                          selected: _category == c,
                          selectedColor: AppColors.primarySoft,
                          onSelected: (_) =>
                              setState(() => _category = c),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 80,
                decoration:
                    const InputDecoration(labelText: 'Note (optional)'),
              ),
              const SizedBox(height: 18),
              PrimaryButton(
                label: 'Continue',
                onPressed: _amt > 0 ? _openPreview : null,
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  void _openPreview() {
    final engine = FinanceScope.maybeOf(context);
    final effective = engine ?? FinanceEngine.fromMocks();
    final service = widget.service ??
        PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(effective);
    // Validate up-front: the preview never opens for an invalid intent,
    // and nothing executes merely because the preview was shown.
    final created = service.createIntent(
      amount: _amt,
      recipient: widget.merchant,
      category: _category,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      source: widget.source,
      from: 'pay_detail',
    );
    if (created.intent == null) {
      setState(() => _error =
          PaymentFailureMapper.forCode(created.code!).message);
      return;
    }
    final intent = created.intent!;
    showAppSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 12),
          Text('Smart payment check',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 12),
          SmartPreviewCard(
              amount: _amt,
              merchant: widget.merchant,
              category: _category),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: SecondaryButton(
                  label: 'Go back',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PrimaryButton(
                  label: 'Continue payment',
                  onPressed: () {
                    Navigator.of(context).pop();
                    // Explicit confirmation precedes any money movement.
                    if (!service.confirm(intent, from: 'pay_detail')) {
                      return;
                    }
                    _pay(service, intent);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _viewActivity(BuildContext context) {
    // Wrapped so the tab page (which relies on AppShell's Scaffold for
    // Material) also renders standalone.
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => const Scaffold(body: ActivityPage())),
    );
  }

  Future<void> _pay(PaymentService service, PaymentIntent intent) async {
    setState(() => _status = PaymentStatus.processing);
    PaymentResult result;
    try {
      // Unified entry (authoritative backend when bound, local otherwise).
      // Offline never touches the service: typed offline result, no ledger.
      if (!await PaymentScope.ensureOnline()) {
        result = service.offlineFailure(intent, source: widget.source);
      } else {
        result = await service.run(intent, source: widget.source);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _status = PaymentStatus.failure);
      _showGenericFailure();
      return;
    }
    if (!mounted) return;
    if (result.succeeded) {
      setState(() => _status = PaymentStatus.success);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PaymentResultPage(
            success: true,
            amount: _amt,
            merchant: widget.merchant,
            balanceAfter: result.transaction?.balanceAfter,
            safeAfter: result.transaction?.safeAfter,
            paymentId: result.intent.id,
            reference: result.reference,
            record: PaymentRecord.fromResult(
              result,
              backendConfirmed: service.isAuthoritativeBackend,
            ),
            onDone: () => Navigator.of(context).pop(),
            onViewActivity: _viewActivity,
          ),
        ),
      );
      return;
    }
    if (result.isPending) {
      setState(() => _status = PaymentStatus.idle);
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PaymentResultPage(
            success: false,
            isPending: true,
            isUnconfirmed: result.isUnconfirmed,
            amount: _amt,
            merchant: widget.merchant,
            paymentId: result.intent.id,
            onDone: () => Navigator.of(context).pop(),
            onViewActivity: _viewActivity,
            onCheckStatus: result.isUnconfirmed
                ? () => _checkStatus(service, intent)
                : null,
          ),
        ),
      );
      return;
    }
    setState(() => _status = PaymentStatus.failure);
    final failure = result.failure!;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentResultPage(
          success: false,
          amount: _amt,
          merchant: widget.merchant,
          failure: failure,
          onDone: () => Navigator.of(context).pop(),
          onAction: (a) => _handleFailureAction(
              a, service, failure, intent),
        ),
      ),
    );
  }

  /// Status check for ambiguous payments: resolves WITHOUT creating a
  /// new payment. Success replaces the screen; still-unknown stays put
  /// with guidance instead of a blind retry.
  Future<void> _checkStatus(
      PaymentService service, PaymentIntent intent) async {
    final resolved =
        await service.resolveUnknown(intent, source: widget.source);
    if (!mounted) return;
    if (resolved.succeeded) {
      setState(() => _status = PaymentStatus.success);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PaymentResultPage(
            success: true,
            amount: resolved.intent.amount,
            merchant: resolved.intent.recipient,
            balanceAfter: resolved.transaction?.balanceAfter,
            safeAfter: resolved.transaction?.safeAfter,
            paymentId: resolved.intent.id,
            reference: resolved.reference,
            record: PaymentRecord.fromResult(
              resolved,
              backendConfirmed: service.isAuthoritativeBackend,
            ),
            onDone: () => Navigator.of(context).pop(),
            onViewActivity: _viewActivity,
          ),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Still unconfirmed — check Activity before trying again. No new payment was created.')));
  }

  void _showGenericFailure() {    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentResultPage(
          success: false,
          amount: _amt,
          merchant: widget.merchant,
          error: 'We couldn\'t complete the payment. Try again.',
          onDone: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  void _handleFailureAction(PaymentRecoveryAction action,
      PaymentService service, PaymentFailure failure, PaymentIntent intent) {
    switch (action.id) {
      case PaymentRecoveryAction.checkStatus:
        Navigator.of(context).pop();
        _checkStatus(service, intent);
        break;
      case PaymentRecoveryAction.tryAgain:
      case PaymentRecoveryAction.startNew:
        Navigator.of(context).pop();
        // Retry through the service: same payment id, fresh idempotency
        // key — a double tap can never mint two ledger events.
        service
            .retry(PaymentResult.failure(
                intent: intent, failure: failure))
            .then((result) {
          if (!mounted) return;
          if (result.succeeded) {
            setState(() => _status = PaymentStatus.success);
            Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => PaymentResultPage(
                  success: true,
                  amount: _amt,
                  merchant: widget.merchant,
                  balanceAfter: result.transaction?.balanceAfter,
                  safeAfter: result.transaction?.safeAfter,
                  paymentId: result.intent.id,
                  reference: result.reference,
                  onDone: () => Navigator.of(context).pop(),
                  onViewActivity: _viewActivity,
                ),
              ),
            );
          }
        });
        break;
      case PaymentRecoveryAction.addFunds:
        Navigator.of(context).pop();
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AddMoneyPage()),
        );
        break;
      case PaymentRecoveryAction.viewPayment:
      case PaymentRecoveryAction.changeAmount:
      case PaymentRecoveryAction.checkRecipient:
      case PaymentRecoveryAction.chooseRecipient:
      case PaymentRecoveryAction.cancel:
      case PaymentRecoveryAction.done:
        Navigator.of(context).pop();
        break;
      default:
        Navigator.of(context).pop();
        break;
    }
  }
}
