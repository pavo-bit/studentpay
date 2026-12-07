import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/app_card.dart';
import '../auth_controller.dart';
import 'baseline_page.dart';

class FinancialSetupPage extends StatefulWidget {
  final AuthFlowController controller;
  const FinancialSetupPage({super.key, required this.controller});

  @override
  State<FinancialSetupPage> createState() => _FinancialSetupPageState();
}

class _FinancialSetupPageState extends State<FinancialSetupPage> {
  final _income = TextEditingController(text: '10000');
  final _fixed = TextEditingController(text: '4000');
  final _savings = TextEditingController(text: '1000');
  final _balance = TextEditingController(text: '4250');
  int _allowanceDay = 1;

  @override
  void dispose() {
    _income.dispose();
    _fixed.dispose();
    _savings.dispose();
    _balance.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;

  double get flexible =>
      (_num(_income) - _num(_fixed) - _num(_savings)).clamp(0, 1e9);

  Future<void> _submit() async {
    await widget.controller.saveFinancialBaseline(FinancialProfile(
      monthlyIncome: _num(_income),
      fixedCommitments: _num(_fixed),
      savingsTarget: _num(_savings),
      currentBalance: _num(_balance),
      allowanceDay: _allowanceDay,
    ));
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => BaselinePage(controller: widget.controller)),
    );
  }

  Widget _moneyField(String label, TextEditingController c) {
    return TextField(
      controller: c,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label, prefixText: '₹ '),
      onChanged: (_) => setState(() {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title:
              Text('Understand your money', style: AppTextStyles.sectionTitle())),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Let\'s understand your money',
                  style: AppTextStyles.pageTitle()),
              const SizedBox(height: 6),
              Text(
                  'A few details help us calculate your safe spending range.',
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 18),
              Text('Income', style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              _moneyField('Monthly allowance / income', _income),
              const SizedBox(height: 12),
              Text('Fixed commitments',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              _moneyField('Hostel + mess + recharge + transport...', _fixed),
              const SizedBox(height: 12),
              Text('Current state',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              _moneyField('Current available balance', _balance),
              const SizedBox(height: 12),
              _moneyField('First savings goal (optional)', _savings),
              const SizedBox(height: 12),
              Text('Allowance date',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [1, 5, 10, 15, 20, 25].map((d) {
                  final label =
                      d == 1 ? '1st of every month' : '${d}th';
                  return ChoiceChip(
                    label: Text(label),
                    selected: _allowanceDay == d,
                    selectedColor: AppColors.primarySoft,
                    onSelected: (_) =>
                        setState(() => _allowanceDay = d),
                  );
                }).toList(),
              ),
              const SizedBox(height: 18),
              AppCard(
                color: const Color(0xFF1E1B4B),
                border: Border.all(color: Colors.transparent),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _row('Monthly income', inr(_num(_income)), Colors.white70),
                    _row('Fixed commitments',
                        inr(_num(_fixed)), Colors.white70),
                    _row('Savings target',
                        inr(_num(_savings)), Colors.white70),
                    const Divider(color: Colors.white24, height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Flexible money',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 15),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          child: Text(
                            inr(flexible),
                            key: ValueKey(flexible),
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 20),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                        '${AppBrand.name} already understands your spending range.',
                        style: TextStyle(
                            color: Colors.white60, fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              PrimaryButton(
                  label: 'Calculate my baseline',
                  onPressed: _submit),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(String l, String v, Color c) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              l,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          Text(v,
              style: TextStyle(
                  color: c, fontWeight: FontWeight.w700, fontSize: 13)),
        ],
      ),
    );
  }
}
