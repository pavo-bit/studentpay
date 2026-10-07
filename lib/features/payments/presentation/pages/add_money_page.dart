import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../../domain/payment_models.dart';
import '../../domain/payment_service.dart';
import '../payment_scope.dart';
import '../widgets/payment_widgets.dart';

/// Add money (simulated): amount → source → review → confirm → success.
/// Every top-up flows through [PaymentService.topUp]; the UI labels the
/// simulated nature on both the form and the success state.
class AddMoneyPage extends StatefulWidget {
  final PaymentService? service;
  const AddMoneyPage({super.key, this.service});

  @override
  State<AddMoneyPage> createState() => _AddMoneyPageState();
}

class _AddMoneyPageState extends State<AddMoneyPage> {
  final _amount = TextEditingController(text: '1000');
  String _source = 'Allowance';
  bool _processing = false;
  bool _done = false;
  String? _error;
  static const sources = ['Allowance', 'Refund', 'Cashback', 'Other'];

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_processing) {
      return Scaffold(
        appBar: AppBar(leading: const BackButton(color: AppColors.ink)),
        body: const SafeArea(
          child: LoadingState(
            message: 'Confirming top-up...',
            subMessage: 'Talking to the prototype ledger.',
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Add Money', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: _done ? _success() : _form(),
      ),
    );
  }

  Widget _form() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          const SimulatedBanner(),
          const SizedBox(height: 12),
          AmountInput(
              controller: _amount,
              errorText: _error,
              onChanged: (_) => setState(() {
                    _error = null;
                  })),
          const SizedBox(height: 14),
          Text('Source', style: AppTextStyles.cardTitle()),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: sources
                .map((s) => ChoiceChip(
                      label: Text(s),
                      selected: _source == s,
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) => setState(() => _source = s),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          AppCard(
            color: AppColors.background,
            child: Text(
              'Add ${inr(parseAmount(_amount.text))} from $_source?',
              textAlign: TextAlign.center,
              style: AppTextStyles.body(),
            ),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Confirm',
            onPressed: parseAmount(_amount.text) > 0 ? _confirm : null,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _confirm() async {
    final engine = FinanceScope.maybeOf(context);
    final effective = engine ?? FinanceEngine.fromMocks();
    final service = widget.service ??
        PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(effective);
    final amt = parseAmount(_amount.text);
    if (amt <= 0) {
      setState(() => _error = 'Enter an amount greater than ₹0.');
      return;
    }
    setState(() {
      _processing = true;
      _error = null;
    });
    // Offline never touches the service: typed offline result, no ledger.
    final online = await PaymentScope.ensureOnline();
    if (!mounted) return;
    final result = online
        ? await service.runTopUp(amount: amt, from: 'add_money')
        : service.offlineFailure(
            PaymentIntent.create(
                amount: amt,
                recipient: 'Self',
                category: 'TopUp',
                isTopUp: true),
            source: 'add_money');
    if (!mounted) return;
    if (!result.succeeded) {
      setState(() {
        _processing = false;
        _error = result.failure?.message ?? 'Top-up failed. Try again.';
      });
      return;
    }
    setState(() {
      _processing = false;
      _done = true;
    });
  }

  Widget _success() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SimulatedBanner(),
          const SizedBox(height: 12),
          SuccessState(
            title: 'Money added ✓',
            message:
                '${inr(parseAmount(_amount.text))} from $_source is now in your balance.\nSimulated top-up — no real money was added.',
          ),
          const SizedBox(height: 24),
          PrimaryButton(
              label: 'Done', onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }
}
