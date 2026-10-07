import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../shared/models.dart';
import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../profile_controllers.dart';
import '../widgets/profile_widgets.dart';

/// Financial PREFERENCES (inputs) — never financial truth.
/// Saving persists the inputs, then recalculates [FinanceEngine] so Home
/// reflects the new safe-to-spend and runway. Balances, transactions,
/// scores and projections have no edit affordance anywhere here.
class FinancialPreferencesPage extends StatefulWidget {
  const FinancialPreferencesPage({super.key});

  @override
  State<FinancialPreferencesPage> createState() =>
      _FinancialPreferencesPageState();
}

class _FinancialPreferencesPageState
    extends State<FinancialPreferencesPage> {
  late final FinancialPrefsController _ctrl;
  final _income = TextEditingController();
  final _fixed = TextEditingController();
  final _savings = TextEditingController();
  int _allowanceDay = 1;

  @override
  void initState() {
    super.initState();
    final scope = context.getInheritedWidgetOfExactType<AuthScope>();
    final auth = scope!.notifier!;
    _ctrl = FinancialPrefsController(
      auth: auth,
      repo: RepositoryProvider.financialPrefs(
          sessions: auth.sessions),
    );
    _ctrl.addListener(_refresh);
    _ctrl.load();
  }

  void _refresh() {
    if (!mounted) return;
    final p = _ctrl.prefs;
    if (p != null &&
        _income.text.isEmpty &&
        _ctrl.status != ProfileOpStatus.loading) {
      _income.text = p.monthlyIncome.toStringAsFixed(0);
      _fixed.text = p.fixedCommitments.toStringAsFixed(0);
      _savings.text = p.savingsTarget.toStringAsFixed(0);
      _allowanceDay = p.allowanceDay.clamp(1, 28);
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_refresh);
    _ctrl.dispose();
    _income.dispose();
    _fixed.dispose();
    _savings.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;

  bool get _dirty {
    final p = _ctrl.prefs;
    if (p == null) return true;
    return _num(_income) != p.monthlyIncome ||
        _num(_fixed) != p.fixedCommitments ||
        _num(_savings) != p.savingsTarget ||
        _allowanceDay != p.allowanceDay;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Financial Preferences',
            style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: switch (_ctrl.status) {
          ProfileOpStatus.loading when _ctrl.prefs == null =>
            const Center(child: SkeletonLoader(rows: 4)),
          ProfileOpStatus.error when _ctrl.prefs == null =>
            Center(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 32),
                  child: ErrorStateView(
                    message: _ctrl.errorMessage ??
                        'Unable to load your preferences.',
                    onRetry: _ctrl.load,
                  ),
                ),
              ),
          _ => _form(),
        },
      ),
    );
  }

  Widget _form() {
    final saving = _ctrl.status == ProfileOpStatus.saving;
    final engine = FinanceScope.maybeOf(context);
    final flexible = (_num(_income) - _num(_fixed) - _num(_savings))
        .clamp(0, 1e12);
    final over = _num(_income) < _num(_fixed) + _num(_savings);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          if (_ctrl.status == ProfileOpStatus.error &&
              _ctrl.prefs != null) ...[
            ErrorBanner(
                message:
                    '${_ctrl.errorMessage} Showing your last saved values.'),
            const SizedBox(height: 10),
          ],
          // Engine truth: visible, never editable.
          SystemBlock(
            icon: Icons.account_balance_wallet_outlined,
            title:
                'Current balance — ${inr(engine?.balance ?? 4250)}',
            body:
                'Live ledger balance from FinanceEngine. It changes only through payments, top-ups and contributions — not from this screen.',
            badge: 'Live · read-only',
          ),
          const SizedBox(height: 16),
          _field('Monthly allowance', _income, saving),
          const SizedBox(height: 12),
          _field('Typical fixed expenses', _fixed, saving),
          const SizedBox(height: 12),
          _field('Monthly savings target', _savings, saving),
          const SizedBox(height: 16),
          Text('Allowance date', style: AppTextStyles.cardTitle()),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [1, 5, 10, 15, 20, 25].map((d) {
              final label = d == 1 ? '1st of every month' : '${d}th';
              return ChoiceChip(
                label: Text(label),
                selected: _allowanceDay == d,
                selectedColor: AppColors.primarySoft,
                onSelected: saving
                    ? null
                    : (_) => setState(() => _allowanceDay = d),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          AppCard(
            color: over ? AppColors.warningBg : AppColors.scanHeroStart,
            border: over
                ? Border.all(color: AppColors.warningBorder)
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Flexible money',
                        style: TextStyle(
                            color: over ? AppColors.ink : Colors.white,
                            fontWeight: FontWeight.w700)),
                    Text(inr(flexible),
                        style: TextStyle(
                            color: over ? AppColors.ink : Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 20)),
                  ],
                ),
                if (over) ...[
                  const SizedBox(height: 6),
                  const Text(
                    'Over-committed: fixed costs + target exceed your allowance. Saving still works, but safe-to-spend will be tight.',
                    style: TextStyle(
                        color: AppColors.warning,
                        fontWeight: FontWeight.w600,
                        fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Save',
            loading: saving,
            loadingLabel: 'Recalculating...',
            onPressed: (!saving && _dirty) ? _save : null,
          ),
          const SizedBox(height: 8),
          Text(
            'Saving recalculates safe-to-spend, runway and wellness on Home.',
            textAlign: TextAlign.center,
            style: AppTextStyles.caption(),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _field(
      String label, TextEditingController c, bool saving) {
    return TextField(
      controller: c,
      enabled: !saving,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(labelText: label, prefixText: '₹ '),
      onChanged: (_) => setState(() {}),
    );
  }

  Future<void> _save() async {
    final engine = FinanceScope.maybeOf(context);
    final next = FinancialProfile(
      monthlyIncome: _num(_income),
      fixedCommitments: _num(_fixed),
      savingsTarget: _num(_savings),
      // Balance is ledger truth — carried through, never edited here.
      currentBalance: engine?.balance ?? _ctrl.prefs?.currentBalance ?? 0,
      allowanceDay: _allowanceDay,
    );
    final ok = await _ctrl.save(next);
    if (!mounted) return;
    if (ok) {
      // FinancialProfile → FinanceEngine → Home. The UI calculates
      // nothing; the engine owns safe/runway/wellness.
      engine?.applyFinancialProfile(next);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Preferences saved — Home recalculated ✓')));
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_ctrl.errorMessage ?? 'Couldn\u2019t save.')));
    }
  }
}
