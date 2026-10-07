import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../domain/payment_failure.dart';
import '../../domain/payment_kinds.dart';
import '../../domain/payment_models.dart';
import '../../domain/payment_receipt.dart';
import '../../domain/payment_service.dart';
import '../payment_scope.dart';
import '../../../activity/presentation/pages/activity_page.dart';
import '../widgets/payment_widgets.dart';
import 'add_money_page.dart';

/// Send money: search/select student → amount + note → financial preview
/// → confirmation → processing → success/failure. All money movement
/// flows through [PaymentService]; the page owns only UI state.
class SendMoneyPage extends StatefulWidget {
  final PaymentService? service;
  const SendMoneyPage({super.key, this.service});

  @override
  State<SendMoneyPage> createState() => _SendMoneyPageState();
}

class _SendMoneyPageState extends State<SendMoneyPage> {
  int _step = 0;
  String _query = '';
  Contact? _to;
  final _searchCtrl = TextEditingController();
  final _amount = TextEditingController(text: '200');
  final _note = TextEditingController();
  PaymentStatus _status = PaymentStatus.idle;
  String? _error;

  @override
  void dispose() {
    _searchCtrl.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Send Money', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: switch (_step) {
          0 => _selectStudent(),
          1 => _amountStep(),
          _ => _status == PaymentStatus.processing
              ? PaymentProcessingView(
                  amount: parseAmount(_amount.text),
                  merchant: _to?.name ?? '')
              : _selectStudent(),
        },
      ),
    );
  }

  Widget _selectStudent() {
    final all = MockDirectory.frequent()
        .where((c) => !['Canteen', 'Mess', 'Hostel'].contains(c.name))
        .where((c) =>
            _query.isEmpty ||
            c.name.toLowerCase().contains(_query.toLowerCase()))
        .toList();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          SearchField(
            controller: _searchCtrl,
            hint: 'Search students...',
            onChanged: (v) => setState(() => _query = v),
            onClear: () => setState(() {
              _searchCtrl.clear();
              _query = '';
            }),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: all.isEmpty
                ? const EmptyState(
                    icon: Icons.person_search_rounded,
                    title: 'No students found',
                    message: 'Try a different name.')
                : ListView.separated(
                    itemCount: all.length,
                    separatorBuilder: (a, b) =>
                        const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final c = all[i];
                      return AppCard(
                        padding: const EdgeInsets.all(14),
                        onTap: () => setState(() {
                          _to = c;
                          _step = 1;
                        }),
                        child: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor:
                                  AppColors.primarySoft,
                              child: Text(c.initials,
                                  style: const TextStyle(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.w800)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                                child: Text(c.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700))),
                            const Icon(
                                Icons.chevron_right_rounded,
                                color: AppColors.caption),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _amountStep() {
    final amt = parseAmount(_amount.text);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Center(
            child: Text('To ${_to?.name ?? ''}',
                style: AppTextStyles.sectionTitle()),
          ),
          const SizedBox(height: 14),
          AmountInput(
              controller: _amount,
              errorText: _error,
              onChanged: (_) => setState(() {})),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            maxLength: 80,
            decoration:
                const InputDecoration(labelText: 'Note (optional)'),
          ),
          const SizedBox(height: 18),
          PrimaryButton(
            label: 'Preview',
            onPressed: amt > 0 ? _openPreview : null,
          ),
          const SizedBox(height: 10),
          SecondaryButton(
              label: 'Back',
              onPressed: () => setState(() => _step = 0)),
        ],
      ),
    );
  }

  void _openPreview() {
    final engine = FinanceScope.maybeOf(context);
    final effective = engine ?? FinanceEngine.fromMocks();
    final service = widget.service ??
        PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(effective);
    final amt = parseAmount(_amount.text);
    final created = service.createIntent(
      amount: amt,
      recipient: _to?.name ?? '',
      category: 'Sent',
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      source: PaymentSource.sendMoney.value,
      from: 'send_money',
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
          Text('Send ${amt.toStringAsFixed(0)} to ${_to?.name}?',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 12),
          SmartPreviewCard(
              amount: amt,
              merchant: _to?.name ?? '',
              category: 'Sent'),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Confirm & send',
            onPressed: () {
              Navigator.of(context).pop();
              if (!service.confirm(intent, from: 'send_money')) return;
              _send(service, intent, amt);
            },
          ),
        ],
      ),
    );
  }

  /// Status check for ambiguous payments: resolves WITHOUT creating a
  /// new payment. Success replaces the screen; still-unknown stays put
  /// with guidance instead of a blind retry.
  Future<void> _checkStatus(
      PaymentService service, PaymentIntent intent, double amt) async {
    final resolved =
        await service.resolveUnknown(intent, source: 'send_money');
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

  void _viewActivity(BuildContext context) {
    // Wrapped so the tab page (which relies on AppShell's Scaffold for
    // Material) also renders standalone.
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => const Scaffold(body: ActivityPage())),
    );
  }

  Future<void> _send(
      PaymentService service, PaymentIntent intent, double amt) async {
    setState(() {
      _step = 2;
      _status = PaymentStatus.processing;
    });
    PaymentResult result;
    try {
      // Offline never touches the service: typed offline result, no ledger.
      if (!await PaymentScope.ensureOnline()) {
        result = service.offlineFailure(intent, source: 'send_money');
      } else {
        // Unified entry: authoritative backend when bound, local pipeline
        // otherwise. The page never branches on backend mode.
        result =
            await service.run(intent, source: 'send_money');
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _step = 1;
        _status = PaymentStatus.failure;
      });
      return;
    }
    if (!mounted) return;
    if (result.succeeded) {
      setState(() => _status = PaymentStatus.success);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PaymentResultPage(
            success: true,
            amount: amt,
            merchant: _to?.name ?? '',
            balanceAfter: result.transaction?.balanceAfter,
            safeAfter: result.transaction?.safeAfter,
            paymentId: result.intent.id,
            reference: result.reference,
            // Canonical receipt from the authoritative result.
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
      setState(() {
        _step = 1;
        _status = PaymentStatus.idle;
      });
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PaymentResultPage(
            success: false,
            isPending: true,
            isUnconfirmed: result.isUnconfirmed,
            amount: amt,
            merchant: _to?.name ?? '',
            paymentId: result.intent.id,
            onDone: () => Navigator.of(context).pop(),
            onViewActivity: _viewActivity,
            onCheckStatus: result.isUnconfirmed
                ? () => _checkStatus(service, intent, amt)
                : null,
          ),
        ),
      );
      return;
    }
    setState(() {
      _step = 1;
      _status = PaymentStatus.failure;
    });
    final failure = result.failure!;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentResultPage(
          success: false,
          amount: amt,
          merchant: _to?.name ?? '',
          failure: failure,
          onDone: () => Navigator.of(context).pop(),
          onAction: (a) =>
              _handleFailureAction(a, service, failure, intent),
        ),
      ),
    );
  }

  void _handleFailureAction(PaymentRecoveryAction action,
      PaymentService service, PaymentFailure failure, PaymentIntent intent) {
    switch (action.id) {
      case PaymentRecoveryAction.checkStatus:
        Navigator.of(context).pop();
        _checkStatus(service, intent, intent.amount);
        break;
      case PaymentRecoveryAction.tryAgain:
      case PaymentRecoveryAction.startNew:
        Navigator.of(context).pop();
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
                  amount: result.intent.amount,
                  merchant: result.intent.recipient,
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
